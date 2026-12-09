--[[
	The training dummy's decisions, as a pure function: given what the
	dummy can see, return the actions it wants. TrainingDummyService carries
	them out. Keeping decisions separate from Roblox plumbing is the same
	split the CPU fighters in Milestone 2 use, and it's unit-tested in
	tests/specs/DummyBrain.spec.luau.
]]

export type Memory = {
	NextCounterAt: number,
	MashCredit: number,
}

export type Observation = {
	Mode: string, -- "Passive" | "Guard" | "Counter"
	State: string, -- the dummy's CombatState
	BlockHeld: boolean,
	TargetDistance: number?, -- nearest player, nil if nobody is near
	Now: number,
	Dt: number,
}

local DummyBrain = {}

function DummyBrain.NewMemory(): Memory
	return { NextCounterAt = 0, MashCredit = 0 }
end

-- Returns a list of actions in CombatCore's format.
function DummyBrain.Decide(observation: Observation, memory: Memory, config: any, random: () -> number): { any }
	local actions = {}
	local state = observation.State

	if state == "KnockedDown" then
		-- Mash at a steady rate (credit accumulates across frames).
		memory.MashCredit += config.MashPressesPerSecond * observation.Dt
		while memory.MashCredit >= 1 do
			memory.MashCredit -= 1
			table.insert(actions, { Type = "Mash" })
		end
		return actions
	end
	memory.MashCredit = 0

	local wantsBlock = observation.Mode == "Guard"
	if wantsBlock ~= observation.BlockHeld then
		table.insert(actions, { Type = "Block", Held = wantsBlock })
	end

	if observation.Mode == "Counter" and state == "Idle" then
		local distance = observation.TargetDistance
		if distance ~= nil and distance <= config.Counter.Range and observation.Now >= memory.NextCounterAt then
			table.insert(actions, { Type = "Punch", Move = config.Counter.Move, Body = false, Seq = 0 })
			memory.NextCounterAt = observation.Now + config.Counter.Interval + random() * config.Counter.Jitter
		end
	end

	return actions
end

return DummyBrain
