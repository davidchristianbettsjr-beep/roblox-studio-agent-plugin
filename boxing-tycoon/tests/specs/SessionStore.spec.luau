--[[
	Session-locked saving, with two "servers" sharing one MockDataStore and
	a fake clock. Waiting advances the clock instead of sleeping.
]]

local DataConfig = world.Require("ReplicatedStorage.Shared.Config.Data")
local DataTemplate = world.Require("ReplicatedStorage.Shared.Data.DataTemplate")
local DataUtil = world.Require("ReplicatedStorage.Shared.Data.DataUtil")
local Migrations = world.Require("ServerScriptService.Server.Data.Migrations")
local MockDataStore = world.Require("ServerScriptService.Server.Data.MockDataStore")
local Retry = world.Require("ServerScriptService.Server.Data.Retry")
local SessionLock = world.Require("ServerScriptService.Server.Data.SessionLock")
local SessionStore = world.Require("ServerScriptService.Server.Data.SessionStore")

local KEY = "Player_1"
local USER_ID = 1

local function testConfig(overrides: { [string]: any }?)
	local config = DataUtil.DeepCopy(DataConfig)
	config.Lock.LoadAttempts = 3
	config.Lock.RetryDelay = 1
	config.Lock.StaleAfterSeconds = 100
	config.Lock.StealWhenAttemptsRunOut = false
	config.Retry.Attempts = 3
	for key, value in overrides or {} do
		config.Lock[key] = value
	end
	return config
end

-- Wraps a store to record the UserIds each write was tagged with.
local function spyStore(inner)
	local spy = { LastUserIds = nil :: any }
	function spy.UpdateAsync(_, key, transform)
		return inner:UpdateAsync(key, function(current, info)
			local value, userIds = transform(current, info)
			if value ~= nil then
				spy.LastUserIds = userIds
			end
			return value, userIds
		end)
	end
	return spy
end

local function newWorld()
	return { Store = MockDataStore.new(), Now = 1000, Logs = {} }
end

local function newServer(shared, jobId: string, options: { [string]: any }?)
	local opts = options or {}
	local server = { Waits = {} }
	server.Session = SessionStore.new({
		Store = opts.Store or shared.Store,
		JobId = jobId,
		PlaceId = 1,
		Template = DataTemplate,
		Migrations = opts.Migrations or Migrations,
		Config = opts.Config or testConfig(),
		Clock = function()
			return shared.Now
		end,
		Wait = function(seconds)
			table.insert(server.Waits, seconds)
			shared.Now += seconds
			if opts.OnWait then
				opts.OnWait(seconds)
			end
		end,
		Log = function(level, message)
			table.insert(shared.Logs, `{jobId} {level}: {message}`)
		end,
	})
	return server
end

