--[[
	The training dummy in the practice ring. It fights with the same combat
	rules as players, so it's also the first test of the NPC hooks that the
	CPU opponents in Milestone 2 build on.

	Walk up to the control panel next to it to cycle through modes:
	  Passive  stands still and takes punches
	  Guard    holds a high guard (try body shots and guard breaks)
	  Counter  jabs back now and then (practice blocking and slipping)
]]

local TrainingDummy = {}

TrainingDummy.Modes = { "Passive", "Guard", "Counter" }
TrainingDummy.DefaultMode = "Passive"

TrainingDummy.ModeDescriptions = {
	Passive = "Stands still",
	Guard = "Holds a high guard",
	Counter = "Jabs back",
}

-- Overrides on top of Combat.BaseStats.
TrainingDummy.Stats = {
	MaxHealth = 250,
	MaxStamina = 1000, -- the dummy shouldn't run out of gas
	StaminaRegenPerSecond = 200,
}

TrainingDummy.ThinkInterval = 0.1 -- seconds between AI decisions
TrainingDummy.FacingRange = 20 -- turns to face players within this many studs
TrainingDummy.TurnSpeedDegrees = 270 -- per second

TrainingDummy.Counter = {
	Move = "Jab",
	Interval = 2.2, -- seconds between counter jabs
	Range = 5, -- only jabs when a player is this close
	Jitter = 0.5, -- random extra delay so the rhythm isn't predictable
}

TrainingDummy.MashPressesPerSecond = 6 -- how fast the dummy mashes to get up

TrainingDummy.Appearance = {
	SkinColor = Color3.fromRGB(196, 160, 112),
	TorsoColor = Color3.fromRGB(120, 85, 60),
	LegColor = Color3.fromRGB(60, 60, 70),
}

TrainingDummy.ControlPanelCooldown = 0.4 -- seconds between mode changes per player

return TrainingDummy
