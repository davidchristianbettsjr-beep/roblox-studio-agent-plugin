--[[
	Player data saving. See server/Data/SessionStore for how these are used
	and docs/ARCHITECTURE.md ("Saving player data") for the whole flow.
]]

local Data = {}

-- Changing StoreName starts everyone from scratch. Only do that on purpose.
Data.StoreName = "PlayerData_v1"
Data.KeyPrefix = "Player_"

-- Seconds between automatic saves of each player. Saves are spread out by
-- join time, so they don't all hit the DataStore at once.
Data.AutoSaveInterval = 60

-- Session locking. A server writes its JobId into the record when it loads
-- a player and refreshes it on every save. Another server finding that lock
-- waits for it to be released (the player is usually mid-teleport) before
-- taking it over.
Data.Lock = {
	LoadAttempts = 6, -- tries before giving up on a locked record
	RetryDelay = 4, -- seconds between those tries
	StaleAfterSeconds = 240, -- a lock not refreshed for this long belongs to a dead server
	StealWhenAttemptsRunOut = true, -- take a fresh lock after the last try instead of kicking the player
}

-- Retries for DataStore errors (throttling, outages), with exponential
-- backoff: BaseDelay, BaseDelay * 2, ... capped at MaxDelay.
Data.Retry = {
	Attempts = 5,
	BaseDelay = 1,
	MaxDelay = 8,
}

-- Seconds to wait for DataStore request budget before trying anyway.
Data.BudgetMaxWait = 10

-- Seconds BindToClose waits for the last saves when a server shuts down.
-- Roblox allows 30 seconds in total.
Data.ShutdownTimeout = 25

-- Warn when a player's data gets near the 4 MB per-key limit.
Data.SizeWarningBytes = 3000000

-- In Studio: "Auto" uses real DataStores when Studio has API access and a
-- temporary in-memory store when it doesn't. "Mock" always uses the
-- temporary store, "Real" always uses real DataStores.
Data.StudioMode = "Auto"

return Data
