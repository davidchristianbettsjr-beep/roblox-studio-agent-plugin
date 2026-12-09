--[[
	Placeholder poses used when an animation asset isn't set
	(Config/Animations). The client bends R15 joints directly, so fights are
	readable before real animations are imported.

	Joints: LeftShoulder, LeftElbow, RightShoulder, RightElbow, Waist, Neck,
	Root. Angles are degrees, offsets are studs, all relative to the joint's
	rest pose:

	  Raise   swing forward/up (shoulders), bend (elbows), lean back (waist,
	          neck; negative leans forward)
	  Turn    rotate around the vertical axis (shoulders: positive swings the
	          right arm inward and the left arm outward; waist: positive turns
	          the torso to the left, bringing the right shoulder forward)
	  Tilt    lean sideways (waist: positive leans left)
	  Roll    twist the arm around its own length before raising it (turns
	          an elbow bend from vertical into horizontal, for hooks)
	  Offset  {x, y, z} move the joint (Root y < 0 lowers the whole body)

	Poses are for an orthodox stance (lead = left). Southpaws use mirrored
	copies, made in code.
]]

local ProceduralPoses = {}

-- Held while a fighter is in a combat zone.
ProceduralPoses.Guard = {
	LeftShoulder = { Raise = 65, Turn = -22 },
	LeftElbow = { Raise = 110 },
	RightShoulder = { Raise = 60, Turn = 22 },
	RightElbow = { Raise = 115 },
	Waist = { Turn = -8 },
}

ProceduralPoses.Block = {
	LeftShoulder = { Raise = 78, Turn = -35 },
	LeftElbow = { Raise = 130 },
	RightShoulder = { Raise = 78, Turn = 35 },
	RightElbow = { Raise = 130 },
	Waist = { Raise = -8 },
	Neck = { Raise = -10 },
}

-- Punch poses at the moment of impact.
ProceduralPoses.Jab = {
	LeftShoulder = { Raise = 90, Turn = -6 },
	LeftElbow = { Raise = 5 },
	Waist = { Turn = -12 },
}

ProceduralPoses.Cross = {
	RightShoulder = { Raise = 90, Turn = 6 },
	RightElbow = { Raise = 5 },
	Waist = { Turn = 28 },
}

ProceduralPoses.Hook = {
	LeftShoulder = { Roll = -90, Raise = 85, Turn = 30 },
	LeftElbow = { Raise = 95 },
	Waist = { Turn = -32 },
}

ProceduralPoses.Uppercut = {
	RightShoulder = { Raise = 50, Turn = 12 },
	RightElbow = { Raise = 105 },
	Waist = { Turn = 22, Raise = -8 },
	Root = { Offset = { 0, -0.3, 0 } },
}

-- Body shots reuse the punch pose with the punching arm lowered, a forward
-- lean and bent knees.
ProceduralPoses.BodyAdjust = {
	ShoulderRaise = -25,
	WaistRaise = -15,
	Drop = 0.7,
}

ProceduralPoses.SlipLeft = {
	Waist = { Tilt = 20, Turn = -10 },
	Root = { Offset = { 0, -0.4, 0 } },
}

ProceduralPoses.SlipRight = {
	Waist = { Tilt = -20, Turn = 10 },
	Root = { Offset = { 0, -0.4, 0 } },
}

ProceduralPoses.SlipBack = {
	Waist = { Raise = 18 },
	Neck = { Raise = 10 },
}

ProceduralPoses.Duck = {
	Waist = { Raise = -28 },
	Root = { Offset = { 0, -1.1, 0 } },
}

ProceduralPoses.HitHead = {
	Neck = { Raise = 25 },
	Waist = { Raise = 10 },
}

ProceduralPoses.HitBody = {
	Waist = { Raise = -22 },
	Root = { Offset = { 0, -0.3, 0 } },
}

-- Lying on the canvas.
ProceduralPoses.KnockedDown = {
	Root = { Raise = 85, Offset = { 0, -2.3, 0 } },
	LeftShoulder = { Tilt = -35 },
	RightShoulder = { Tilt = 35 },
	Neck = { Raise = -10 },
}

ProceduralPoses.Timing = {
	PunchHoldSeconds = 0.06, -- how long the punch stays extended at impact
	ReactionSeconds = 0.28, -- hit reaction length
	StateBlendSpeed = 14, -- how fast stance poses (guard, block, down) blend; higher is snappier
	MaxAnimatedDistance = 120, -- skip characters farther than this from the camera
}

return ProceduralPoses
