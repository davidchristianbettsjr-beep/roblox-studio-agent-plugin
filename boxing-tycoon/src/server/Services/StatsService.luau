--[[
	StatsService: turns combat events into lifetime stats in saved data.

	It's deliberately separate from CombatService: combat doesn't know
	about saving, and later systems (XP in Milestone 2, daily challenges
	such as "land 50 body shots" in Milestone 6) follow the same pattern of
	listening to CombatService.Events.
]]

local DataService = require(script.Parent.DataService)
local CombatService = require(script.Parent.CombatService)

local StatsService = {}

local function playerOf(fighter): Player?
	if fighter and fighter.Kind == "Player" then
		return fighter.Owner
	end
	return nil
end

local function onEvent(event)
	local kind = event.Type
	if kind == "MoveStarted" then
		local player = playerOf(event.Fighter)
		if player then
			DataService:Increment(player, { "Stats", "PunchesThrown" }, 1)
		end
	elseif kind == "Hit" then
		local player = playerOf(event.Attacker)
		if player and event.Outcome ~= "Blocked" then
			DataService:Increment(player, { "Stats", "PunchesLanded" }, 1)
			if event.Body then
				DataService:Increment(player, { "Stats", "BodyShotsLanded" }, 1)
			end
		end
	elseif kind == "Knockdown" then
		local scorer = playerOf(event.Attacker)
		if scorer then
			DataService:Increment(scorer, { "Stats", "KnockdownsScored" }, 1)
		end
		local victim = playerOf(event.Fighter)
		if victim then
			DataService:Increment(victim, { "Stats", "TimesKnockedDown" }, 1)
		end
	end
end

function StatsService:Init()
	CombatService.Events:Connect(onEvent)
end

return StatsService
