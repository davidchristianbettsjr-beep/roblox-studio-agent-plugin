--[[
	Sanity checks for the Config modules. The server runs these at startup
	(and the test suite runs them too), so a rebalancing typo such as a
	negative windup or a misspelled key binding stops the game in Studio
	with a clear message instead of causing strange behavior in a fight.

	Validate(configs) returns a list of problems (empty when all is well).
	`configs` is a table of the Config modules by name, plus CombatStates.
]]

local ConfigValidator = {}

local EVADE_KINDS = { Side = true, Duck = true, Back = true }
local HANDS = { Lead = true, Rear = true }
local STUDIO_MODES = { Auto = true, Mock = true, Real = true }

local function makeChecker(problems: { string })
	local checker = {}

	function checker.fail(message: string)
		table.insert(problems, message)
	end

	function checker.number(value: any, label: string, min: number?, max: number?, exclusiveMin: boolean?)
		if type(value) ~= "number" or value ~= value then
			checker.fail(`{label} must be a number (got {tostring(value)})`)
			return
		end
		if min ~= nil then
			if exclusiveMin and value <= min then
				checker.fail(`{label} must be greater than {min} (got {value})`)
			elseif not exclusiveMin and value < min then
				checker.fail(`{label} must be at least {min} (got {value})`)
			end
		end
		if max ~= nil and value > max then
			checker.fail(`{label} must be at most {max} (got {value})`)
		end
	end

	function checker.positive(value: any, label: string)
		checker.number(value, label, 0, nil, true)
	end

	function checker.nonNegative(value: any, label: string)
		checker.number(value, label, 0)
	end

	function checker.fraction(value: any, label: string)
		checker.number(value, label, 0, 1)
	end

	return checker
end

local function resolveInput(name: string): boolean
	local okKey, keyCode = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	if okKey and keyCode ~= nil then
		return true
	end
	local okType, inputType = pcall(function()
		return (Enum.UserInputType :: any)[name]
	end)
	return okType and inputType ~= nil
end

