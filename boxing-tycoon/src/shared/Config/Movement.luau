--[[
	Movement tuning.

	Roblox simulates each player's own character on their machine, so the
	client applies these speeds. The server publishes the baseline as
	character attributes and checks that nobody moves faster than it allows
	(see SpeedCheck below and server/Services/MovementService).
]]

local Movement = {}

-- Outside combat zones (hub, gym plots).
Movement.Default = {
	WalkSpeed = 16,
	JumpHeight = 7.2,
}

-- Inside a combat zone (ring, training area). No jumping in the ring.
Movement.Stance = {
	WalkSpeed = 12,
	JumpHeight = 0,
}

-- Applied on top of the stance speed while in each combat state.
Movement.StateSpeedMultipliers = {
	Idle = 1,
	Blocking = 0.55,
	Windup = 0.6,
	Recovery = 0.75,
	Slipping = 1,
	HitStun = 0.35,
	BlockStun = 0.5,
	GuardBroken = 0.3,
	KnockedDown = 0,
	Standing = 0,
	KO = 0,
}

-- How far each slip moves you (studs) and how long that movement takes.
-- Duck doesn't move you; it lowers your head under hooks and straights.
Movement.Slip = {
	Distance = { Left = 2.4, Right = 2.4, Back = 3.2, Duck = 0 },
	MoveSeconds = 0.18,
}

Movement.LockOn = {
	Range = 28, -- how far away a target can be when you lock on
	BreakRange = 40, -- the lock drops if the target gets this far away
	AutoLockInCombatZone = true, -- lock onto the nearest opponent when you enter a combat zone
	Responsiveness = 35, -- how quickly you turn to face the target (AlignOrientation, max 200)
}

-- How often the server checks which zone each player is in.
Movement.ZoneCheckInterval = 0.25

-- Server-side speed check (anti-teleport / anti-speed-hack).
Movement.SpeedCheck = {
	Enabled = true,
	Interval = 0.5, -- seconds between samples
	Tolerance = 1.4, -- allowed speed = WalkSpeed * Tolerance ...
	BurstAllowanceStuds = 4, -- ... plus this many studs per sample (slips, knockback, physics jitter)
	ViolationsBeforeFlag = 3, -- consecutive violations before a player is flagged
	RubberBand = false, -- also move flagged players back to their last valid position
}

return Movement
