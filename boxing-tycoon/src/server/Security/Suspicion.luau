--[[
	Keeps a running suspicion score per player and category (malformed
	remote calls, rate-limit drops, impossible movement, ...). Scores decay
	after Network.Suspicion.WindowSeconds. Crossing FlagThreshold logs the
	player and fires Suspicion.Flagged.

	Milestone 1 only logs. Later milestones hook Flagged up to an analytics
	sink and a review queue. Automatic bans aren't planned: false positives
	(lag spikes, physics flings) are common, and a human should decide.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local NetworkConfig = require(Shared.Config.Network)
local Signal = require(Shared.Util.Signal)

local Suspicion = {}

-- Fired with (player, category, score, detail) when a player crosses the threshold.
Suspicion.Flagged = Signal.new()

local scores: { [any]: { [string]: { value: number, windowStart: number, lastLog: number } } } = {}

function Suspicion.Add(player: any, category: string, weight: number, detail: string?)
	local config = NetworkConfig.Suspicion
	local now = os.clock()
	local byCategory = scores[player]
	if byCategory == nil then
		byCategory = {}
		scores[player] = byCategory
	end
	local entry = byCategory[category]
	if entry == nil or now - entry.windowStart > config.WindowSeconds then
		entry = { value = 0, windowStart = now, lastLog = entry and entry.lastLog or -math.huge }
		byCategory[category] = entry
	end
	entry.value += weight

	if entry.value >= config.FlagThreshold and now - entry.lastLog >= config.LogCooldownSeconds then
		entry.lastLog = now
		local name = if typeof(player) == "Instance" then `{player.Name} ({player.UserId})` else tostring(player)
		warn(`[Suspicion] {name} flagged for {category}: score {entry.value}. {detail or ""}`)
		Suspicion.Flagged:Fire(player, category, entry.value, detail)
	end
end

function Suspicion.GetScore(player: any, category: string): number
	local byCategory = scores[player]
	local entry = byCategory and byCategory[category]
	return if entry then entry.value else 0
end

function Suspicion.Forget(player: any)
	scores[player] = nil
end

return Suspicion
