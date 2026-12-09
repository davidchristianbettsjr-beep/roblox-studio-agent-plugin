--[[
	CombatCore: the rules of boxing, with no Roblox instances in sight.

	It knows fighters (health, stamina, knockdown meter, state), takes
	actions (punch, block, slip, mash), advances time with Step(now), and
	reports what happened by calling deps.Emit(event). It never touches
	characters, remotes or attributes; CombatService (the "shell") does that.

	Keeping the rules separate means:
	  - they're unit-tested in Lune (tests/specs/CombatCore.spec.luau) with
	    fake positions and a fake clock;
	  - players, the training dummy, CPU fighters (M2) and ranked PvP (M5)
	    all fight under exactly the same rules.

	Timeline of a punch:
	  RequestAction(Punch)  stamina spent, state Windup, emit MoveStarted
	  windup elapses        hit resolved (see _resolvePunch), state Recovery
	  recovery elapses      a buffered action fires, or back to Idle/Blocking

	Punches whose windups end in the same Step are resolved together, so
	two fighters swinging at the same moment trade instead of whoever has
	the lower id winning.

	Events (all have Type and the fighter tables involved):
	  MoveStarted  { Fighter, Move, Body, Seq, Windup }
	  SlipStarted  { Fighter, Direction, Seq }
	  Hit          { Attacker, Target, Move, Body, Outcome, Damage, KnockdownBuild,
	                 Counter, Combo, Position }   Outcome: Hit | Blocked | BodyThroughBlock
	  Evaded       { Attacker, Target, Move, Body, Direction }
	  Whiff        { Attacker, Move, Body }
	  Interrupted  { Fighter, Seq }      their windup was cancelled by a hit
	  Rejected     { Fighter, Seq, Reason }   a buffered action couldn't start
	  GuardBreak   { Fighter, Attacker }
	  Knockdown    { Fighter, Attacker, KnockdownsTaken }
	  Count        { Fighter, Count }
	  GetUp        { Fighter }
	  KO           { Fighter, Attacker }
	  Reset        { Fighter }           training reset after a KO
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CombatStates = require(ReplicatedStorage:WaitForChild("Shared").CombatStates)
local CombatMath = require(script.Parent.CombatMath)
local HitboxMath = require(script.Parent.HitboxMath)

local DOWN = CombatStates.Down

-- States whose end can trigger a buffered action.
local BUFFERABLE = { Recovery = true, Slipping = true, HitStun = true, BlockStun = true }

-- States that end on a timer and then free the fighter.
local TIMED_FREE = { Recovery = true, HitStun = true, BlockStun = true, GuardBroken = true, Standing = true }

export type Fighter = {
	Id: number,
	Kind: string, -- "Player" | "Npc"
	Owner: any, -- the Player, or the NPC's model
	Stats: { [string]: number },
	Context: string, -- "Training" (regen, auto-reset after KO) or "Bout" (M2)
	Health: number,
	Stamina: number,
	Knockdown: number,
	State: string,
	StateStartedAt: number,
	StateEndsAt: number,
	[string]: any,
}

export type Deps = {
	Config: any, -- Config/Combat
	GetRootCFrame: (fighter: Fighter) -> CFrame?,
	GetTargetCFrame: (fighter: Fighter, rewindSeconds: number) -> CFrame?,
	GetRewindSeconds: (attacker: Fighter) -> number,
	CanDamage: (attacker: Fighter, target: Fighter) -> boolean,
	Emit: (event: { [string]: any }) -> (),
}

local CombatCore = {}
CombatCore.__index = CombatCore

function CombatCore.new(deps: Deps)
	local self = setmetatable({}, CombatCore)
	self._deps = deps
	self._config = deps.Config
	self._fighters = {} :: { [number]: Fighter }
	self._nextId = 0
	self._lastStep = nil :: number?
	return self
end

local function mergeStats(base: { [string]: number }, overrides: { [string]: number }?)
	local stats = table.clone(base)
	if overrides then
		for key, value in overrides do
			stats[key] = value
		end
	end
	return stats
end

---------------------------------------------------------------------------
-- Fighters
---------------------------------------------------------------------------

function CombatCore:AddFighter(
	options: { Kind: string, Owner: any, Stats: { [string]: number }?, Context: string? }
): Fighter
	self._nextId += 1
	local stats = mergeStats(self._config.BaseStats, options.Stats)
	local fighter: Fighter = {
		Id = self._nextId,
		Kind = options.Kind,
		Owner = options.Owner,
		Stats = stats,
		Context = options.Context or "Training",
		Health = stats.MaxHealth,
		Stamina = stats.MaxStamina,
		Knockdown = 0,
		State = "Idle",
		StateStartedAt = 0,
		StateEndsAt = math.huge,
		BlockHeld = false,
		Move = nil,
		MoveDef = nil,
		Body = false,
		Seq = nil,
		MoveIsCounter = false,
		Evade = nil,
		CounterUntil = -math.huge,
		LastStaminaSpendAt = -math.huge,
		LastDamagedAt = -math.huge,
		Buffered = nil,
		ComboCount = 0,
		ComboLastAt = -math.huge,
		KnockdownsTaken = 0,
		Down = nil,
		MashTimes = {},
		Removed = false,
	}
	self._fighters[fighter.Id] = fighter
	return fighter
end

function CombatCore:RemoveFighter(fighter: Fighter)
	fighter.Removed = true
	self._fighters[fighter.Id] = nil
end

function CombatCore:GetFighters(): { [number]: Fighter }
	return self._fighters
end

-- Replace a fighter's stats (e.g. after spending attribute points), keeping
-- the same fraction of health and stamina.
function CombatCore:SetStats(fighter: Fighter, overrides: { [string]: number }?)
	local old = fighter.Stats
	local new = mergeStats(self._config.BaseStats, overrides)
	fighter.Health = fighter.Health / old.MaxHealth * new.MaxHealth
	fighter.Stamina = fighter.Stamina / old.MaxStamina * new.MaxStamina
	fighter.Stats = new
end

function CombatCore:_setState(fighter: Fighter, state: string, now: number, duration: number?)
	fighter.State = state
	fighter.StateStartedAt = now
	fighter.StateEndsAt = if duration then now + duration else math.huge
end

function CombatCore:_emit(event: { [string]: any })
	self._deps.Emit(event)
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------

--[[
	Ask for an action. Returns true (possibly with "Buffered"), or false and
	a reason: "Down", "Busy", "Stamina", "NotDown", "TooFast", "Unknown".
]]
function CombatCore:RequestAction(fighter: Fighter, action: { [string]: any }, now: number): (boolean, string?)
	if fighter.Removed then
		return false, "Unknown"
	end
	local kind = action.Type

	if kind == "Block" then
		fighter.BlockHeld = action.Held == true
		if fighter.BlockHeld and fighter.State == "Idle" then
			self:_setState(fighter, "Blocking", now)
		elseif not fighter.BlockHeld and fighter.State == "Blocking" then
			self:_setState(fighter, "Idle", now)
		end
		return true, nil
	elseif kind == "Mash" then
		return self:_mash(fighter, now)
	elseif kind == "Punch" or kind == "Slip" then
		if DOWN[fighter.State] then
			return false, "Down"
		end
		if fighter.State == "Idle" or fighter.State == "Blocking" then
			return self:_start(fighter, action, now)
		end
		if BUFFERABLE[fighter.State] and fighter.StateEndsAt - now <= self._config.InputBufferSeconds then
			fighter.Buffered = { Action = action, At = now }
			return true, "Buffered"
		end
		return false, "Busy"
	end
	return false, "Unknown"
end

function CombatCore:_start(fighter: Fighter, action: { [string]: any }, now: number): (boolean, string?)
	local config = self._config
	if action.Type == "Punch" then
		local move = config.Moves[action.Move]
		if move == nil then
			return false, "Unknown"
		end
		if fighter.Stamina < move.StaminaCost then
			return false, "Stamina"
		end
		fighter.Stamina -= move.StaminaCost
		fighter.LastStaminaSpendAt = now
		fighter.Move = action.Move
		fighter.MoveDef = move
		fighter.Body = action.Body == true
		fighter.Seq = action.Seq
		fighter.MoveIsCounter = now <= fighter.CounterUntil
		fighter.CounterUntil = -math.huge
		local windup = move.Windup / fighter.Stats.SpeedMultiplier
		self:_setState(fighter, "Windup", now, windup)
		self:_emit({
			Type = "MoveStarted",
			Fighter = fighter,
			Move = action.Move,
			Body = fighter.Body,
			Seq = action.Seq,
			Windup = windup,
		})
		return true, nil
	elseif action.Type == "Slip" then
		local slip = config.Slip
		local kind = slip.Kinds[action.Direction]
		if kind == nil then
			return false, "Unknown"
		end
		if fighter.Stamina < slip.StaminaCost then
			return false, "Stamina"
		end
		fighter.Stamina -= slip.StaminaCost
		fighter.LastStaminaSpendAt = now
		fighter.Evade = {
			Kind = kind,
			Direction = action.Direction,
			StartsAt = now + slip.EvadeStart,
			EndsAt = now + slip.EvadeEnd,
		}
		self:_setState(fighter, "Slipping", now, slip.Duration)
		self:_emit({ Type = "SlipStarted", Fighter = fighter, Direction = action.Direction, Seq = action.Seq })
		return true, nil
	end
	return false, "Unknown"
end

function CombatCore:_mash(fighter: Fighter, now: number): (boolean, string?)
	local down = fighter.Down
	if fighter.State ~= "KnockedDown" or down == nil then
		return false, "NotDown"
	end
	local knockdown = self._config.Knockdown
	local times = fighter.MashTimes
	while #times > 0 and now - times[1] > 1 do
		table.remove(times, 1)
	end
	if #times >= knockdown.MashMaxPressesPerSecond then
		return false, "TooFast"
	end
	table.insert(times, now)
	down.Progress += knockdown.MashProgressPerPress * fighter.Stats.RecoveryMultiplier
	return true, nil
end

---------------------------------------------------------------------------
-- Time
---------------------------------------------------------------------------

function CombatCore:Step(now: number)
	local dt = if self._lastStep then math.max(0, now - self._lastStep) else 0
	self._lastStep = now

	for _, fighter in self._fighters do
		self:_updateResources(fighter, now, dt)
		if fighter.State == "KnockedDown" then
			self:_updateDown(fighter, now, dt)
		end
	end

	-- Resolve every punch whose windup ended, together.
	local due = {}
	for _, fighter in self._fighters do
		if fighter.State == "Windup" and now >= fighter.StateEndsAt then
			table.insert(due, fighter)
		end
	end
	if #due > 0 then
		table.sort(due, function(a, b)
			return a.Id < b.Id
		end)
		local releasing = {}
		for _, attacker in due do
			releasing[attacker] = true
		end
		local results = {}
		for _, attacker in due do
			table.insert(results, self:_resolvePunch(attacker, now, releasing))
		end
		for _, result in results do
			local attacker = result.Attacker
			local move = attacker.MoveDef
			local missed = result.Target == nil or result.Outcome == "Evaded"
			local recovery = move.Recovery / attacker.Stats.SpeedMultiplier
			if missed then
				recovery += move.WhiffRecoveryExtra
			end
			self:_setState(attacker, "Recovery", now, recovery)
		end
		for _, result in results do
			self:_applyResult(result, now, releasing)
		end
	end

	-- Other timed states.
	for _, fighter in self._fighters do
		if now >= fighter.StateEndsAt then
			local state = fighter.State
			if state == "Slipping" then
				self:_setState(fighter, "Recovery", now, self._config.Slip.Recovery)
			elseif state == "KO" then
				self:_reset(fighter, now)
			elseif TIMED_FREE[state] then
				self:_becomeFree(fighter, now)
			end
		end
	end
end

function CombatCore:_updateResources(fighter: Fighter, now: number, dt: number)
	if DOWN[fighter.State] or dt <= 0 then
		return
	end
	local config = self._config
	local stats = fighter.Stats

	if fighter.State ~= "Windup" and now - fighter.LastStaminaSpendAt >= stats.StaminaRegenDelay then
		local rate = stats.StaminaRegenPerSecond * stats.RecoveryMultiplier
		if fighter.State == "Blocking" then
			rate *= config.Block.RegenMultiplier
		end
		fighter.Stamina = math.min(stats.MaxStamina, fighter.Stamina + rate * dt)
	end

	if fighter.Knockdown > 0 and now - fighter.LastDamagedAt >= config.Knockdown.DecayDelay then
		fighter.Knockdown = math.max(0, fighter.Knockdown - config.Knockdown.DecayPerSecond * dt)
	end

	if fighter.Context == "Training" and now - fighter.LastDamagedAt >= config.Training.OutOfCombatDelay then
		fighter.Health = math.min(stats.MaxHealth, fighter.Health + config.Training.HealthRegenPerSecond * dt)
	end
end

function CombatCore:_becomeFree(fighter: Fighter, now: number)
	fighter.Move = nil
	fighter.MoveDef = nil
	local buffered = fighter.Buffered
	fighter.Buffered = nil
	self:_setState(fighter, "Idle", now)

	if buffered then
		local ok, reason = self:_start(fighter, buffered.Action, now)
		if ok then
			return
		end
		self:_emit({ Type = "Rejected", Fighter = fighter, Seq = buffered.Action.Seq, Reason = reason })
	end
	if fighter.BlockHeld then
		self:_setState(fighter, "Blocking", now)
	end
end

---------------------------------------------------------------------------
-- Hits
---------------------------------------------------------------------------

function CombatCore:_resolvePunch(attacker: Fighter, now: number, releasing: { [Fighter]: boolean }): { [string]: any }
	local deps = self._deps
	local config = self._config
	local hitbox = config.Hitbox
	local move = attacker.MoveDef
	local result: { [string]: any } = { Attacker = attacker, Move = attacker.Move, Body = attacker.Body }

	local attackerCFrame = deps.GetRootCFrame(attacker)
	if attackerCFrame == nil then
		return result
	end
	result.AttackerCFrame = attackerCFrame

	local rewind = deps.GetRewindSeconds(attacker)
	local range = move.Range + (attacker.Stats.AccuracyRangeBonus or 0)
	local best, bestForward, bestCFrame = nil, math.huge, nil
	for _, target in self._fighters do
		if target ~= attacker and not DOWN[target.State] and deps.CanDamage(attacker, target) then
			local targetCFrame = deps.GetTargetCFrame(target, rewind)
			if targetCFrame then
				local hit, forward = HitboxMath.Test(
					attackerCFrame,
					targetCFrame.Position,
					range,
					move.HalfWidth,
					hitbox.TargetRadius,
					hitbox.MaxVerticalDifference
				)
				if hit and forward < bestForward then
					best, bestForward, bestCFrame = target, forward, targetCFrame
				end
			end
		end
	end
	if best == nil then
		return result
	end
	result.Target = best
	result.TargetCFrame = bestCFrame

	-- Evasion: favor the defender a little under lag by counting any
	-- invulnerability that overlaps the window the attacker was looking at.
	local evadedBy = if attacker.Body then config.Body.EvadedBy else move.EvadedBy
	local evade = best.Evade
	local evadeActive = evade ~= nil and evade.StartsAt <= now and evade.EndsAt >= now - rewind
	if evadeActive and evadedBy[evade.Kind] then
		result.Outcome = "Evaded"
		return result
	end

	local ducking = evadeActive and evade.Kind == "Duck"
	-- Catching someone mid-windup is a counter; both swinging at once is a trade.
	local caughtWindingUp = best.State == "Windup" and not releasing[best]
	local counter = attacker.MoveIsCounter
		or caughtWindingUp
		or (ducking and move.PunishesDuck == true and not attacker.Body)

	local outcome = "Hit"
	if best.State == "Blocking" or best.State == "BlockStun" then
		local defenderCFrame = deps.GetRootCFrame(best) or bestCFrame
		if HitboxMath.IsFacing(defenderCFrame, attackerCFrame.Position, config.Block.FrontArcDegrees) then
			outcome = if attacker.Body then "BodyThroughBlock" else "Blocked"
			counter = false
		end
	end
	result.Outcome = outcome
	result.Counter = counter
	return result
end

function CombatCore:_applyResult(result: { [string]: any }, now: number, releasing: { [Fighter]: boolean })
	local attacker: Fighter = result.Attacker
	local target: Fighter? = result.Target
	local config = self._config

	if target == nil or target.Removed or DOWN[target.State] then
		self:_emit({ Type = "Whiff", Attacker = attacker, Move = result.Move, Body = result.Body })
		return
	end

	if result.Outcome == "Evaded" then
		target.CounterUntil = now + config.Slip.CounterWindow
		self:_emit({
			Type = "Evaded",
			Attacker = attacker,
			Target = target,
			Move = result.Move,
			Body = result.Body,
			Direction = target.Evade and target.Evade.Direction,
		})
		return
	end

	local outcome = result.Outcome
	local landed = outcome ~= "Blocked"
	if landed then
		if now - attacker.ComboLastAt <= config.Combo.Window then
			attacker.ComboCount += 1
		else
			attacker.ComboCount = 1
		end
		attacker.ComboLastAt = now
	end

	local numbers = CombatMath.Compute({
		Move = attacker.MoveDef or config.Moves[result.Move],
		Body = result.Body,
		Outcome = outcome,
		Counter = result.Counter == true,
		ComboCount = if landed then attacker.ComboCount else 1,
		AttackerStats = attacker.Stats,
		DefenderStats = target.Stats,
		Config = config,
	})

	target.Health = math.max(0, target.Health - numbers.Damage)
	target.Knockdown += numbers.KnockdownBuild
	local staminaLoss = numbers.StaminaDrain + numbers.BlockStaminaCost
	if staminaLoss > 0 then
		target.Stamina = math.max(0, target.Stamina - staminaLoss)
		target.LastStaminaSpendAt = now
	end
	target.LastDamagedAt = now

	-- A clean hit cancels the target's punch, unless it was released this
	-- same step (then both punches land: a trade).
	if outcome == "Hit" and target.State == "Windup" and not releasing[target] then
		self:_emit({ Type = "Interrupted", Fighter = target, Seq = target.Seq })
		target.Move = nil
		target.MoveDef = nil
	end
	if outcome == "Hit" then
		target.Buffered = nil
	end

	local attackerPosition = (result.AttackerCFrame :: CFrame).Position
	local targetPosition = (result.TargetCFrame :: CFrame).Position
	local height = if result.Body then config.Hitbox.BodyHeight else config.Hitbox.HeadHeight
	self:_emit({
		Type = "Hit",
		Attacker = attacker,
		Target = target,
		Move = result.Move,
		Body = result.Body,
		Outcome = outcome,
		Damage = numbers.Damage,
		KnockdownBuild = numbers.KnockdownBuild,
		Counter = result.Counter == true and outcome == "Hit",
		Combo = if landed then attacker.ComboCount else 0,
		Position = HitboxMath.ImpactPosition(attackerPosition, targetPosition, height, config.Hitbox.TargetRadius),
	})

	if target.Health <= 0 or target.Knockdown >= config.Knockdown.Threshold then
		self:_knockDown(target, attacker, now)
		return
	end

	local move = attacker.MoveDef or config.Moves[result.Move]
	if outcome == "Hit" then
		self:_setState(target, "HitStun", now, move.HitStun)
	elseif target.Stamina <= 0 then
		self:_setState(target, "GuardBroken", now, config.Block.GuardBreakStun)
		self:_emit({ Type = "GuardBreak", Fighter = target, Attacker = attacker })
	else
		self:_setState(target, "BlockStun", now, move.BlockStun)
	end
end

---------------------------------------------------------------------------
-- Knockdowns
---------------------------------------------------------------------------

function CombatCore:_knockDown(fighter: Fighter, attacker: Fighter?, now: number)
	local knockdown = self._config.Knockdown
	fighter.KnockdownsTaken += 1
	local missingHealth = 1 - fighter.Health / fighter.Stats.MaxHealth
	fighter.Down = {
		Count = 0,
		NextCountAt = now + knockdown.CountInterval,
		Progress = 0,
		Required = knockdown.RequiredProgressBase
			+ knockdown.RequiredPerPreviousKnockdown * (fighter.KnockdownsTaken - 1)
			+ knockdown.LowHealthExtraRequired * missingHealth,
		Attacker = attacker,
	}
	fighter.Knockdown = 0
	fighter.Buffered = nil
	fighter.Move = nil
	fighter.MoveDef = nil
	fighter.Evade = nil
	fighter.ComboCount = 0
	table.clear(fighter.MashTimes)
	self:_setState(fighter, "KnockedDown", now)
	self:_emit({
		Type = "Knockdown",
		Fighter = fighter,
		Attacker = attacker,
		KnockdownsTaken = fighter.KnockdownsTaken,
	})
end

function CombatCore:_updateDown(fighter: Fighter, now: number, dt: number)
	local knockdown = self._config.Knockdown
	local down = fighter.Down
	if down == nil then
		return
	end
	down.Progress += knockdown.PassiveProgressPerSecond * fighter.Stats.RecoveryMultiplier * dt

	while now >= down.NextCountAt do
		down.Count += 1
		down.NextCountAt += knockdown.CountInterval
		self:_emit({ Type = "Count", Fighter = fighter, Count = down.Count })

		if down.Count >= knockdown.CountTo then
			self:_knockOut(fighter, now)
			return
		end
		if down.Progress >= down.Required and down.Count >= knockdown.MinimumCount then
			self:_getUp(fighter, now)
			return
		end
	end
end

function CombatCore:_getUp(fighter: Fighter, now: number)
	local knockdown = self._config.Knockdown
	local stats = fighter.Stats
	fighter.Down = nil
	fighter.Health = math.max(fighter.Health, stats.MaxHealth * knockdown.GetUpHealthFraction)
	fighter.Stamina = math.max(fighter.Stamina, stats.MaxStamina * knockdown.GetUpStaminaFraction)
	fighter.Knockdown = 0
	self:_setState(fighter, "Standing", now, knockdown.StandUpInvulnerability)
	self:_emit({ Type = "GetUp", Fighter = fighter })
end

function CombatCore:_knockOut(fighter: Fighter, now: number)
	local attacker = fighter.Down and fighter.Down.Attacker
	fighter.Down = nil
	-- Outside a bout, a KO just resets the fighter after a short pause.
	-- Bouts (Milestone 2) end the fight instead and reset fighters themselves.
	local duration = if fighter.Context == "Training" then self._config.Training.KOResetDelay else nil
	self:_setState(fighter, "KO", now, duration)
	self:_emit({ Type = "KO", Fighter = fighter, Attacker = attacker })
end

function CombatCore:_reset(fighter: Fighter, now: number)
	local stats = fighter.Stats
	fighter.Health = stats.MaxHealth
	fighter.Stamina = stats.MaxStamina
	fighter.Knockdown = 0
	fighter.KnockdownsTaken = 0
	fighter.Down = nil
	fighter.Buffered = nil
	fighter.LastDamagedAt = -math.huge
	self:_setState(fighter, "Idle", now)
	if fighter.BlockHeld then
		self:_setState(fighter, "Blocking", now)
	end
	self:_emit({ Type = "Reset", Fighter = fighter })
end

-- Public so bouts can reset fighters between fights.
function CombatCore:Reset(fighter: Fighter, now: number)
	self:_reset(fighter, now)
end

-- 0..1 progress toward getting up, for the HUD.
function CombatCore.GetUpFraction(fighter: Fighter): number
	local down = fighter.Down
	if down == nil then
		return 0
	end
	return math.clamp(down.Progress / down.Required, 0, 1)
end

return CombatCore