local function validateCombat(c, combat, states)
	local stats = combat.BaseStats
	for _, key in { "MaxHealth", "MaxStamina", "PowerMultiplier", "SpeedMultiplier", "ChinMultiplier" } do
		c.positive(stats[key], `Combat.BaseStats.{key}`)
	end
	for _, key in { "DefenseMultiplier", "RecoveryMultiplier", "StaminaRegenPerSecond" } do
		c.positive(stats[key], `Combat.BaseStats.{key}`)
	end
	c.nonNegative(stats.StaminaRegenDelay, "Combat.BaseStats.StaminaRegenDelay")
	c.nonNegative(stats.AccuracyRangeBonus, "Combat.BaseStats.AccuracyRangeBonus")

	local seenInOrder = {}
	for _, moveName in combat.MoveOrder do
		if combat.Moves[moveName] == nil then
			c.fail(`Combat.MoveOrder lists "{moveName}" but Combat.Moves has no such move`)
		end
		seenInOrder[moveName] = true
	end

	for moveName, move in combat.Moves do
		local label = `Combat.Moves.{moveName}`
		if not seenInOrder[moveName] then
			c.fail(`{label} is missing from Combat.MoveOrder`)
		end
		if not HANDS[move.Hand] then
			c.fail(`{label}.Hand must be "Lead" or "Rear"`)
		end
		c.positive(move.Damage, `{label}.Damage`)
		c.positive(move.Windup, `{label}.Windup`)
		c.positive(move.Range, `{label}.Range`)
		c.positive(move.HalfWidth, `{label}.HalfWidth`)
		for _, key in { "StaminaCost", "KnockdownBuild", "Recovery", "WhiffRecoveryExtra", "HitStun", "BlockStun" } do
			c.nonNegative(move[key], `{label}.{key}`)
		end
		if type(move.EvadedBy) ~= "table" then
			c.fail(`{label}.EvadedBy must be a table`)
		else
			for kind in move.EvadedBy do
				if not EVADE_KINDS[kind] then
					c.fail(`{label}.EvadedBy has unknown evasion "{tostring(kind)}"`)
				end
			end
		end
	end

	local body = combat.Body
	c.positive(body.DamageMultiplier, "Combat.Body.DamageMultiplier")
	c.nonNegative(body.KnockdownBuildMultiplier, "Combat.Body.KnockdownBuildMultiplier")
	c.nonNegative(body.StaminaDrainPerDamage, "Combat.Body.StaminaDrainPerDamage")
	c.fraction(body.ThroughBlockDamageMultiplier, "Combat.Body.ThroughBlockDamageMultiplier")
	for kind in body.EvadedBy do
		if not EVADE_KINDS[kind] then
			c.fail(`Combat.Body.EvadedBy has unknown evasion "{tostring(kind)}"`)
		end
	end

	local block = combat.Block
	c.fraction(block.DamageMultiplier, "Combat.Block.DamageMultiplier")
	c.fraction(block.KnockdownBuildMultiplier, "Combat.Block.KnockdownBuildMultiplier")
	c.nonNegative(block.StaminaCostPerDamage, "Combat.Block.StaminaCostPerDamage")
	c.number(block.FrontArcDegrees, "Combat.Block.FrontArcDegrees", 1, 360)
	c.nonNegative(block.GuardBreakStun, "Combat.Block.GuardBreakStun")
	c.fraction(block.RegenMultiplier, "Combat.Block.RegenMultiplier")

	local slip = combat.Slip
	for _, direction in slip.Directions do
		if not EVADE_KINDS[slip.Kinds[direction]] then
			c.fail(`Combat.Slip.Kinds.{direction} must be Side, Duck or Back`)
		end
	end
	c.nonNegative(slip.StaminaCost, "Combat.Slip.StaminaCost")
	c.positive(slip.Duration, "Combat.Slip.Duration")
	c.nonNegative(slip.EvadeStart, "Combat.Slip.EvadeStart")
	if type(slip.EvadeEnd) == "number" and type(slip.EvadeStart) == "number" then
		if slip.EvadeEnd <= slip.EvadeStart then
			c.fail("Combat.Slip.EvadeEnd must be after EvadeStart")
		end
		if slip.EvadeEnd > slip.Duration then
			c.fail("Combat.Slip.EvadeEnd must not be after Duration")
		end
	end
	c.nonNegative(slip.Recovery, "Combat.Slip.Recovery")
	c.nonNegative(slip.CounterWindow, "Combat.Slip.CounterWindow")

	c.number(combat.CounterHit.DamageMultiplier, "Combat.CounterHit.DamageMultiplier", 1)
	c.number(combat.CounterHit.KnockdownBuildMultiplier, "Combat.CounterHit.KnockdownBuildMultiplier", 1)
	c.positive(combat.Combo.Window, "Combat.Combo.Window")
	c.nonNegative(combat.Combo.DamageBonusPerHit, "Combat.Combo.DamageBonusPerHit")
	c.nonNegative(combat.Combo.MaxBonus, "Combat.Combo.MaxBonus")

	local kd = combat.Knockdown
	c.positive(kd.Threshold, "Combat.Knockdown.Threshold")
	c.nonNegative(kd.DecayPerSecond, "Combat.Knockdown.DecayPerSecond")
	c.nonNegative(kd.DecayDelay, "Combat.Knockdown.DecayDelay")
	c.positive(kd.CountInterval, "Combat.Knockdown.CountInterval")
	c.number(kd.CountTo, "Combat.Knockdown.CountTo", 1)
	c.number(kd.MinimumCount, "Combat.Knockdown.MinimumCount", 0)
	if type(kd.MinimumCount) == "number" and type(kd.CountTo) == "number" and kd.MinimumCount >= kd.CountTo then
		c.fail("Combat.Knockdown.MinimumCount must be below CountTo, or nobody could ever get up")
	end
	c.positive(kd.MashProgressPerPress, "Combat.Knockdown.MashProgressPerPress")
	c.nonNegative(kd.PassiveProgressPerSecond, "Combat.Knockdown.PassiveProgressPerSecond")
	c.positive(kd.MashMaxPressesPerSecond, "Combat.Knockdown.MashMaxPressesPerSecond")
	c.positive(kd.RequiredProgressBase, "Combat.Knockdown.RequiredProgressBase")
	c.nonNegative(kd.RequiredPerPreviousKnockdown, "Combat.Knockdown.RequiredPerPreviousKnockdown")
	c.nonNegative(kd.LowHealthExtraRequired, "Combat.Knockdown.LowHealthExtraRequired")
	c.number(kd.GetUpHealthFraction, "Combat.Knockdown.GetUpHealthFraction", 0, 1, true)
	c.fraction(kd.GetUpStaminaFraction, "Combat.Knockdown.GetUpStaminaFraction")
	c.nonNegative(kd.StandUpInvulnerability, "Combat.Knockdown.StandUpInvulnerability")

	c.nonNegative(combat.Training.OutOfCombatDelay, "Combat.Training.OutOfCombatDelay")
	c.nonNegative(combat.Training.HealthRegenPerSecond, "Combat.Training.HealthRegenPerSecond")
	c.nonNegative(combat.Training.KOResetDelay, "Combat.Training.KOResetDelay")
	c.nonNegative(combat.InputBufferSeconds, "Combat.InputBufferSeconds")

	c.positive(combat.Hitbox.TargetRadius, "Combat.Hitbox.TargetRadius")
	c.positive(combat.Hitbox.MaxVerticalDifference, "Combat.Hitbox.MaxVerticalDifference")

	local lag = combat.LagCompensation
	c.nonNegative(lag.PingMultiplier, "Combat.LagCompensation.PingMultiplier")
	c.nonNegative(lag.ExtraSeconds, "Combat.LagCompensation.ExtraSeconds")
	c.nonNegative(lag.MaxRewindSeconds, "Combat.LagCompensation.MaxRewindSeconds")
	c.positive(lag.HistorySeconds, "Combat.LagCompensation.HistorySeconds")
	if type(lag.MaxRewindSeconds) == "number" and type(lag.HistorySeconds) == "number" then
		if lag.MaxRewindSeconds > lag.HistorySeconds then
			c.fail("Combat.LagCompensation.MaxRewindSeconds can't exceed HistorySeconds (no history to rewind to)")
		end
	end

	c.positive(combat.Replication.FxRadius, "Combat.Replication.FxRadius")
	if type(combat.Rules.AllowPlayerVsPlayer) ~= "boolean" then
		c.fail("Combat.Rules.AllowPlayerVsPlayer must be true or false")
	end

	-- States are referenced by name in other configs; make sure the list is sane.
	if #states.List == 0 then
		c.fail("CombatStates.List is empty")
	end
