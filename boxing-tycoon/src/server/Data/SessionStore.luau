--[[
	Session-locked player data on top of a DataStore.

	Loading:
	  One UpdateAsync reads the record, checks the session lock
	  (SessionLock.Decide), migrates old data to the current schema, fills in
	  new fields from the template and writes our lock, all atomically. If
	  another live server holds the lock, nothing is written and we try
	  again after Lock.RetryDelay seconds.

	Saving:
	  UpdateAsync again, but only if the lock is still ours. If another
	  server has taken the session over, the save is cancelled
	  ("LockLost") so stale data never overwrites newer data. Releasing
	  (when the player leaves) is a save that also clears the lock.

	A player who leaves and rejoins the same server within a second or two
	would otherwise race their own leave-save: the record still carries
	this server's lock, so the load would succeed with data from before
	that save. LoadAsync therefore first waits for this server's writes to
	the same key to finish.

	Every DataStore call is retried with exponential backoff (Retry) and
	waits for request budget first. Each write tags the record with the
	player's UserId, which Roblox uses for data-deletion (GDPR) requests.

	The store, clock and wait functions are injected, so the whole flow is
	unit-tested with MockDataStore in tests/specs/SessionStore.spec.luau.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DataUtil = require(ReplicatedStorage:WaitForChild("Shared").Data.DataUtil)
local Retry = require(script.Parent.Retry)
local SessionLock = require(script.Parent.SessionLock)

export type Store = {
	UpdateAsync: (self: any, key: string, transform: (any, any) -> ...any) -> any,
}

export type Options = {
	Store: Store,
	JobId: string,
	PlaceId: number,
	Template: { [string]: any },
	Migrations: any,
	Config: any, -- Config/Data
	Clock: (() -> number)?, -- seconds, like os.time
	Wait: ((seconds: number) -> ())?,
	WaitForBudget: (() -> ())?,
	Log: ((level: string, message: string) -> ())?,
}

export type Profile = {
	Key: string,
	UserId: number,
	Data: { [string]: any },
	Meta: { [string]: any },
	Active: boolean,
	Saving: boolean,
	LoadDecision: string,
}

local SessionStore = {}
SessionStore.__index = SessionStore

function SessionStore.new(options: Options)
	local self = setmetatable({}, SessionStore)
	self._store = options.Store
	self._jobId = options.JobId
	self._placeId = options.PlaceId
	self._template = options.Template
	self._migrations = options.Migrations
	self._config = options.Config
	self._clock = options.Clock or os.time
	self._wait = options.Wait or task.wait
	self._waitForBudget = options.WaitForBudget or function() end
	self._writesInFlight = {} :: { [string]: number }
	self._log = options.Log
		or function(level, message)
			if level == "error" or level == "warn" then
				warn("[SessionStore]", message)
			end
		end
	return self
end

function SessionStore:_retryOptions()
	local retry = self._config.Retry
	return {
		Attempts = retry.Attempts,
		BaseDelay = retry.BaseDelay,
		MaxDelay = retry.MaxDelay,
		Wait = self._wait,
		OnRetry = function(attempt, err)
			self._log("warn", `DataStore request failed (attempt {attempt}): {tostring(err)}`)
		end,
	}
end

function SessionStore:_newRecord(now: number)
	return {
		Data = DataUtil.DeepCopy(self._template),
		Meta = {
			Version = self._migrations.CurrentVersion,
			CreatedAt = now,
			LastSaveAt = 0,
			SaveCount = 0,
			LoadCount = 0,
			Lock = nil,
		},
	}
end

--[[
	Loads and locks the record at `key`.
	Returns the profile, or nil and a reason:
	  "Locked"  another server kept the lock through every attempt
	  "TooNew"  the record was written by newer code than this server runs
	  "Corrupt" the record couldn't be migrated
	  "Error"   the DataStore kept failing
]]
-- Longest LoadAsync waits for this server's own save of the same key.
local OWN_WRITE_WAIT_SECONDS = 60

function SessionStore:LoadAsync(key: string, userId: number): (Profile?, string?)
	local lockConfig = self._config.Lock

	-- A fast rejoin: let this server's leave-save land first (see top).
	local waited = 0
	while (self._writesInFlight[key] or 0) > 0 and waited < OWN_WRITE_WAIT_SECONDS do
		self._wait(0.1)
		waited += 0.1
	end

	for attempt = 1, lockConfig.LoadAttempts do
		local outcome: string? = nil
		local detail: string? = nil
		local loadedRecord: any = nil

		local ok, err = Retry.Call(function()
			self._waitForBudget()
			return self._store:UpdateAsync(key, function(current)
				-- This can run more than once if another server writes at the
				-- same moment, so it only sets outer variables, never appends.
				outcome, detail, loadedRecord = nil, nil, nil
				local now = self._clock()
				local record = current
				if type(record) ~= "table" or type(record.Meta) ~= "table" or type(record.Data) ~= "table" then
					record = self:_newRecord(now)
				end

				local version = record.Meta.Version or 1
				if version > self._migrations.CurrentVersion then
					outcome = "TooNew"
					return nil
				end

				local decision = SessionLock.Decide(record.Meta.Lock, {
					JobId = self._jobId,
					Now = now,
					Attempt = attempt,
					MaxAttempts = lockConfig.LoadAttempts,
					StaleAfterSeconds = lockConfig.StaleAfterSeconds,
					StealWhenAttemptsRunOut = lockConfig.StealWhenAttemptsRunOut,
				})
				if decision == "Wait" or decision == "GiveUp" then
					outcome = decision
					return nil
				end

				local migrated, result = self._migrations.Run(record.Data, version)
				if not migrated then
					outcome = "Corrupt"
					detail = result
					return nil
				end

				record.Data = DataUtil.Reconcile(result, self._template)
				record.Meta.Version = self._migrations.CurrentVersion
				record.Meta.LoadCount = (record.Meta.LoadCount or 0) + 1
				record.Meta.Lock = { JobId = self._jobId, PlaceId = self._placeId, Time = now }
				outcome = decision
				loadedRecord = record
				return record, { userId }
			end)
		end, self:_retryOptions())

		if not ok then
			self._log("error", `Couldn't load {key}: {tostring(err)}`)
			return nil, "Error"
		end

		if outcome == "Acquire" or outcome == "Steal" then
			if outcome == "Steal" then
				self._log("warn", `Took over the session lock for {key}`)
			end
			local profile: Profile = {
				Key = key,
				UserId = userId,
				Data = loadedRecord.Data,
				Meta = loadedRecord.Meta,
				Active = true,
				Saving = false,
				LoadDecision = outcome,
			}
			return profile, nil
		elseif outcome == "TooNew" then
			return nil, "TooNew"
		elseif outcome == "Corrupt" then
			self._log("error", `Couldn't migrate {key}: {tostring(detail)}`)
			return nil, "Corrupt"
		elseif outcome == "GiveUp" then
			return nil, "Locked"
		end

		-- "Wait": another server still has this player; give it time to save.
		self._log("info", `{key} is locked by another server (attempt {attempt}); waiting`)
		self._wait(lockConfig.RetryDelay)
	end

	return nil, "Locked"
end

--[[
	Saves a profile. With `release`, also clears the lock and deactivates
	the profile (the player is leaving or the server is shutting down).
	Returns true, or false and a reason:
	  "Inactive"  the profile was already released or lost
	  "LockLost"  another server owns this session now; the profile is
	              deactivated and the player should be kicked
	  "Error"     the DataStore kept failing (data stays in memory; the next
	              autosave tries again)
]]
function SessionStore:SaveAsync(profile: Profile, release: boolean?): (boolean, string?)
	if not profile.Active then
		return false, "Inactive"
	end
	while profile.Saving do
		self._wait(0.1)
	end
	if not profile.Active then
		return false, "Inactive"
	end
	profile.Saving = true

	local valid, problem = DataUtil.ValidateSerializable(profile.Data)
	if not valid then
		-- Never write data that would be silently mangled. Keep the last good
		-- save, but still refresh or release the lock.
		self._log("error", `Not saving {profile.Key}: {tostring(problem)}`)
	end
	local snapshot = if valid then DataUtil.DeepCopy(profile.Data) else nil

	local outcome: string? = nil
	local savedMeta: any = nil
	local key = profile.Key
	self._writesInFlight[key] = (self._writesInFlight[key] or 0) + 1
	local ok, err = Retry.Call(function()
		self._waitForBudget()
		return self._store:UpdateAsync(profile.Key, function(current)
			outcome, savedMeta = nil, nil
			local lock = if type(current) == "table" and type(current.Meta) == "table" then current.Meta.Lock else nil
			if type(lock) ~= "table" or lock.JobId ~= self._jobId then
				outcome = "LockLost"
				return nil
			end
			local now = self._clock()
			if snapshot ~= nil then
				current.Data = snapshot
			end
			current.Meta.Version = self._migrations.CurrentVersion
			current.Meta.LastSaveAt = now
			current.Meta.SaveCount = (current.Meta.SaveCount or 0) + 1
			current.Meta.Lock = if release then nil else { JobId = self._jobId, PlaceId = self._placeId, Time = now }
			outcome = "Saved"
			savedMeta = current.Meta
			return current, { profile.UserId }
		end)
	end, self:_retryOptions())

	local remaining = self._writesInFlight[key] - 1
	self._writesInFlight[key] = if remaining > 0 then remaining else nil
	profile.Saving = false

	if not ok then
		self._log("error", `Couldn't save {profile.Key}: {tostring(err)}`)
		if release then
			-- We tried our best; the lock goes stale and the next server takes it.
			profile.Active = false
		end
		return false, "Error"
	end

	if outcome == "LockLost" then
		profile.Active = false
		self._log("warn", `Lost the session lock for {profile.Key}; this server's copy was discarded`)
		return false, "LockLost"
	end

	profile.Meta = savedMeta
	if release then
		profile.Active = false
	end
	return true, nil
end

return SessionStore
