--[[
	The shipped configs must pass the validator the server runs at startup,
	and the validator must catch the kinds of typos it exists to catch.
]]

local ConfigValidator = world.Require("ReplicatedStorage.Shared.ConfigValidator")
local DataUtil = world.Require("ReplicatedStorage.Shared.Data.DataUtil")

local function loadConfigs()
	local configs = { CombatStates = world.Require("ReplicatedStorage.Shared.CombatStates") }
	for _, module in world.Root.ReplicatedStorage.Shared.Config:GetChildren() do
		configs[module.Name] = DataUtil.DeepCopy(world.Require("ReplicatedStorage.Shared.Config." .. module.Name))
	end
	return configs
end

local function problemsMention(problems: { string }, text: string): boolean
	for _, problem in problems do
		if problem:find(text, 1, true) then
			return true
		end
	end
	return false
end

describe("Config", function()
	it("passes validation as shipped", function()
		local problems = ConfigValidator.Validate(loadConfigs())
		if #problems > 0 then
			error("\n  " .. table.concat(problems, "\n  "))
		end
	end)

	it("passes the same startup check the server runs", function()
		ConfigValidator.AssertValid(world.Root.ReplicatedStorage.Shared)
	end)

	it("catches bad numbers, bindings and references", function()
		local configs = loadConfigs()
		configs.Combat.Moves.Jab.Windup = -1
		configs.Combat.Moves.Hook.EvadedBy = { Sideways = true }
		configs.Controls.Keyboard.Jab = { "NotAKey" }
		configs.Data.StudioMode = "Sometimes"
		configs.Data.Lock.StaleAfterSeconds = 1
		configs.TrainingDummy.Counter.Move = "Haymaker"
		local problems = ConfigValidator.Validate(configs)
		for _, expected in
			{
				"Combat.Moves.Jab.Windup",
				"Combat.Moves.Hook.EvadedBy",
				"NotAKey",
				"Data.StudioMode",
				"StaleAfterSeconds",
				"Haymaker",
			}
		do
			if not problemsMention(problems, expected) then
				error(`no problem reported for {expected}; got:\n  {table.concat(problems, "\n  ")}`)
			end
		end
	end)

	it("catches a move missing from MoveOrder, controls and animations", function()
		local configs = loadConfigs()
		configs.Combat.Moves.Overhand = table.clone(configs.Combat.Moves.Cross)
		local problems = ConfigValidator.Validate(configs)
		expect(problemsMention(problems, "Combat.Moves.Overhand is missing from Combat.MoveOrder")).toBe(true)

		table.insert(configs.Combat.MoveOrder, "Overhand")
		problems = ConfigValidator.Validate(configs)
		expect(problemsMention(problems, 'Controls.Actions is missing the punch "Overhand"')).toBe(true)
		expect(problemsMention(problems, "Animations.Assets.Overhand")).toBe(true)
		expect(problemsMention(problems, "ProceduralPoses.Overhand")).toBe(true)
	end)
end)