end

local function validateMovement(c, movement, combat, states)
	c.positive(movement.Default.WalkSpeed, "Movement.Default.WalkSpeed")
	c.nonNegative(movement.Default.JumpHeight, "Movement.Default.JumpHeight")
	c.positive(movement.Stance.WalkSpeed, "Movement.Stance.WalkSpeed")
	c.nonNegative(movement.Stance.JumpHeight, "Movement.Stance.JumpHeight")
	for _, state in states.List do
		c.nonNegative(movement.StateSpeedMultipliers[state], `Movement.StateSpeedMultipliers.{state}`)
	end
	for _, direction in combat.Slip.Directions do
		c.nonNegative(movement.Slip.Distance[direction], `Movement.Slip.Distance.{direction}`)
	end
	c.positive(movement.Slip.MoveSeconds, "Movement.Slip.MoveSeconds")
	c.positive(movement.LockOn.Range, "Movement.LockOn.Range")
	c.number(movement.LockOn.BreakRange, "Movement.LockOn.BreakRange", movement.LockOn.Range)
	c.number(movement.LockOn.Responsiveness, "Movement.LockOn.Responsiveness", 1, 200)
	c.positive(movement.ZoneCheckInterval, "Movement.ZoneCheckInterval")
	local speed = movement.SpeedCheck
	c.positive(speed.Interval, "Movement.SpeedCheck.Interval")
	c.number(speed.Tolerance, "Movement.SpeedCheck.Tolerance", 1)
	c.nonNegative(speed.BurstAllowanceStuds, "Movement.SpeedCheck.BurstAllowanceStuds")
	c.number(speed.ViolationsBeforeFlag, "Movement.SpeedCheck.ViolationsBeforeFlag", 1)
end

local function validateControls(c, controls, combat)
	local known = {}
	for _, action in controls.Actions do
		known[action] = true
	end
	for _, moveName in combat.MoveOrder do
		if not known[moveName] then
			c.fail(`Controls.Actions is missing the punch "{moveName}"`)
		end
	end
	for _, scheme in { "Keyboard", "Gamepad" } do
		local bindings = controls[scheme]
		for _, action in controls.Actions do
			local list = bindings[action]
			if type(list) ~= "table" or #list == 0 then
				c.fail(`Controls.{scheme}.{action} needs at least one binding`)
			else
				for _, inputName in list do
					if not resolveInput(inputName) then
						c.fail(`Controls.{scheme}.{action}: "{tostring(inputName)}" is not a KeyCode or UserInputType`)
					end
				end
			end
		end
	end
	c.positive(controls.Touch.ButtonSize, "Controls.Touch.ButtonSize")
	for index, button in controls.Touch.Buttons do
		if not known[button.Action] then
			c.fail(`Controls.Touch.Buttons[{index}] uses unknown action "{tostring(button.Action)}"`)
		end
		if type(button.Offset) ~= "table" or #button.Offset ~= 2 then
			c.fail(`Controls.Touch.Buttons[{index}].Offset must be {"{x, y}"}`)
		end
	end
