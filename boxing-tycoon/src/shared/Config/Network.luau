--[[
	Remote traffic limits. Each player gets a token bucket per remote:
	PerSecond is the sustained rate, Burst is how many requests can arrive at
	once. Requests over the limit are dropped before any game code sees them.
]]

local Network = {}

Network.RateLimits = {
	-- Punches, blocks, slips and get-up mashing all use this remote. A fast
	-- human mashes around 10 presses a second.
	Action = { PerSecond = 20, Burst = 30 },
	GetDataSnapshot = { PerSecond = 0.5, Burst = 3 },
}

-- Dropped or malformed requests add to a player's suspicion score. Crossing
-- the threshold within the window logs the player for review.
Network.Suspicion = {
	DroppedRequestWeight = 1,
	MalformedRequestWeight = 5,
	FlagThreshold = 60,
	WindowSeconds = 60,
	LogCooldownSeconds = 30, -- don't repeat the same warning more often than this
}

return Network
