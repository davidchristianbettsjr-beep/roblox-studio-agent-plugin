--[[
	Control bindings for keyboard and mouse, gamepad and touch.

	Keyboard and gamepad entries are names of Enum.KeyCode items ("J",
	"ButtonX") or Enum.UserInputType items ("MouseButton1"). Each action can
	have several bindings. ConfigValidator rejects names that don't exist.

	Actions:
	  Jab, Cross, Hook, Uppercut   punches (also mash to get up when knocked down)
	  Body                         hold, then punch, to throw a body shot
	  Block                        hold to keep your guard up
	  Slip                         dodge; direction comes from your movement input:
	                               left/right = slip, back = pull back, none/forward = duck
	  LockOn                       face the nearest opponent (toggle)
]]

local Controls = {}

Controls.Actions = { "Jab", "Cross", "Hook", "Uppercut", "Body", "Block", "Slip", "LockOn" }

-- Actions that are held rather than tapped.
Controls.HoldActions = { Body = true, Block = true }

Controls.Keyboard = {
	Jab = { "MouseButton1", "J" },
	Cross = { "E", "K" },
	Hook = { "R", "L" },
	Uppercut = { "T", "I" },
	Body = { "LeftShift" },
	Block = { "F" },
	Slip = { "Space", "Q" },
	LockOn = { "MouseButton3", "G" },
}

Controls.Gamepad = {
	Jab = { "ButtonX" },
	Cross = { "ButtonY" },
	Hook = { "ButtonB" },
	Uppercut = { "ButtonR1", "ButtonR2" },
	Body = { "ButtonL1" },
	Block = { "ButtonL2" },
	Slip = { "ButtonA" },
	LockOn = { "ButtonR3" },
}

-- On-screen buttons for phones and tablets. Offset is in pixels from the
-- bottom-right corner of the screen to the button's center.
Controls.Touch = {
	ButtonSize = 64,
	SmallScreenScale = 0.85, -- applied when the screen is shorter than 500 px
	Buttons = {
		{ Action = "Jab", Label = "JAB", Offset = { -150, -95 } },
		{ Action = "Cross", Label = "CROSS", Offset = { -75, -150 } },
		{ Action = "Hook", Label = "HOOK", Offset = { -225, -150 } },
		{ Action = "Uppercut", Label = "UPPER", Offset = { -150, -205 } },
		{ Action = "Block", Label = "BLOCK", Offset = { -60, -60 } },
		{ Action = "Slip", Label = "SLIP", Offset = { -245, -70 } },
		{ Action = "Body", Label = "BODY", Offset = { -305, -150 } },
		{ Action = "LockOn", Label = "LOCK", Offset = { -60, -245 } },
	},
}

-- Context action priority. Higher than Roblox's default character controls
-- so punches win over anything else bound to the same key in a combat zone.
Controls.ActionPriority = 2000

return Controls
