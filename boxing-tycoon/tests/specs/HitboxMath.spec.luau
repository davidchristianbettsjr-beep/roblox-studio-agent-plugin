local HitboxMath = world.Require("ServerScriptService.Server.Combat.HitboxMath")
local PositionHistory = world.Require("ServerScriptService.Server.Combat.PositionHistory")

-- An attacker at the origin, facing -Z (the default CFrame direction).
local origin = CFrame.new(0, 3, 0)

local function test(x: number, y: number, z: number)
	return HitboxMath.Test(origin, Vector3.new(x, 3 + y, z), 5, 1, 1.2, 4)
end

describe("HitboxMath", function()
	it("hits a target straight ahead within range", function()
		local hit, forward = test(0, 0, -4)
		expect(hit).toBe(true)
		expect(forward).toBeNear(4)
	end)

	it("counts the target's radius at the edge of range", function()
		expect((test(0, 0, -6))).toBe(true)
		expect((test(0, 0, -6.3))).toBe(false)
	end)

	it("misses targets beside or behind", function()
		expect((test(2.1, 0, -3))).toBe(true)
		expect((test(2.3, 0, -3))).toBe(false)
		expect((test(0, 0, 2))).toBe(false)
	end)

	it("misses targets far above or below", function()
		expect((test(0, 3.9, -3))).toBe(true)
		expect((test(0, 4.5, -3))).toBe(false)
	end)

	it("ignores the attacker's pitch", function()
		local tilted = origin * CFrame.Angles(math.rad(40), 0, 0)
		local hit = HitboxMath.Test(tilted, Vector3.new(0, 3, -4), 5, 1, 1.2, 4)
		expect(hit).toBe(true)
	end)

	it("checks whether a defender faces the attacker", function()
		local defender = CFrame.lookAt(Vector3.new(0, 3, -3), Vector3.new(0, 3, 0))
		expect(HitboxMath.IsFacing(defender, Vector3.new(0, 3, 0), 140)).toBe(true)
		-- 80 degrees off to the side: outside a 140-degree arc (70 each way).
		local side = Vector3.new(0, 3, -3) + Vector3.new(math.sin(math.rad(80)), 0, math.cos(math.rad(80))) * 3
		expect(HitboxMath.IsFacing(defender, side, 140)).toBe(false)
		expect(HitboxMath.IsFacing(defender, Vector3.new(0, 3, -10), 140)).toBe(false)
	end)

	it("puts the impact on the side facing the attacker", function()
		local position = HitboxMath.ImpactPosition(Vector3.new(0, 3, 0), Vector3.new(0, 3, -3), 1.6, 1)
		expect(position.Y).toBeNear(4.6)
		expect(position.Z).toBeNear(-2.2)
	end)
end)

describe("PositionHistory", function()
	it("interpolates between samples", function()
		local history = PositionHistory.new(1)
		history:Push(0, CFrame.new(0, 0, 0))
		history:Push(0.1, CFrame.new(10, 0, 0))
		expect(history:Sample(0.05).Position.X).toBeNear(5)
	end)

	it("clamps to the oldest and newest samples", function()
		local history = PositionHistory.new(1)
		history:Push(1, CFrame.new(1, 0, 0))
		history:Push(2, CFrame.new(2, 0, 0))
		expect(history:Sample(0).Position.X).toBeNear(1)
		expect(history:Sample(5).Position.X).toBeNear(2)
		expect(history:Latest().Position.X).toBeNear(2)
	end)

	it("drops samples older than its max age, keeping at least two", function()
		local history = PositionHistory.new(0.5)
		for frame = 0, 120 do
			history:Push(frame / 60, CFrame.new(frame, 0, 0))
		end
		expect(#history._times).toBeLessThan(40)
		-- Asking about long ago gives the oldest sample we kept.
		expect(history:Sample(0).Position.X).toBeGreaterThan(80)

		local sparse = PositionHistory.new(0.1)
		sparse:Push(0, CFrame.new(0, 0, 0))
		sparse:Push(10, CFrame.new(1, 0, 0))
		expect(#sparse._times).toBe(2)
	end)

	it("returns nil when empty", function()
		local history = PositionHistory.new(1)
		expect(history:Sample(0)).toBe(nil)
		history:Push(0, CFrame.new())
		history:Clear()
		expect(history:Latest()).toBe(nil)
	end)
end)
