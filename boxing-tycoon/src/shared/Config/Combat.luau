--[[
	Combat tuning. Every number the combat rules use lives here.

	Units: seconds for times, studs for distances, points for Health /
	Stamina / Knockdown meter (each fighter has 0..Max of each).

	The server reads this table to run fights. The client reads it only to
	predict timings for animations and HUD feedback. The client never decides
	damage, so editing a copy on a cheater's machine changes nothing.

	ConfigValidator (shared/ConfigValidator) checks this table when the
	server starts and errors loudly if a value is out of range.
]]

local Combat = {}

-- Baseline fighter stats. Milestone 2 replaces these per player with values
-- derived from attributes (Power, Hand Speed, Chin, ...). Multipliers are
-- 1 = baseline, 1.1 = 10% better.
Combat.BaseStats = {
	MaxHealth = 100,
	MaxStamina = 100,
	StaminaRegenPerSecond = 14,
	StaminaRegenDelay = 0.6, -- seconds after spending stamina before regen resumes
	PowerMultiplier = 1, -- scales damage dealt
	SpeedMultiplier = 1, -- divides windup and recovery times
	ChinMultiplier = 1, -- divides knockdown meter build-up taken
	DefenseMultiplier = 1, -- divides damage taken
	AccuracyRangeBonus = 0, -- studs added to every punch's reach
	RecoveryMultiplier = 1, -- scales get-up mashing and stamina regen
}

--[[
	Punches. "Lead" and "Rear" hands are for an orthodox stance; a southpaw
	stance mirrors them (Milestone 2).

	Damage          health removed on a clean head shot
	StaminaCost     stamina spent to throw it (thrown even if it misses)
	KnockdownBuild  knockdown meter added on a clean hit
	Windup          time from button press to the punch landing
	Recovery        time after landing before you can act again
	WhiffRecoveryExtra  extra recovery when the punch hits nothing
	HitStun         how long a clean hit stops the target from acting
	BlockStun       how long a blocked hit freezes the blocker
	Range           reach in studs, measured forward from the attacker's root
	HalfWidth       half the hitbox width; wide for hooks, narrow for straights
	EvadedBy        which evasions make this punch miss: Side (slip left or
	                right), Duck, Back (pull back)
	PunishesDuck    hitting a ducking target counts as a counter hit
]]
Combat.Moves = {
	Jab = {
		Hand = "Lead",
		Damage = 4,
		StaminaCost = 3,
		KnockdownBuild = 3,
		Windup = 0.12,
		Recovery = 0.16,
		WhiffRecoveryExtra = 0.06,
		HitStun = 0.2,
		BlockStun = 0.1,
		Range = 5.5,
		HalfWidth = 1,
		EvadedBy = { Side = true, Duck = true, Back = true },
		PunishesDuck = false,
	},
	Cross = {
		Hand = "Rear",
		Damage = 8,
		StaminaCost = 7,
		KnockdownBuild = 7,
		Windup = 0.22,
		Recovery = 0.26,
		WhiffRecoveryExtra = 0.12,
		HitStun = 0.32,
		BlockStun = 0.16,
		Range = 5.5,
		HalfWidth = 1,
		EvadedBy = { Side = true, Duck = true, Back = true },
		PunishesDuck = false,
	},
	Hook = {
		Hand = "Lead",
		Damage = 10,
		StaminaCost = 9,
		KnockdownBuild = 11,
		Windup = 0.28,
		Recovery = 0.32,
		WhiffRecoveryExtra = 0.18,
		HitStun = 0.4,
		BlockStun = 0.2,
		Range = 4.2,
		HalfWidth = 2.2,
		EvadedBy = { Duck = true, Back = true },
		PunishesDuck = false,
	},
	Uppercut = {
		Hand = "Rear",
		Damage = 12,
		StaminaCost = 11,
		KnockdownBuild = 15,
		Windup = 0.32,
		Recovery = 0.38,
		WhiffRecoveryExtra = 0.22,
		HitStun = 0.45,
		BlockStun = 0.2,
		Range = 3.6,
		HalfWidth = 1.2,
		EvadedBy = { Side = true, Back = true },
		PunishesDuck = true,
	},
}

-- Display order for UI and control hints.
Combat.MoveOrder = { "Jab", "Cross", "Hook", "Uppercut" }

-- Holding the Body modifier turns any punch into a body shot.
Combat.Body = {
	DamageMultiplier = 0.8,
	KnockdownBuildMultiplier = 0.3,
	StaminaDrainPerDamage = 1.2, -- target loses this much stamina per point of body damage
	ThroughBlockDamageMultiplier = 0.5, -- a high guard only half-stops body shots
	EvadedBy = { Back = true }, -- body shots can't be slipped or ducked, only pulled away from
}