describe("SessionStore", function()
	describe("loading", function()
		it("creates and locks a new player's data", function()
			local shared = newWorld()
			local server = newServer(shared, "A")
			local profile, reason = server.Session:LoadAsync(KEY, USER_ID)
			expect(reason).toBe(nil)
			expect(profile.LoadDecision).toBe("Acquire")
			expect(profile.Data.Cash).toBe(DataTemplate.Cash)
			expect(profile.Data).toEqual(DataTemplate)
			local record = shared.Store:Peek(KEY)
			expect(record.Meta.Lock.JobId).toBe("A")
			expect(record.Meta.Version).toBe(Migrations.CurrentVersion)
			expect(record.Meta.LoadCount).toBe(1)
		end)

		it("fills in fields added to the template since the last save", function()
			local shared = newWorld()
			shared.Store:Poke(KEY, {
				Data = { Cash = 77, Stats = { PunchesThrown = 5 } },
				Meta = { Version = Migrations.CurrentVersion, SaveCount = 3 },
			})
			local profile = newServer(shared, "A").Session:LoadAsync(KEY, USER_ID)
			expect(profile.Data.Cash).toBe(77)
			expect(profile.Data.Stats.PunchesThrown).toBe(5)
			expect(profile.Data.Stats.PunchesLanded).toBe(0)
			expect(profile.Data.Settings.CameraShake).toBe(DataTemplate.Settings.CameraShake)
		end)

		it("treats an unreadable record as a new player", function()
			local shared = newWorld()
			shared.Store:Poke(KEY, "garbage")
			local profile = newServer(shared, "A").Session:LoadAsync(KEY, USER_ID)
			expect(profile.Data.Cash).toBe(DataTemplate.Cash)
		end)

		it("tags writes with the player's UserId (for data-deletion requests)", function()
			local shared = newWorld()
			local spy = spyStore(shared.Store)
			local server = newServer(shared, "A", { Store = spy })
			local profile = server.Session:LoadAsync(KEY, USER_ID)
			expect(spy.LastUserIds).toEqual({ USER_ID })
			spy.LastUserIds = nil
			server.Session:SaveAsync(profile)
			expect(spy.LastUserIds).toEqual({ USER_ID })
		end)

		it("refuses data written by a newer version of the game", function()
			local shared = newWorld()
			local record = {
				Data = { Cash = 5 },
				Meta = { Version = Migrations.CurrentVersion + 1 },
			}
			shared.Store:Poke(KEY, record)
			local profile, reason = newServer(shared, "A").Session:LoadAsync(KEY, USER_ID)
			expect(profile).toBe(nil)
			expect(reason).toBe("TooNew")
			expect(shared.Store:Peek(KEY)).toEqual(record)
		end)

		it("migrates old data inside the same write that takes the lock", function()
			local shared = newWorld()
			local migrations = {
				CurrentVersion = 2,
				Run = function(data, fromVersion)
					return Migrations.Run(data, fromVersion, {
						[1] = function(old)
							old.Cash = old.Coins
							old.Coins = nil
							return old
						end,
					}, 2)
				end,
			}
			shared.Store:Poke(KEY, { Data = { Coins = 40 }, Meta = { Version = 1 } })
			local profile = newServer(shared, "A", { Migrations = migrations }).Session:LoadAsync(KEY, USER_ID)
			expect(profile.Data.Cash).toBe(40)
			expect(profile.Data.Coins).toBe(nil)
			local record = shared.Store:Peek(KEY)
			expect(record.Meta.Version).toBe(2)
			expect(record.Data.Cash).toBe(40)
			expect(record.Meta.Lock.JobId).toBe("A")
		end)

		it("leaves the record untouched when migration fails", function()
			local shared = newWorld()
			local migrations = {
				CurrentVersion = 2,
				Run = function(data, fromVersion)
					return Migrations.Run(data, fromVersion, {}, 2)
				end,
			}
			local record = { Data = { Coins = 40 }, Meta = { Version = 1 } }
			shared.Store:Poke(KEY, record)
			local profile, reason = newServer(shared, "A", { Migrations = migrations }).Session:LoadAsync(KEY, USER_ID)
			expect(profile).toBe(nil)
			expect(reason).toBe("Corrupt")
			expect(shared.Store:Peek(KEY)).toEqual(record)
		end)
	end)

	describe("saving", function()
		it("saves data and refreshes the lock", function()
			local shared = newWorld()
			local server = newServer(shared, "A")
			local profile = server.Session:LoadAsync(KEY, USER_ID)
			profile.Data.Cash = 250
			shared.Now += 60
			local ok, reason = server.Session:SaveAsync(profile)
			expect(ok).toBe(true)
			expect(reason).toBe(nil)
			local record = shared.Store:Peek(KEY)
			expect(record.Data.Cash).toBe(250)
			expect(record.Meta.SaveCount).toBe(1)
			expect(record.Meta.LastSaveAt).toBe(shared.Now)
			expect(record.Meta.Lock.Time).toBe(shared.Now)
			expect(profile.Active).toBe(true)
		end)

		it("releases the lock when the player leaves", function()
			local shared = newWorld()
			local server = newServer(shared, "A")
			local profile = server.Session:LoadAsync(KEY, USER_ID)
			profile.Data.Cash = 12
			expect(server.Session:SaveAsync(profile, true)).toBe(true)
			expect(profile.Active).toBe(false)
			local record = shared.Store:Peek(KEY)
			expect(record.Meta.Lock).toBe(nil)
			expect(record.Data.Cash).toBe(12)
			local ok, reason = server.Session:SaveAsync(profile)
			expect(ok).toBe(false)
			expect(reason).toBe("Inactive")
		end)

		it("doesn't save data that can't be stored, but keeps the lock fresh", function()
			local shared = newWorld()
			local server = newServer(shared, "A")
			local profile = server.Session:LoadAsync(KEY, USER_ID)
			profile.Data.Cash = 30
			server.Session:SaveAsync(profile)
			profile.Data.Cash = 0 / 0
			shared.Now += 60
			server.Session:SaveAsync(profile)
			local record = shared.Store:Peek(KEY)
			expect(record.Data.Cash).toBe(30)
			expect(record.Meta.Lock.Time).toBe(shared.Now)
		end)

		it("reports an error after retries run out, and keeps the data in memory", function()
			local shared = newWorld()
			local server = newServer(shared, "A")
			local profile = server.Session:LoadAsync(KEY, USER_ID)
			profile.Data.Cash = 99
			shared.Store:FailNext(10)
			local ok, reason = server.Session:SaveAsync(profile)
			expect(ok).toBe(false)
			expect(reason).toBe("Error")
			expect(profile.Active).toBe(true)
			expect(profile.Data.Cash).toBe(99)
		end)
	end)

	describe("session locking", function()
		it("waits for another server, then gives up when stealing is off", function()
			local shared = newWorld()
			newServer(shared, "A").Session:LoadAsync(KEY, USER_ID)
			local before = shared.Store.UpdateCount
			local serverB = newServer(shared, "B")
			local profile, reason = serverB.Session:LoadAsync(KEY, USER_ID)
			expect(profile).toBe(nil)
			expect(reason).toBe("Locked")
			expect(shared.Store.UpdateCount - before).toBe(testConfig().Lock.LoadAttempts)
			expect(shared.Store:Peek(KEY).Meta.Lock.JobId).toBe("A")
		end)

		it("loads as soon as the other server releases (a server hop)", function()
			local shared = newWorld()
			local serverA = newServer(shared, "A")
			local profileA = serverA.Session:LoadAsync(KEY, USER_ID)
			profileA.Data.Cash = 500
			local serverB = newServer(shared, "B", {
				OnWait = function()
					if profileA.Active then
						serverA.Session:SaveAsync(profileA, true)
					end
				end,
			})
			local profileB = serverB.Session:LoadAsync(KEY, USER_ID)
			expect(profileB.LoadDecision).toBe("Acquire")
			expect(profileB.Data.Cash).toBe(500)
			expect(#serverB.Waits).toBe(1)
		end)

		it("takes over a lock that stopped being refreshed (crashed server)", function()
			local shared = newWorld()
			shared.Store:Poke(KEY, {
				Data = { Cash = 8 },
				Meta = { Version = Migrations.CurrentVersion, Lock = { JobId = "dead", Time = shared.Now - 1000 } },
			})
			local server = newServer(shared, "B")
			local profile = server.Session:LoadAsync(KEY, USER_ID)
			expect(profile.LoadDecision).toBe("Steal")
			expect(profile.Data.Cash).toBe(8)
			expect(#server.Waits).toBe(0)
		end)

		it("steals after the last attempt when allowed, and the old server stops saving", function()
			local shared = newWorld()
			local serverA = newServer(shared, "A")
			local profileA = serverA.Session:LoadAsync(KEY, USER_ID)
			local serverB = newServer(shared, "B", { Config = testConfig({ StealWhenAttemptsRunOut = true }) })
			local profileB = serverB.Session:LoadAsync(KEY, USER_ID)
			expect(profileB.LoadDecision).toBe("Steal")
			profileB.Data.Cash = 1

			profileA.Data.Cash = 999999
			local ok, reason = serverA.Session:SaveAsync(profileA)
			expect(ok).toBe(false)
			expect(reason).toBe("LockLost")
			expect(profileA.Active).toBe(false)
			serverB.Session:SaveAsync(profileB)
			expect(shared.Store:Peek(KEY).Data.Cash).toBe(1)
		end)

		it("waits for its own leave-save before loading a fast rejoin", function()
			local shared = newWorld()
			-- A store that can pause one write halfway, like a slow request.
			local gate = { PauseNext = false, Paused = nil :: thread? }
			local pausing = {}
			function pausing.UpdateAsync(_, key, transform)
				if gate.PauseNext then
					gate.PauseNext = false
					gate.Paused = coroutine.running()
					coroutine.yield()
				end
				return shared.Store:UpdateAsync(key, transform)
			end
			local server = newServer(shared, "A", {
				Store = pausing,
				OnWait = function()
					local paused = gate.Paused
					if paused then
						gate.Paused = nil
						coroutine.resume(paused)
					end
				end,
			})

			local leaving = server.Session:LoadAsync(KEY, USER_ID)
			leaving.Data.Cash = 321
			gate.PauseNext = true
			local release = coroutine.create(function()
				server.Session:SaveAsync(leaving, true)
			end)
			coroutine.resume(release)
			expect(coroutine.status(release)).toBe("suspended")

			-- The player rejoins while their leave-save is still in flight.
			local rejoined = server.Session:LoadAsync(KEY, USER_ID)
			expect(coroutine.status(release)).toBe("dead")
			expect(rejoined.Data.Cash).toBe(321)
			expect(server.Session:SaveAsync(rejoined)).toBe(true)
		end)

		it("re-acquires its own lock", function()
			local shared = newWorld()
			local server = newServer(shared, "A")
			server.Session:LoadAsync(KEY, USER_ID)
			local again = server.Session:LoadAsync(KEY, USER_ID)
			expect(again.LoadDecision).toBe("Acquire")
		end)
	end)

	describe("retries", function()
		it("retries failed requests with backoff", function()
			local shared = newWorld()
			local server = newServer(shared, "A")
			shared.Store:FailNext(2)
			local profile = server.Session:LoadAsync(KEY, USER_ID)
			expect(profile).toBeTruthy()
			expect(#server.Waits).toBe(2)
			expect(server.Waits[2]).toBeGreaterThan(server.Waits[1])
		end)

		it("gives up with an error when the store keeps failing", function()
			local shared = newWorld()
			shared.Store:FailNext(100)
			local profile, reason = newServer(shared, "A").Session:LoadAsync(KEY, USER_ID)
			expect(profile).toBe(nil)
			expect(reason).toBe("Error")
		end)
	end)
end)

describe("SessionLock.Decide", function()
	local function context(overrides: { [string]: any }?)
		local result = {
			JobId = "me",
			Now = 1000,
			Attempt = 1,
			MaxAttempts = 3,
			StaleAfterSeconds = 100,
			StealWhenAttemptsRunOut = true,
		}
		for key, value in overrides or {} do
			result[key] = value
		end
		return result
	end

	it("acquires a free lock or its own", function()
		expect(SessionLock.Decide(nil, context())).toBe("Acquire")
		expect(SessionLock.Decide({ JobId = "me", Time = 0 }, context())).toBe("Acquire")
	end)

	it("waits for a fresh lock held elsewhere", function()
		expect(SessionLock.Decide({ JobId = "other", Time = 990 }, context())).toBe("Wait")
	end)

	it("steals a stale lock", function()
		expect(SessionLock.Decide({ JobId = "other", Time = 900 }, context())).toBe("Steal")
	end)

	it("steals or gives up on the last attempt", function()
		local lock = { JobId = "other", Time = 990 }
		expect(SessionLock.Decide(lock, context({ Attempt = 3 }))).toBe("Steal")
		expect(SessionLock.Decide(lock, context({ Attempt = 3, StealWhenAttemptsRunOut = false }))).toBe("GiveUp")
	end)
end)

describe("Retry", function()
	it("doubles the delay up to the cap", function()
		expect(Retry.DelayFor(1, 1, 8, 0)).toBe(1)
		expect(Retry.DelayFor(2, 1, 8, 0)).toBe(2)
		expect(Retry.DelayFor(4, 1, 8, 0)).toBe(8)
		expect(Retry.DelayFor(6, 1, 8, 0)).toBe(8)
		expect(Retry.DelayFor(1, 1, 8, 1)).toBe(1.25)
	end)

	it("returns the function's results once it succeeds", function()
		local calls, waits, retries = 0, {}, 0
		local ok, a, b = Retry.Call(function()
			calls += 1
			if calls < 3 then
				error("not yet")
			end
			return "x", "y"
		end, {
			Attempts = 5,
			BaseDelay = 1,
			MaxDelay = 8,
			Wait = function(seconds)
				table.insert(waits, seconds)
			end,
			OnRetry = function()
				retries += 1
			end,
			Random = function()
				return 0
			end,
		})
		expect(ok).toBe(true)
		expect(a).toBe("x")
		expect(b).toBe("y")
		expect(calls).toBe(3)
		expect(waits).toEqual({ 1, 2 })
		expect(retries).toBe(2)
	end)

	it("returns the last error without waiting after the final attempt", function()
		local waits = 0
		local ok, err = Retry.Call(function()
			error("down", 0)
		end, {
			Attempts = 3,
			BaseDelay = 1,
			MaxDelay = 8,
			Wait = function()
				waits += 1
			end,
		})
		expect(ok).toBe(false)
		expect(err).toBe("down")
		expect(waits).toBe(2)
	end)
end)
