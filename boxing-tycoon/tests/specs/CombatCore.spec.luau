--[[
	The rules of a fight, played out with fake positions and a fake clock.

	Expected numbers are derived from Config/Combat where possible, so the
	tests keep passing when you retune damage, costs or timings. The few
	rules a scenario depends on (which evasions beat which punch, ranges)
	are pinned below on a copy of the config.
]]

local Combat = world.Require("ReplicatedStorage.Shared.Config.Combat")
local DataUtil = world.Require("ReplicatedStorage.Shared.Data.DataUtil")
local CombatCore = world.Require("ServerScriptService.Server.Combat.CombatCore")

local FRAME = 1 / 60
local DISTANCE = 2.5 -- between the two fighters; inside every punch's range

local function pinnedConfig()
	local config = DataUtil.DeepCopy(Combat)
	config.Moves.Jab.EvadedBy = { Side = true, Duck = true, Back = true }
	config.Moves.Cross.EvadedBy = { Side = true, Duck = true, Back = true }
	config.Moves.Hook.EvadedBy = { Duck = true, Back = true }
	config.Moves.Uppercut.EvadedBy = { Side = true, Back = true }
	config.Moves.Uppercut.PunishesDuck = true
	config.Body.EvadedBy = { Back = true }
	for _, move in config.Moves do
		move.Range = math.max(move.Range, DISTANCE + 0.5)
	end
	return config
end

--[[
	A ring with two fighters facing each other:
	  A at the origin looking toward -Z, B at (0, 0, -DISTANCE) looking at A.
]]
local function newRing(options: { [string]: any }?)
	local opts = options or {}
	local ring = {
		Config = opts.Config or pinnedConfig(),
		Events = {},
		Positions = {},
		Rewind = opts.Rewind or 0,
		Now = 0,
		RewindAsked = nil,
	}
	ring.Core = CombatCore.new({
		Config = ring.Config,
		GetRootCFrame = function(fighter)
			return ring.Positions[fighter]
		end,
		GetTargetCFrame = function(fighter, rewind)
			ring.RewindAsked = rewind
			return ring.Positions[fighter]
		end,
		GetRewindSeconds = function()
			return ring.Rewind
		end,
		CanDamage = opts.CanDamage or function()
			return true
		end,
		Emit = function(event)
			table.insert(ring.Events, event)
		end,
	})
	ring.A = ring.Core:AddFighter({ Kind = "Player", Owner = "A", Context = opts.Context })
	ring.B = ring.Core:AddFighter({ Kind = "Npc", Owner = "B", Context = opts.Context })
	ring.Positions[ring.A] = CFrame.new(0, 3, 0)
	ring.Positions[ring.B] = CFrame.lookAt(Vector3.new(0, 3, -DISTANCE), Vector3.new(0, 3, 0))
	ring.Core:Step(0)

	-- Advance the clock frame by frame, like Heartbeat would.
	function ring.Advance(seconds: number)
		local target = ring.Now + seconds
		while ring.Now + FRAME < target do
			ring.Now += FRAME
			ring.Core:Step(ring.Now)
		end
		ring.Now = target
		ring.Core:Step(ring.Now)
	end

	function ring.Act(fighter, action)
		return ring.Core:RequestAction(fighter, action, ring.Now)
	end

	function ring.Punch(fighter, move: string, body: boolean?)
		return ring.Act(fighter, { Type = "Punch", Move = move, Body = body == true, Seq = 1 })
	end

	function ring.Find(eventType: string, fighterKey: string?, fighter: any?)
		for _, event in ring.Events do
			if event.Type == eventType and (fighterKey == nil or event[fighterKey] == fighter) then
				return event
			end
		end
		return nil
	end

	function ring.Count(eventType: string)
		local count = 0
		for _, event in ring.Events do
			if event.Type == eventType then
				count += 1
			end
		end
		return count
	end

	return ring
end