Combat.Block = {
	DamageMultiplier = 0.15, -- chip damage that gets through the guard on head shots
	KnockdownBuildMultiplier = 0.15,
	StaminaCostPerDamage = 0.8, -- blocker spends stamina per point of (unreduced) damage absorbed
	FrontArcDegrees = 140, -- the guard only works against punches from within this arc in front
	GuardBreakStun = 0.8, -- stun when a block empties your stamina
	RegenMultiplier = 0.4, -- stamina regen while holding block
}

Combat.Slip = {
	Directions = { "Left", "Right", "Back", "Duck" },
	-- Which EvadedBy key each direction counts as.
	Kinds = { Left = "Side", Right = "Side", Back = "Back", Duck = "Duck" },
	StaminaCost = 5,
	Duration = 0.32, -- whole slip motion
	EvadeStart = 0, -- invulnerability window, measured from the start of the slip
	EvadeEnd = 0.24,
	Recovery = 0.16, -- after the slip before the next action
	CounterWindow = 0.6, -- a successful slip makes your next punch a counter if thrown within this
}

-- Counter hits: landing on someone who is mid-windup, punishing a duck with
-- an uppercut, or punching right after a successful slip.
Combat.CounterHit = {
	DamageMultiplier = 1.3,
	KnockdownBuildMultiplier = 1.5,
}

-- Consecutive landed punches within Window seconds of each other.
Combat.Combo = {
	Window = 0.8,
	DamageBonusPerHit = 0.05, -- +5% per hit after the first
	MaxBonus = 0.25,
}

Combat.Knockdown = {
	Threshold = 100, -- knockdown meter at which you go down
	DecayPerSecond = 5, -- meter drains this fast once you stop getting hit...
	DecayDelay = 2.5, -- ...after this many seconds
	CountInterval = 0.8, -- seconds per referee count
	CountTo = 10, -- reach this count while down and it's a KO
	MinimumCount = 4, -- the earliest count you're allowed to stand at
	MashProgressPerPress = 0.06,
	PassiveProgressPerSecond = 0.04,
	MashMaxPressesPerSecond = 12, -- presses beyond this rate are ignored (anti-autoclicker)
	RequiredProgressBase = 1,
	RequiredPerPreviousKnockdown = 0.3, -- each knockdown makes the next get-up harder
	LowHealthExtraRequired = 0.6, -- scaled by missing health: 0 at full health, all of it at 0 health
	GetUpHealthFraction = 0.3, -- you rise with at least this fraction of max health
	GetUpStaminaFraction = 0.5,
	StandUpInvulnerability = 1.2, -- seconds you can't be hit (or act) after rising
}

-- Training rules: outside a bout, nobody stays hurt for long.
Combat.Training = {
	OutOfCombatDelay = 4, -- seconds without taking damage before health regen starts
	HealthRegenPerSecond = 10,
	KOResetDelay = 3, -- seconds a knocked-out fighter stays down before resetting
}

-- A punch pressed slightly before you're free is remembered and thrown as
-- soon as possible, so combos don't get eaten by latency.
Combat.InputBufferSeconds = 0.2

Combat.Hitbox = {
	TargetRadius = 1.2, -- every fighter is treated as a cylinder this wide
	MaxVerticalDifference = 4, -- studs; stops hits across floors
	HeadHeight = 1.6, -- where hit effects appear relative to the target's root
	BodyHeight = 0.3,
}

--[[
	Lag compensation. When a punch resolves on the server, the target is
	checked where the attacker saw them, not where they are now:

	    rewind = min(ping * PingMultiplier + ExtraSeconds, MaxRewindSeconds)

	ping comes from Player:GetNetworkPing(). PingMultiplier = 1 treats it as
	round-trip time, which matches the timeline in docs/ARCHITECTURE.md.
	MaxRewindSeconds stops very laggy players from hitting people who have
	long since moved.
]]
Combat.LagCompensation = {
	Enabled = true,
	PingMultiplier = 1,
	ExtraSeconds = 0.05, -- roughly Roblox's interpolation delay for other characters
	MaxRewindSeconds = 0.3,
	HistorySeconds = 1, -- how much position history the server keeps per fighter
}

Combat.Replication = {
	FxRadius = 150, -- players farther than this from a hit don't get its effects
}

Combat.Rules = {
	-- Milestone 1 is training only: players can hit NPCs and NPCs can hit
	-- players, but players can't hit each other. Sparring (M4) and ranked
	-- bouts (M5) open player-vs-player inside their own arenas.
	AllowPlayerVsPlayer = false,
}

return Combat
