--[[
	DataService: loads, saves and replicates each player's saved data.

	- Loads on join through SessionStore (session-locked, migrated,
	  reconciled), and kicks with a clear message if that fails, rather than
	  letting someone play progress that won't save.
	- Autosaves every Data.AutoSaveInterval seconds, staggered by join time.
	- Releases (saves and unlocks) on leave, and for everyone on shutdown
	  (BindToClose).
	- Changes go through Set/Increment, which also send them to the owning
	  client, batched once per frame. Other services never write to the
	  DataStore directly.

	In Studio without API access, a temporary in-memory store is used and
	the player is told their progress won't persist (Data.StudioMode).
]]

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DataConfig = require(Shared.Config.Data)
local DataTemplate = require(Shared.Data.DataTemplate)
local DataUtil = require(Shared.Data.DataUtil)
local Remotes = require(Shared.Net.Remotes)
local Signal = require(Shared.Util.Signal)

local ServerRoot = script.Parent.Parent
local Migrations = require(ServerRoot.Data.Migrations)
local MockDataStore = require(ServerRoot.Data.MockDataStore)
local SessionStore = require(ServerRoot.Data.SessionStore)
local RemoteGuard = require(ServerRoot.Net.RemoteGuard)

local KICK_MESSAGES = {
	Locked = "Your data is still open in another server. Please wait a moment, then rejoin.",
	TooNew = "This server is running an older version of the game. Please rejoin to get an updated server.",
	Corrupt = "We couldn't read your saved data. Please rejoin; if this keeps happening, contact the developer.",
	Error = "Roblox's data service isn't responding right now. Please try again in a few minutes.",
	LockLost = "Your data was opened in another server. Please rejoin.",
}

local DataService = {}

-- Fired with (player, data) once a player's data has loaded.
DataService.ProfileLoaded = Signal.new()

local profiles: { [Player]: any } = {}
local loading: { [Player]: boolean } = {}
local pendingChanges: { [Player]: { [string]: { any } } } = {}
local usingTemporaryStore = false
local session: any = nil
local shuttingDown = false
local releasesInFlight = 0 -- saves-with-release still running (leave or shutdown)

local function log(level: string, message: string)
	if level == "error" or level == "warn" then
		warn(`[DataService] {message}`)
	elseif RunService:IsStudio() then
		print(`[DataService] {message}`)
	end
end

local function createStore(): (any, boolean)
	local isStudio = RunService:IsStudio()
	local mode = DataConfig.StudioMode
	if isStudio and mode == "Mock" then
		return MockDataStore.new(), true
	end

	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(DataConfig.StoreName)
	end)
	if not ok then
		if isStudio and mode == "Auto" then
			log("warn", `DataStores unavailable in Studio ({tostring(store)}); using temporary data`)
			return MockDataStore.new(), true
		end
		error(store)
	end

	if isStudio and mode == "Auto" then
		-- One cheap read tells us whether this place has Studio API access.
		local probeOk, probeError = pcall(function()
			return store:GetAsync("__studio_access_probe")
		end)
		if not probeOk then
			log("warn", `No Studio API access ({tostring(probeError)}); using temporary data`)
			return MockDataStore.new(), true
		end
	end
	return store, false
end

local function waitForBudget()
	if usingTemporaryStore then
		return
	end
	local deadline = os.clock() + DataConfig.BudgetMaxWait
	while
		DataStoreService:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.UpdateAsync) < 1
		and os.clock() < deadline
	do
		task.wait(0.5)
	end
end

local function keyFor(player: Player): string
	return DataConfig.KeyPrefix .. tostring(player.UserId)
end

local function notify(player: Player, text: string, kind: string)
	Remotes.Get("Notify"):FireClient(player, { Text = text, Kind = kind })
end

local function accountPlayTime(profile)
	local now = os.clock()
	local elapsed = now - (profile.PlayClock or now)
	profile.PlayClock = now
	local stats = profile.Data.Stats
	stats.PlaySeconds = (stats.PlaySeconds or 0) + math.floor(elapsed)
	-- Keep the fraction for next time so short sessions still add up.
	profile.PlayClock -= elapsed % 1
end

local function handleLockLost(player: Player)
	if profiles[player] then
		profiles[player] = nil
	end
	if player.Parent == Players then
		player:Kick(KICK_MESSAGES.LockLost)
	end
end

local function saveProfile(player: Player, profile, release: boolean)
	accountPlayTime(profile)
	local ok, reason = session:SaveAsync(profile, release)
	if not ok and reason == "LockLost" then
		handleLockLost(player)
	end
	return ok, reason
end

local function releaseProfile(player: Player, profile)
	releasesInFlight += 1
	local ok, err = pcall(saveProfile, player, profile, true)
	releasesInFlight -= 1
	if not ok then
		log("error", `Releasing {player.Name} failed: {tostring(err)}`)
	end
end