-- Time for a punch to land, plus a frame.
local function landTime(config, move: string)
	return config.Moves[move].Windup + 0.02
end

describe("CombatCore", function()
	describe("punching", function()
		it("lands a jab for the configured damage and stamina cost", function()
			local ring = newRing()
			local jab = ring.Config.Moves.Jab
			local ok = ring.Punch(ring.A, "Jab")
			expect(ok).toBe(true)
			expect(ring.A.State).toBe("Windup")
			expect(ring.A.Stamina).toBeNear(ring.A.Stats.MaxStamina - jab.StaminaCost)
			expect(ring.Find("MoveStarted")).toBeTruthy()

			ring.Advance(landTime(ring.Config, "Jab"))
			local hit = ring.Find("Hit")
			expect(hit).toBeTruthy()
			expect(hit.Outcome).toBe("Hit")
			expect(hit.Counter).toBe(false)
			expect(hit.Damage).toBeNear(jab.Damage)
			expect(ring.B.Health).toBeNear(ring.B.Stats.MaxHealth - jab.Damage)
			expect(ring.B.Knockdown).toBeNear(jab.KnockdownBuild)
			expect(ring.B.State).toBe("HitStun")
			expect(ring.A.State).toBe("Recovery")
		end)

		it("refuses a punch without enough stamina", function()
			local ring = newRing()
			ring.A.Stamina = ring.Config.Moves.Cross.StaminaCost - 0.5
			local ok, reason = ring.Punch(ring.A, "Cross")
			expect(ok).toBe(false)
			expect(reason).toBe("Stamina")
			expect(ring.A.State).toBe("Idle")
		end)

		it("refuses unknown moves", function()
			local ring = newRing()
			local ok, reason = ring.Punch(ring.A, "Haymaker")
			expect(ok).toBe(false)
			expect(reason).toBe("Unknown")
		end)

		it("whiffs out of range and recovers more slowly", function()
			local ring = newRing()
			ring.Positions[ring.B] = CFrame.new(0, 3, -30)
			ring.Punch(ring.A, "Hook")
			local hook = ring.Config.Moves.Hook
			ring.Advance(landTime(ring.Config, "Hook"))
			expect(ring.Find("Whiff")).toBeTruthy()
			expect(ring.Find("Hit")).toBe(nil)
			local recovery = ring.A.StateEndsAt - ring.A.StateStartedAt
			expect(recovery).toBeNear(hook.Recovery + hook.WhiffRecoveryExtra)
		end)

		it("misses a target behind the attacker", function()
			local ring = newRing()
			ring.Positions[ring.B] = CFrame.new(0, 3, DISTANCE)
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Find("Whiff")).toBeTruthy()
		end)

		it("can't damage when CanDamage says no (e.g. PvP disabled)", function()
			local ring = newRing({
				CanDamage = function()
					return false
				end,
			})
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Find("Whiff")).toBeTruthy()
			expect(ring.B.Health).toBe(ring.B.Stats.MaxHealth)
		end)

		it("is busy during a windup", function()
			local ring = newRing()
			ring.Punch(ring.A, "Cross")
			local ok, reason = ring.Punch(ring.A, "Jab")
			expect(ok).toBe(false)
			expect(reason).toBe("Busy")
		end)

		it("buffers a punch pressed near the end of recovery", function()
			local ring = newRing()
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.A.State).toBe("Recovery")
			-- Wait until we're inside the buffer window.
			local untilBuffer = ring.A.StateEndsAt - ring.Now - ring.Config.InputBufferSeconds / 2
			ring.Advance(math.max(0, untilBuffer))
			local ok, note = ring.Punch(ring.A, "Cross")
			expect(ok).toBe(true)
			expect(note).toBe("Buffered")
			ring.Advance(ring.Config.InputBufferSeconds)
			expect(ring.A.State).toBe("Windup")
			expect(ring.A.Move).toBe("Cross")
		end)

		it("builds a combo bonus for punches landed in quick succession", function()
			local ring = newRing()
			local jab = ring.Config.Moves.Jab
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			ring.Advance(jab.Recovery + 0.02)
			expect(ring.A.State).toBe("Idle")
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Count("Hit")).toBe(2)
			local hits = {}
			for _, event in ring.Events do
				if event.Type == "Hit" then
					table.insert(hits, event)
				end
			end
			local second = hits[2]
			expect(second.Combo).toBe(2)
			expect(second.Damage).toBeNear(jab.Damage * (1 + ring.Config.Combo.DamageBonusPerHit))
		end)
	end)

	describe("blocking", function()
		it("takes chip damage and pays stamina for a blocked punch", function()
			local ring = newRing()
			local config = ring.Config
			local cross = config.Moves.Cross
			ring.Act(ring.B, { Type = "Block", Held = true })
			expect(ring.B.State).toBe("Blocking")
			ring.Punch(ring.A, "Cross")
			ring.Advance(landTime(config, "Cross"))
			local hit = ring.Find("Hit")
			expect(hit.Outcome).toBe("Blocked")
			local chip = cross.Damage * config.Block.DamageMultiplier
			expect(hit.Damage).toBeNear(chip)
			local guardCost = (cross.Damage - chip) * config.Block.StaminaCostPerDamage
			expect(ring.B.Stamina).toBeNear(ring.B.Stats.MaxStamina - guardCost, 0.01)
			expect(ring.B.State).toBe("BlockStun")
		end)

		it("goes back to blocking after block stun while block is held", function()
			local ring = newRing()
			ring.Act(ring.B, { Type = "Block", Held = true })
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			ring.Advance(ring.Config.Moves.Jab.BlockStun + 0.02)
			expect(ring.B.State).toBe("Blocking")
			ring.Act(ring.B, { Type = "Block", Held = false })
			expect(ring.B.State).toBe("Idle")
		end)

		it("doesn't block punches from behind", function()
			local ring = newRing()
			-- B faces away from A.
			ring.Positions[ring.B] = CFrame.lookAt(Vector3.new(0, 3, -DISTANCE), Vector3.new(0, 3, -10))
			ring.Act(ring.B, { Type = "Block", Held = true })
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Find("Hit").Outcome).toBe("Hit")
		end)

		it("breaks the guard when blocking empties stamina", function()
			local ring = newRing()
			ring.Act(ring.B, { Type = "Block", Held = true })
			ring.B.Stamina = 0.5
			ring.Punch(ring.A, "Cross")
			ring.Advance(landTime(ring.Config, "Cross"))
			expect(ring.B.State).toBe("GuardBroken")
			expect(ring.Find("GuardBreak")).toBeTruthy()
		end)

		it("lets body shots through the guard for reduced damage", function()
			local ring = newRing()
			local config = ring.Config
			local cross = config.Moves.Cross
			ring.Act(ring.B, { Type = "Block", Held = true })
			ring.Punch(ring.A, "Cross", true)
			ring.Advance(landTime(config, "Cross"))
			local hit = ring.Find("Hit")
			expect(hit.Outcome).toBe("BodyThroughBlock")
			local base = cross.Damage * config.Body.DamageMultiplier
			expect(hit.Damage).toBeNear(base * config.Body.ThroughBlockDamageMultiplier)
		end)
	end)

	describe("slipping", function()
		it("slips a jab sideways and opens a counter window", function()
			local ring = newRing()
			local config = ring.Config
			expect(ring.Act(ring.B, { Type = "Slip", Direction = "Left", Seq = 1 })).toBe(true)
			expect(ring.B.State).toBe("Slipping")
			expect(ring.B.Stamina).toBeNear(ring.B.Stats.MaxStamina - config.Slip.StaminaCost)
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(config, "Jab"))
			local evaded = ring.Find("Evaded")
			expect(evaded).toBeTruthy()
			expect(evaded.Direction).toBe("Left")
			expect(ring.B.Health).toBe(ring.B.Stats.MaxHealth)
			expect(ring.B.CounterUntil).toBeGreaterThan(ring.Now)

			-- Wait for the slip to finish, then punch back: a counter hit.
			ring.Advance(config.Slip.Duration + config.Slip.Recovery - config.Moves.Jab.Windup + 0.05)
			expect(ring.B.State).toBe("Idle")
			expect(ring.Now).toBeLessThan(ring.B.CounterUntil)
			ring.Punch(ring.B, "Cross")
			ring.Advance(landTime(config, "Cross"))
			local counter = ring.Find("Hit", "Attacker", ring.B)
			expect(counter).toBeTruthy()
			expect(counter.Counter).toBe(true)
			expect(counter.Damage).toBeNear(config.Moves.Cross.Damage * config.CounterHit.DamageMultiplier)
		end)

		-- Starts `move`, then has B evade so the evasion is live when it lands.
		local function evadeAtImpact(direction: string, move: string)
			local ring = newRing()
			local config = ring.Config
			ring.Punch(ring.A, move)
			local evadeMiddle = (config.Slip.EvadeStart + config.Slip.EvadeEnd) / 2
			ring.Advance(math.max(0, config.Moves[move].Windup - evadeMiddle))
			ring.Act(ring.B, { Type = "Slip", Direction = direction, Seq = 1 })
			ring.Advance(landTime(config, move))
			return ring
		end

		it("doesn't slip a hook sideways, but can pull back from it", function()
			local sideways = evadeAtImpact("Right", "Hook")
			expect(sideways.Find("Evaded")).toBe(nil)
			expect(sideways.Find("Hit").Outcome).toBe("Hit")
			local back = evadeAtImpact("Back", "Hook")
			expect(back.Find("Evaded")).toBeTruthy()
		end)

		it("punishes a duck with an uppercut as a counter hit", function()
			local ring = evadeAtImpact("Duck", "Uppercut")
			local hit = ring.Find("Hit")
			expect(hit.Outcome).toBe("Hit")
			expect(hit.Counter).toBe(true)
		end)

		it("can't slip a body shot sideways", function()
			local ring = newRing()
			ring.Act(ring.B, { Type = "Slip", Direction = "Left", Seq = 1 })
			ring.Punch(ring.A, "Jab", true)
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Find("Hit")).toBeTruthy()
		end)

		it("gives the defender the benefit of the doubt under lag", function()
			-- B's evasion ends just before the jab lands. Without lag it hits;
			-- with a rewind covering the end of the evasion it's slipped.
			local function scenario(rewind: number)
				local ring = newRing({ Rewind = rewind })
				local config = ring.Config
				ring.Act(ring.B, { Type = "Slip", Direction = "Left", Seq = 1 })
				local delay = config.Slip.EvadeEnd - config.Moves.Jab.Windup + 0.05
				ring.Advance(delay)
				ring.Punch(ring.A, "Jab")
				ring.Advance(landTime(config, "Jab"))
				return ring
			end
			local noLag = scenario(0)
			expect(noLag.Find("Hit")).toBeTruthy()
			local laggy = scenario(0.15)
			expect(laggy.Find("Evaded")).toBeTruthy()
			expect(laggy.RewindAsked).toBe(0.15)
		end)
	end)

	describe("timing", function()
		it("trades when both punches land on the same step", function()
			local ring = newRing()
			local jab = ring.Config.Moves.Jab
			ring.Punch(ring.A, "Jab")
			ring.Punch(ring.B, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Count("Hit")).toBe(2)
			expect(ring.Count("Interrupted")).toBe(0)
			for _, event in ring.Events do
				if event.Type == "Hit" then
					expect(event.Counter).toBe(false)
					expect(event.Damage).toBeNear(jab.Damage)
				end
			end
		end)

		it("counters and interrupts a slower punch still winding up", function()
			local ring = newRing()
			local config = ring.Config
			ring.Punch(ring.A, "Jab")
			ring.Punch(ring.B, "Uppercut")
			ring.Advance(landTime(config, "Jab"))
			local hit = ring.Find("Hit")
			expect(hit.Attacker).toBe(ring.A)
			expect(hit.Counter).toBe(true)
			expect(hit.Damage).toBeNear(config.Moves.Jab.Damage * config.CounterHit.DamageMultiplier)
			expect(ring.Find("Interrupted", "Fighter", ring.B)).toBeTruthy()
			-- B's uppercut never lands.
			ring.Advance(config.Moves.Uppercut.Windup)
			expect(ring.Find("Hit", "Attacker", ring.B)).toBe(nil)
		end)
	end)

	describe("knockdowns", function()
		local function knockDownB(ring)
			ring.B.Knockdown = ring.Config.Knockdown.Threshold - 0.1
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
		end

		it("knocks down when the meter fills", function()
			local ring = newRing()
			knockDownB(ring)
			expect(ring.B.State).toBe("KnockedDown")
			expect(ring.Find("Knockdown")).toBeTruthy()
			expect(ring.B.Knockdown).toBe(0)
		end)

		it("knocks down at zero health", function()
			local ring = newRing()
			ring.B.Health = 1
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.B.State).toBe("KnockedDown")
		end)

		it("ignores punches and actions while down", function()
			local ring = newRing()
			knockDownB(ring)
			local ok, reason = ring.Punch(ring.B, "Jab")
			expect(ok).toBe(false)
			expect(reason).toBe("Down")
			ring.Advance(ring.Config.Moves.Jab.Recovery + ring.Config.Moves.Jab.WhiffRecoveryExtra + 0.05)
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Count("Hit")).toBe(1)
			expect(ring.Find("Whiff")).toBeTruthy()
		end)

		it("gets up after mashing, no earlier than the minimum count", function()
			local ring = newRing()
			local knockdown = ring.Config.Knockdown
			knockDownB(ring)
			-- Mash 10 times a second for 2 seconds.
			for _ = 1, 20 do
				local ok = ring.Act(ring.B, { Type = "Mash" })
				expect(ok).toBe(true)
				ring.Advance(0.1)
			end
			expect(ring.B.State).toBe("KnockedDown")
			expect(ring.Find("GetUp")).toBe(nil)
			-- Advance to just past the minimum count.
			local down = ring.B.Down
			local countsLeft = knockdown.MinimumCount - down.Count
			ring.Advance(down.NextCountAt - ring.Now + knockdown.CountInterval * (countsLeft - 1) + 0.02)
			expect(ring.Find("GetUp")).toBeTruthy()
			expect(ring.Count("Count")).toBe(knockdown.MinimumCount)
			expect(ring.B.State).toBe("Standing")
			expect(ring.B.Down).toBe(nil)
			expect(ring.B.Health).toBeGreaterThan(ring.B.Stats.MaxHealth * knockdown.GetUpHealthFraction - 0.001)
			ring.Advance(knockdown.StandUpInvulnerability + 0.05)
			expect(ring.B.State).toBe("Idle")
		end)

		it("rate-limits mashing", function()
			local ring = newRing()
			knockDownB(ring)
			local limit = ring.Config.Knockdown.MashMaxPressesPerSecond
			for _ = 1, limit do
				expect(ring.Act(ring.B, { Type = "Mash" })).toBe(true)
			end
			local ok, reason = ring.Act(ring.B, { Type = "Mash" })
			expect(ok).toBe(false)
			expect(reason).toBe("TooFast")
		end)

		it("refuses mashing while standing", function()
			local ring = newRing()
			local ok, reason = ring.Act(ring.A, { Type = "Mash" })
			expect(ok).toBe(false)
			expect(reason).toBe("NotDown")
		end)

		it("needs more mashing after each knockdown", function()
			local ring = newRing()
			knockDownB(ring)
			local first = ring.B.Down.Required
			ring.B.KnockdownsTaken = 2
			ring.B.Down = nil
			ring.B.State = "Idle"
			ring.B.StateEndsAt = math.huge
			ring.Advance(ring.Config.Moves.Jab.Recovery + 0.1)
			knockDownB(ring)
			expect(ring.B.Down.Required).toBeGreaterThan(first)
		end)

		it("counts out to a KO, then resets in training", function()
			local ring = newRing()
			local knockdown = ring.Config.Knockdown
			knockDownB(ring)
			ring.Advance(knockdown.CountInterval * knockdown.CountTo + 0.05)
			expect(ring.Find("KO")).toBeTruthy()
			expect(ring.Find("KO").Attacker).toBe(ring.A)
			expect(ring.Count("Count")).toBe(knockdown.CountTo)
			expect(ring.B.State).toBe("KO")
			ring.Advance(ring.Config.Training.KOResetDelay + 0.05)
			expect(ring.Find("Reset")).toBeTruthy()
			expect(ring.B.State).toBe("Idle")
			expect(ring.B.Health).toBe(ring.B.Stats.MaxHealth)
		end)

		it("stays KO'd in a bout (the bout decides what happens next)", function()
			local ring = newRing({ Context = "Bout" })
			local knockdown = ring.Config.Knockdown
			knockDownB(ring)
			ring.Advance(knockdown.CountInterval * knockdown.CountTo + ring.Config.Training.KOResetDelay + 1)
			expect(ring.B.State).toBe("KO")
			expect(ring.Find("Reset")).toBe(nil)
		end)
	end)

	describe("resources", function()
		it("regenerates stamina after the regen delay, slower while blocking", function()
			local ring = newRing()
			local stats = ring.A.Stats
			ring.A.Stamina = 50
			ring.B.Stamina = 50
			ring.A.LastStaminaSpendAt = 0
			ring.B.LastStaminaSpendAt = 0
			ring.Act(ring.B, { Type = "Block", Held = true })
			ring.Advance(stats.StaminaRegenDelay / 2)
			expect(ring.A.Stamina).toBe(50)
			ring.Advance(stats.StaminaRegenDelay / 2 + 1)
			expect(ring.A.Stamina).toBeNear(50 + stats.StaminaRegenPerSecond, stats.StaminaRegenPerSecond * 0.05)
			expect(ring.B.Stamina).toBeLessThan(ring.A.Stamina)
			expect(ring.B.Stamina).toBeGreaterThan(50)
		end)

		it("heals out of combat in training only", function()
			local training = newRing()
			local bout = newRing({ Context = "Bout" })
			for _, ring in { training, bout } do
				ring.B.Health = 50
				ring.Advance(ring.Config.Training.OutOfCombatDelay + 1)
			end
			expect(training.B.Health).toBeGreaterThan(50)
			expect(bout.B.Health).toBe(50)
		end)

		it("keeps health and stamina fractions when stats change", function()
			local ring = newRing()
			ring.A.Health = ring.A.Stats.MaxHealth / 2
			ring.Core:SetStats(ring.A, { MaxHealth = ring.A.Stats.MaxHealth * 2 })
			expect(ring.A.Health).toBeNear(ring.A.Stats.MaxHealth / 2)
		end)

		it("ignores actions from removed fighters", function()
			local ring = newRing()
			ring.Core:RemoveFighter(ring.B)
			local ok, reason = ring.Punch(ring.B, "Jab")
			expect(ok).toBe(false)
			expect(reason).toBe("Unknown")
			ring.Punch(ring.A, "Jab")
			ring.Advance(landTime(ring.Config, "Jab"))
			expect(ring.Find("Whiff")).toBeTruthy()
		end)
	end)
end)
