--[[
	Damage formulas, with a small made-up config so the expected numbers
	are easy to check by hand.
]]

local CombatMath = world.Require("ServerScriptService.Server.Combat.CombatMath")

local config = {
	Body = {
		DamageMultiplier = 0.5,
		KnockdownBuildMultiplier = 0.25,
		StaminaDrainPerDamage = 2,
		ThroughBlockDamageMultiplier = 0.5,
	},
	Block = { DamageMultiplier = 0.1, KnockdownBuildMultiplier = 0.2, StaminaCostPerDamage = 1 },
	CounterHit = { DamageMultiplier = 2, KnockdownBuildMultiplier = 3 },
	Combo = { DamageBonusPerHit = 0.1, MaxBonus = 0.3 },
}

local move = { Damage = 10, KnockdownBuild = 20 }
local plain = { PowerMultiplier = 1, DefenseMultiplier = 1, ChinMultiplier = 1 }

local function compute(overrides)
	local input = {
		Move = move,
		Body = false,
		Outcome = "Hit",
		Counter = false,
		ComboCount = 1,
		AttackerStats = plain,
		DefenderStats = plain,
		Config = config,
	}
	for key, value in overrides or {} do
		input[key] = value
	end
	return CombatMath.Compute(input)
end

describe("CombatMath", function()
	it("deals base damage on a clean hit", function()
		local result = compute()
		expect(result.Damage).toBeNear(10)
		expect(result.KnockdownBuild).toBeNear(20)
		expect(result.StaminaDrain).toBe(0)
		expect(result.BlockStaminaCost).toBe(0)
	end)

	it("scales with attacker power, defender defense and chin", function()
		local result = compute({
			AttackerStats = { PowerMultiplier = 1.5, DefenseMultiplier = 1, ChinMultiplier = 1 },
			DefenderStats = { PowerMultiplier = 1, DefenseMultiplier = 1.25, ChinMultiplier = 2 },
		})
		expect(result.Damage).toBeNear(10 * 1.5 / 1.25)
		expect(result.KnockdownBuild).toBeNear(10)
	end)

	it("weakens body shots but drains stamina", function()
		local result = compute({ Body = true })
		expect(result.Damage).toBeNear(5)
		expect(result.KnockdownBuild).toBeNear(5)
		expect(result.StaminaDrain).toBeNear(10)
	end)

	it("boosts counter hits", function()
		local result = compute({ Counter = true })
		expect(result.Damage).toBeNear(20)
		expect(result.KnockdownBuild).toBeNear(60)
	end)

	it("adds a capped combo bonus", function()
		expect(CombatMath.ComboBonus(1, config)).toBe(0)
		expect(CombatMath.ComboBonus(3, config)).toBeNear(0.2)
		expect(CombatMath.ComboBonus(50, config)).toBeNear(0.3)
		expect(compute({ ComboCount = 3 }).Damage).toBeNear(12)
	end)

	it("reduces blocked damage and charges the guard for the rest", function()
		local result = compute({ Outcome = "Blocked", Counter = true, ComboCount = 5 })
		-- Counters and combos don't apply through a guard.
		expect(result.Damage).toBeNear(1)
		expect(result.KnockdownBuild).toBeNear(4)
		expect(result.BlockStaminaCost).toBeNear(9)
	end)

	it("lets body shots through the guard", function()
		local result = compute({ Outcome = "BodyThroughBlock", Body = true })
		expect(result.Damage).toBeNear(2.5)
		expect(result.BlockStaminaCost).toBeNear(2.5)
		expect(result.StaminaDrain).toBeNear(5)
		expect(result.KnockdownBuild).toBeNear(1)
	end)
end)