local function loadPlayer(player: Player)
	if profiles[player] or loading[player] then
		return
	end
	loading[player] = true
	local profile, reason = session:LoadAsync(keyFor(player), player.UserId)

	if player.Parent ~= Players or shuttingDown then
		-- They left (or the server is closing) while we were loading: hand
		-- the lock straight back. `loading` is cleared only afterwards so
		-- shutdown keeps waiting for this.
		if profile then
			profile.PlayClock = os.clock()
			releaseProfile(player, profile)
		end
		loading[player] = nil
		return
	end
	loading[player] = nil
	if profile == nil then
		log("warn", `Kicking {player.Name}: data load failed ({tostring(reason)})`)
		player:Kick(KICK_MESSAGES[reason or "Error"] or KICK_MESSAGES.Error)
		return
	end

	local data = profile.Data
	local now = os.time()
	if data.FirstJoinTime == 0 then
		data.FirstJoinTime = now
	end
	data.LastJoinTime = now
	data.SessionCount += 1

	profile.PlayClock = os.clock()
	profile.NextAutoSave = os.clock() + DataConfig.AutoSaveInterval
	profiles[player] = profile

	log("info", `Loaded {player.Name} ({profile.LoadDecision}, version {profile.Meta.Version})`)
	DataService.ProfileLoaded:Fire(player, data)

	if usingTemporaryStore then
		notify(player, "Studio test: using temporary data. Turn on API access to test saving.", "Warning")
	end
end

local function releasePlayer(player: Player)
	pendingChanges[player] = nil
	local profile = profiles[player]
	if profile == nil then
		return
	end
	profiles[player] = nil
	releaseProfile(player, profile)
end

local function queueChange(player: Player, path: { string }, value: any)
	local queue = pendingChanges[player]
	if queue == nil then
		queue = {}
		pendingChanges[player] = queue
	end
	-- Keyed by path so many changes to one value in a frame send once.
	queue[table.concat(path, ".")] = { path, value }
end

local function flushChanges()
	for player, queue in pendingChanges do
		local batch = {}
		for _, change in queue do
			table.insert(batch, { change[1], DataUtil.DeepCopy(change[2]) })
		end
		if #batch > 0 and player.Parent == Players then
			Remotes.Get("DataChanged"):FireClient(player, batch)
		end
	end
	table.clear(pendingChanges)
end

local function autosaveLoop()
	while not shuttingDown do
		task.wait(1)
		local now = os.clock()
		for player, profile in profiles do
			if now >= profile.NextAutoSave and not profile.Saving then
				profile.NextAutoSave = now + DataConfig.AutoSaveInterval
				task.spawn(saveProfile, player, profile, false)
			end
		end
	end
end

local function onShutdown()
	shuttingDown = true
	for player, profile in profiles do
		profiles[player] = nil
		task.spawn(releaseProfile, player, profile)
	end
	-- Also covers releases PlayerRemoving started as the server emptied out.
	local deadline = os.clock() + DataConfig.ShutdownTimeout
	while (releasesInFlight > 0 or next(loading) ~= nil) and os.clock() < deadline do
		task.wait(0.1)
	end
	if releasesInFlight > 0 then
		log("error", `{releasesInFlight} profile(s) didn't finish saving before shutdown`)
	end
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- The live data table for `player`, or nil if it hasn't loaded. Read freely;
-- change it only through Set / Increment so the client stays in sync.
function DataService:GetData(player: Player): { [string]: any }?
	local profile = profiles[player]
	return if profile then profile.Data else nil
end

-- Waits up to `timeout` seconds (default 30) for a player's data.
function DataService:WaitForData(player: Player, timeout: number?): { [string]: any }?
	local deadline = os.clock() + (timeout or 30)
	while profiles[player] == nil and player.Parent == Players and os.clock() < deadline do
		task.wait(0.1)
	end
	return self:GetData(player)
end

function DataService:Get(player: Player, path: { string }): any
	local data = self:GetData(player)
	return if data then DataUtil.GetPath(data, path) else nil
end

function DataService:Set(player: Player, path: { string }, value: any)
	local data = self:GetData(player)
	if data == nil then
		return
	end
	DataUtil.SetPath(data, path, value)
	queueChange(player, path, value)
end

function DataService:Increment(player: Player, path: { string }, delta: number): number?
	local data = self:GetData(player)
	if data == nil then
		return nil
	end
	local current = DataUtil.GetPath(data, path)
	local newValue = (if type(current) == "number" then current else 0) + delta
	DataUtil.SetPath(data, path, newValue)
	queueChange(player, path, newValue)
	return newValue
end

function DataService:IsUsingTemporaryData(): boolean
	return usingTemporaryStore
end

-- Save right away (e.g. after a purchase). Returns true on success.
function DataService:SaveNow(player: Player): boolean
	local profile = profiles[player]
	if profile == nil then
		return false
	end
	profile.NextAutoSave = os.clock() + DataConfig.AutoSaveInterval
	return (saveProfile(player, profile, false))
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function DataService:Init()
	RemoteGuard.OnInvoke(Remotes.Get("GetDataSnapshot"), RemoteGuard.NoArgs, function(player)
		local data = DataService:WaitForData(player, 30)
		return if data then DataUtil.DeepCopy(data) else nil
	end)
end

function DataService:Start()
	-- Creating the store can yield (the Studio API-access probe), so it
	-- happens here rather than in Init.
	local store, temporary = createStore()
	usingTemporaryStore = temporary
	local jobId = if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false)

	session = SessionStore.new({
		Store = store,
		JobId = jobId,
		PlaceId = game.PlaceId,
		Template = DataTemplate,
		Migrations = Migrations,
		Config = DataConfig,
		WaitForBudget = waitForBudget,
		Log = log,
	})

	Players.PlayerAdded:Connect(loadPlayer)
	Players.PlayerRemoving:Connect(releasePlayer)
	for _, player in Players:GetPlayers() do
		task.spawn(loadPlayer, player)
	end
	RunService.Heartbeat:Connect(flushChanges)
	task.spawn(autosaveLoop)
	game:BindToClose(onShutdown)
end

return DataService
