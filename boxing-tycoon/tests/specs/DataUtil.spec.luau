local DataUtil = world.Require("ReplicatedStorage.Shared.Data.DataUtil")
local DataTemplate = world.Require("ReplicatedStorage.Shared.Data.DataTemplate")
local Migrations = world.Require("ServerScriptService.Server.Data.Migrations")

describe("DataUtil", function()
	it("deep-copies without sharing tables", function()
		local original = { A = { B = { 1, 2 } } }
		local copy = DataUtil.DeepCopy(original)
		expect(copy).toEqual(original)
		copy.A.B[1] = 99
		expect(original.A.B[1]).toBe(1)
	end)

	it("fills in missing keys without overwriting existing ones", function()
		local data = { Cash = 50, Stats = { PunchesThrown = 7 }, Settings = "custom" }
		local template = { Cash = 0, XP = 0, Stats = { PunchesThrown = 0, PunchesLanded = 0 }, Settings = { A = 1 } }
		DataUtil.Reconcile(data, template)
		expect(data.Cash).toBe(50)
		expect(data.XP).toBe(0)
		expect(data.Stats.PunchesThrown).toBe(7)
		expect(data.Stats.PunchesLanded).toBe(0)
		-- A type change is a migration's job, so it's left alone.
		expect(data.Settings).toBe("custom")
		-- Template tables are copied, not shared.
		data.Stats.PunchesLanded = 3
		expect(template.Stats.PunchesLanded).toBe(0)
	end)

	it("reads and writes paths", function()
		local data = {}
		DataUtil.SetPath(data, { "Stats", "PunchesLanded" }, 4)
		expect(DataUtil.GetPath(data, { "Stats", "PunchesLanded" })).toBe(4)
		expect(DataUtil.GetPath(data, { "Stats", "Missing", "Deeper" })).toBe(nil)
	end)

	it("accepts the data template as saveable", function()
		expect((DataUtil.ValidateSerializable(DataTemplate))).toBe(true)
	end)

	it("rejects data a DataStore would mangle", function()
		local cycle = {}
		cycle.Self = cycle
		local cases = {
			{ Value = { X = 0 / 0 }, Problem = "data.X is not a finite number" },
			{ Value = { X = math.huge }, Problem = "finite" },
			{ Value = { X = Vector3.new() }, Problem = "unsupported type" },
			{ Value = { X = function() end }, Problem = "unsupported type" },
			{ Value = { [1] = "a", B = "b" }, Problem = "mixes non-string keys" },
			{ Value = { [1] = "a", [3] = "c" }, Problem = "mixes non-string keys" },
			{ Value = cycle, Problem = "cycle" },
		}
		for _, case in cases do
			local ok, problem = DataUtil.ValidateSerializable(case.Value)
			expect(ok).toBe(false)
			if not tostring(problem):find(case.Problem, 1, true) then
				error(`expected a problem containing "{case.Problem}", got "{tostring(problem)}"`)
			end
		end
	end)
end)

describe("Migrations", function()
	it("is a no-op at the current version", function()
		local ok, data = Migrations.Run({ Cash = 1 }, Migrations.CurrentVersion)
		expect(ok).toBe(true)
		expect(data.Cash).toBe(1)
	end)

	it("runs steps in order", function()
		local steps = {
			[1] = function(data)
				data.Coins = data.Cash
				data.Cash = nil
				return data
			end,
			[2] = function(data)
				data.Coins *= 10
				return data
			end,
		}
		local ok, data = Migrations.Run({ Cash = 5 }, 1, steps, 3)
		expect(ok).toBe(true)
		expect(data.Coins).toBe(50)
		expect(data.Cash).toBe(nil)
	end)

	it("fails clearly on a missing, broken or bad step", function()
		local ok, err = Migrations.Run({}, 1, {}, 2)
		expect(ok).toBe(false)
		expect(tostring(err):find("no migration from version 1", 1, true) ~= nil).toBe(true)

		ok, err = Migrations.Run({}, 1, {
			[1] = function()
				error("boom")
			end,
		}, 2)
		expect(ok).toBe(false)
		expect(tostring(err):find("failed", 1, true) ~= nil).toBe(true)

		ok = Migrations.Run({}, 1, {
			[1] = function()
				return nil :: any
			end,
		}, 2)
		expect(ok).toBe(false)
	end)

	it("refuses data newer than the server", function()
		local ok = Migrations.Run({}, Migrations.CurrentVersion + 1)
		expect(ok).toBe(false)
	end)

	it("has a step for every version below the current one", function()
		for version = 1, Migrations.CurrentVersion - 1 do
			if Migrations.Steps[version] == nil then
				error(`missing migration step {version} -> {version + 1}`)
			end
		end
	end)
end)
