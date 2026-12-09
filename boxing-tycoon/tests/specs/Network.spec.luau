local ActionValidator = world.Require("ServerScriptService.Server.Net.ActionValidator")
local RateLimiter = world.Require("ReplicatedStorage.Shared.Util.RateLimiter")

describe("ActionValidator", function()
	it("parses each valid action shape", function()
		expect(ActionValidator.Parse({ t = "Punch", m = "Jab", s = 4 })).toEqual({
			Type = "Punch",
			Move = "Jab",
			Body = false,
			Seq = 4,
		})
		expect(ActionValidator.Parse({ t = "Punch", m = "Hook", b = true, s = 0 }).Body).toBe(true)
		expect(ActionValidator.Parse({ t = "Block", h = true })).toEqual({ Type = "Block", Held = true })
		expect(ActionValidator.Parse({ t = "Slip", d = "Duck", s = 9 })).toEqual({
			Type = "Slip",
			Direction = "Duck",
			Seq = 9,
		})
		expect(ActionValidator.Parse({ t = "Mash" })).toEqual({ Type = "Mash" })
	end)

	it("rejects anything else", function()
		local bad = {
			"Punch",
			42,
			{},
			{ t = "Kick" },
			{ t = "Punch", m = "Haymaker", s = 1 },
			{ t = "Punch", m = "Jab" },
			{ t = "Punch", m = "Jab", s = -1 },
			{ t = "Punch", m = "Jab", s = 1.5 },
			{ t = "Punch", m = "Jab", s = 0 / 0 },
			{ t = "Punch", m = "Jab", s = 2 ^ 40 },
			{ t = "Punch", m = "Jab", s = "1" },
			{ t = "Punch", m = "Jab", b = "yes", s = 1 },
			{ t = "Block", h = 1 },
			{ t = "Block" },
			{ t = "Slip", d = "Up", s = 1 },
			{ t = "Slip", d = "Left" },
		}
		for index, raw in bad do
			local parsed = ActionValidator.Parse(raw)
			if parsed ~= nil then
				error(`bad payload #{index} was accepted`)
			end
		end
	end)
end)

describe("RateLimiter", function()
	it("allows a burst, then refills over time", function()
		local now = 0
		local limiter = RateLimiter.new(2, 3, function()
			return now
		end)
		expect(limiter:Allow("a")).toBe(true)
		expect(limiter:Allow("a")).toBe(true)
		expect(limiter:Allow("a")).toBe(true)
		expect(limiter:Allow("a")).toBe(false)
		-- Other keys have their own bucket.
		expect(limiter:Allow("b")).toBe(true)
		now = 0.5
		expect(limiter:Allow("a")).toBe(true)
		expect(limiter:Allow("a")).toBe(false)
		now = 100
		for _ = 1, 3 do
			expect(limiter:Allow("a")).toBe(true)
		end
		expect(limiter:Allow("a")).toBe(false)
	end)

	it("forgets removed keys", function()
		local limiter = RateLimiter.new(1, 1, function()
			return 0
		end)
		expect(limiter:Allow("a")).toBe(true)
		expect(limiter:Allow("a")).toBe(false)
		limiter:Remove("a")
		expect(limiter:Allow("a")).toBe(true)
	end)
end)