end

local function validateNetwork(c, network)
	for name, limit in network.RateLimits do
		c.positive(limit.PerSecond, `Network.RateLimits.{name}.PerSecond`)
		c.number(limit.Burst, `Network.RateLimits.{name}.Burst`, 1)
	end
	c.positive(network.Suspicion.FlagThreshold, "Network.Suspicion.FlagThreshold")
	c.positive(network.Suspicion.WindowSeconds, "Network.Suspicion.WindowSeconds")
end

local function validateData(c, data)
	if type(data.StoreName) ~= "string" or data.StoreName == "" then
		c.fail("Data.StoreName must be a non-empty string")
	end
	c.number(data.AutoSaveInterval, "Data.AutoSaveInterval", 10)
	c.number(data.Lock.LoadAttempts, "Data.Lock.LoadAttempts", 1)
	c.nonNegative(data.Lock.RetryDelay, "Data.Lock.RetryDelay")
	if type(data.Lock.StaleAfterSeconds) == "number" and data.Lock.StaleAfterSeconds <= data.AutoSaveInterval then
		c.fail("Data.Lock.StaleAfterSeconds must be longer than AutoSaveInterval, or live sessions look dead")
	end
	c.number(data.Retry.Attempts, "Data.Retry.Attempts", 1)
	c.positive(data.Retry.BaseDelay, "Data.Retry.BaseDelay")
	c.number(data.Retry.MaxDelay, "Data.Retry.MaxDelay", data.Retry.BaseDelay)
	c.number(data.ShutdownTimeout, "Data.ShutdownTimeout", 1, 29)
	if not STUDIO_MODES[data.StudioMode] then
		c.fail(`Data.StudioMode must be Auto, Mock or Real (got {tostring(data.StudioMode)})`)
	end
end

local function validateDummy(c, dummy, combat)
	local modes = {}
	for _, mode in dummy.Modes do
		modes[mode] = true
	end
	if not modes[dummy.DefaultMode] then
		c.fail(`TrainingDummy.DefaultMode "{tostring(dummy.DefaultMode)}" is not in Modes`)
	end
	if combat.Moves[dummy.Counter.Move] == nil then
		c.fail(`TrainingDummy.Counter.Move "{tostring(dummy.Counter.Move)}" is not a move`)
	end
	c.positive(dummy.Counter.Interval, "TrainingDummy.Counter.Interval")
	c.positive(dummy.ThinkInterval, "TrainingDummy.ThinkInterval")
	c.positive(dummy.MashPressesPerSecond, "TrainingDummy.MashPressesPerSecond")
end

local function validateAnimations(c, animations, poses, combat)
	for _, moveName in combat.MoveOrder do
		for _, key in { moveName, moveName .. "Body" } do
			local entry = animations.Assets[key]
			if entry == nil then
				c.fail(`Animations.Assets.{key} is missing`)
			elseif type(entry.Id) ~= "string" then
				c.fail(`Animations.Assets.{key}.Id must be a string ("" for none)`)
			elseif entry.Id ~= "" then
				c.positive(entry.ImpactTime, `Animations.Assets.{key}.ImpactTime`)
			end
		end
		if poses[moveName] == nil then
			c.fail(`ProceduralPoses.{moveName} is missing`)
		end
	end
end

function ConfigValidator.Validate(configs: { [string]: any }): { string }
	local problems = {}
	local c = makeChecker(problems)
	local combat = configs.Combat
	local states = configs.CombatStates

	validateCombat(c, combat, states)
	validateMovement(c, configs.Movement, combat, states)
	validateControls(c, configs.Controls, combat)
	validateNetwork(c, configs.Network)
	validateData(c, configs.Data)
	validateDummy(c, configs.TrainingDummy, combat)
	validateAnimations(c, configs.Animations, configs.ProceduralPoses, combat)

	return problems
end

-- Loads every Config module from the shared folder and errors if any check fails.
function ConfigValidator.AssertValid(sharedFolder: Instance)
	local configFolder = sharedFolder:FindFirstChild("Config")
	assert(configFolder, "Shared.Config folder not found")
	local configs = {
		CombatStates = require(sharedFolder:FindFirstChild("CombatStates") :: any),
	}
	for _, module in configFolder:GetChildren() do
		if module:IsA("ModuleScript") then
			configs[module.Name] = require(module :: any)
		end
	end
	local problems = ConfigValidator.Validate(configs)
	if #problems > 0 then
		error("Config problems found:\n  - " .. table.concat(problems, "\n  - "), 0)
	end
end

return ConfigValidator
