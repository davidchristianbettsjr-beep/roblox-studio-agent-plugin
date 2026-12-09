--[[
	Damage formulas. Pure function of a punch, its outcome and both
	fighters' stats; unit-tested in tests/specs/CombatMath.spec.luau.

	    base = Damage * attacker Power / defender Defense
	           * Body.DamageMultiplier          (body shots)
	           * (1 + combo bonus)              (landed punches only)
	           * CounterHit.DamageMultiplier    (counters)

	    Hit               damage = base
	    Blocked           damage = base * Block.DamageMultiplier
	    BodyThroughBlock  damage = base * Body.ThroughBlockDamageMultiplier

	The blocker spends stamina for whatever the guard absorbed:
	(base - damage) * Block.StaminaCostPerDamage. Body shots also drain
	stamina: damage * Body.StaminaDrainPerDamage.
]]

export type Outcome = "Hit" | "Blocked" | "BodyThroughBlock"

export type Input = {
	Move: any, -- a Config/Combat.Moves entry
	Body: boolean,
	Outcome: Outcome,
	Counter: boolean,
	ComboCount: number, -- landed punches in the current combo, including this one
	AttackerStats: any,
	DefenderStats: any,
	Config: any, -- Config/Combat
}

export type Result = {
	Damage: number,
	KnockdownBuild: number,
	StaminaDrain: number, -- body-shot drain
	BlockStaminaCost: number, -- stamina the guard cost
}

local CombatMath = {}

function CombatMath.ComboBonus(comboCount: number, config: any): number
	local combo = config.Combo
	return math.min(combo.MaxBonus, combo.DamageBonusPerHit * math.max(0, comboCount - 1))
end

function CombatMath.Compute(input: Input): Result
	local config = input.Config
	local move = input.Move
	local attacker = input.AttackerStats
	local defender = input.DefenderStats
	local blocked = input.Outcome == "Blocked" or input.Outcome == "BodyThroughBlock"
	local counter = input.Counter and not blocked

	local base = move.Damage * attacker.PowerMultiplier / defender.DefenseMultiplier
	local knockdown = move.KnockdownBuild / defender.ChinMultiplier

	if input.Body then
		base *= config.Body.DamageMultiplier
		knockdown *= config.Body.KnockdownBuildMultiplier
	end
	if not blocked then
		base *= 1 + CombatMath.ComboBonus(input.ComboCount, config)
	end
	if counter then
		base *= config.CounterHit.DamageMultiplier
		knockdown *= config.CounterHit.KnockdownBuildMultiplier
	end

	local damage = base
	local blockStaminaCost = 0
	if input.Outcome == "Blocked" then
		damage = base * config.Block.DamageMultiplier
		knockdown *= config.Block.KnockdownBuildMultiplier
	elseif input.Outcome == "BodyThroughBlock" then
		damage = base * config.Body.ThroughBlockDamageMultiplier
		knockdown *= config.Block.KnockdownBuildMultiplier
	end
	if blocked then
		blockStaminaCost = (base - damage) * config.Block.StaminaCostPerDamage
	end

	local staminaDrain = if input.Body then damage * config.Body.StaminaDrainPerDamage else 0

	return {
		Damage = damage,
		KnockdownBuild = knockdown,
		StaminaDrain = staminaDrain,
		BlockStaminaCost = blockStaminaCost,
	}
end

return CombatMath
