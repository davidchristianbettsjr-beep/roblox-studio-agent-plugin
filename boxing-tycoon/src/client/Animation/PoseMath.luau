--[[
	Math for the procedural pose fallback (Config/ProceduralPoses): turning
	a joint spec into a CFrame, mirroring poses for southpaws, adding the
	body-shot adjustment, and the weight curve of a punch over time.
	Pure functions, unit-tested in tests/specs/PoseMath.spec.luau.
]]

local PoseMath = {}

local MIRRORED_NAMES = {
	LeftShoulder = "RightShoulder",
	RightShoulder = "LeftShoulder",
	LeftElbow = "RightElbow",
	RightElbow = "LeftElbow",
}

-- Joint spec -> CFrame:
-- Offset, then Turn (Y), Raise (X), Tilt (Z), Roll (Y), applied in that order.
function PoseMath.JointCFrame(spec: { [string]: any }): CFrame
	local offset = spec.Offset
	local cframe = if offset then CFrame.new(offset[1], offset[2], offset[3]) else CFrame.identity
	return cframe
		* CFrame.Angles(0, math.rad(spec.Turn or 0), 0)
		* CFrame.Angles(math.rad(spec.Raise or 0), 0, 0)
		* CFrame.Angles(0, 0, math.rad(spec.Tilt or 0))
		* CFrame.Angles(0, math.rad(spec.Roll or 0), 0)
end

-- Every joint of a pose as CFrames.
function PoseMath.Build(pose: { [string]: any }): { [string]: CFrame }
	local result = {}
	for joint, spec in pose do
		result[joint] = PoseMath.JointCFrame(spec)
	end
	return result
end

-- Left/right swapped: for southpaw fighters (lead hand = right).
function PoseMath.Mirror(pose: { [string]: any }): { [string]: any }
	local mirrored = {}
	for joint, spec in pose do
		local copy = table.clone(spec)
		copy.Turn = if spec.Turn then -spec.Turn else nil
		copy.Tilt = if spec.Tilt then -spec.Tilt else nil
		copy.Roll = if spec.Roll then -spec.Roll else nil
		if spec.Offset then
			copy.Offset = { -spec.Offset[1], spec.Offset[2], spec.Offset[3] }
		end
		mirrored[MIRRORED_NAMES[joint] or joint] = copy
	end
	return mirrored
end

-- A punch pose turned into its body-shot version: the punching arm aims
-- lower, the torso leans in and the knees bend.
function PoseMath.WithBody(pose: { [string]: any }, punchingShoulder: string, adjust: { [string]: number })
	local result = {}
	for joint, spec in pose do
		result[joint] = table.clone(spec)
	end
	local shoulder = result[punchingShoulder] or {}
	shoulder.Raise = (shoulder.Raise or 0) + adjust.ShoulderRaise
	result[punchingShoulder] = shoulder

	local waist = result.Waist or {}
	waist.Raise = (waist.Raise or 0) + adjust.WaistRaise
	result.Waist = waist

	local root = result.Root or {}
	local offset = root.Offset or { 0, 0, 0 }
	root.Offset = { offset[1], offset[2] - adjust.Drop, offset[3] }
	result.Root = root
	return result
end

--[[
	How far into a pose an action is, 0..1, at `elapsed` seconds:
	accelerates in over `windup` (punches snap out), holds for `hold`,
	eases back out over `recover`. Returns 0 and true once finished.
]]
function PoseMath.Envelope(elapsed: number, windup: number, hold: number, recover: number): (number, boolean)
	if elapsed < 0 then
		return 0, false
	end
	if elapsed < windup then
		local t = elapsed / windup
		return t * t, false
	end
	elapsed -= windup
	if elapsed < hold then
		return 1, false
	end
	elapsed -= hold
	if elapsed < recover then
		local t = elapsed / recover
		return 1 - t * t * (3 - 2 * t), false
	end
	return 0, true
end

return PoseMath
