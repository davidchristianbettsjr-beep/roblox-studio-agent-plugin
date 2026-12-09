--[[
	Drives R15 joints directly to fake animations until real ones exist.

	Each rig has:
	  - a base pose (Guard, Block, KnockedDown, or none) that it blends
	    toward smoothly;
	  - at most one action (a punch, slip or hit reaction) layered on top,
	    weighted by PoseMath.Envelope.

	Every frame, after Roblox's Animator has run (RunService.PreSimulation),
	the result is written to each Motor6D's Transform. That overrides the
	default walk/idle animation for the upper body only; legs keep walking.
	Joints that stop being driven are reset to identity so nothing sticks.

	Purely visual and local to this client: other players see their own
	client's version of the same poses, driven by the same server events.
]]

local PoseMath = require(script.Parent.PoseMath)

local JOINTS = {
	LeftShoulder = { "LeftUpperArm", "LeftShoulder" },
	LeftElbow = { "LeftLowerArm", "LeftElbow" },
	RightShoulder = { "RightUpperArm", "RightShoulder" },
	RightElbow = { "RightLowerArm", "RightElbow" },
	Waist = { "UpperTorso", "Waist" },
	Neck = { "Head", "Neck" },
	Root = { "LowerTorso", "Root" },
}

local ProceduralAnimator = {}

type Rig = {
	Model: Model,
	Motors: { [string]: Motor6D },
	BaseTarget: { [string]: CFrame }?,
	BaseCurrent: { [string]: CFrame },
	Action: { Pose: { [string]: CFrame }, StartedAt: number, Windup: number, Hold: number, Recover: number }?,
	Driven: { [string]: boolean },
}

local rigs: { [Model]: Rig } = {}

local function findMotors(model: Model): { [string]: Motor6D }
	local motors = {}
	for name, path in JOINTS do
		local part = model:FindFirstChild(path[1])
		local motor = part and part:FindFirstChild(path[2])
		if motor and motor:IsA("Motor6D") then
			motors[name] = motor
		end
	end
	return motors
end

local function getRig(model: Model): Rig?
	local rig = rigs[model]
	if rig then
		return rig
	end
	local motors = findMotors(model)
	if next(motors) == nil then
		return nil -- not an R15 rig (or not loaded yet)
	end
	rig = {
		Model = model,
		Motors = motors,
		BaseTarget = nil,
		BaseCurrent = {},
		Action = nil,
		Driven = {},
	}
	rigs[model] = rig
	return rig
end

-- Set the held pose (built CFrames from PoseMath.Build), or nil for none.
function ProceduralAnimator.SetBase(model: Model, pose: { [string]: CFrame }?)
	local rig = getRig(model)
	if rig then
		rig.BaseTarget = pose
	end
end

-- Play an action pose over windup + hold + recover seconds.
function ProceduralAnimator.PlayAction(
	model: Model,
	pose: { [string]: CFrame },
	windup: number,
	hold: number,
	recover: number
)
	local rig = getRig(model)
	if rig then
		rig.Action = {
			Pose = pose,
			StartedAt = os.clock(),
			Windup = math.max(windup, 0.01),
			Hold = hold,
			Recover = math.max(recover, 0.01),
		}
	end
end

function ProceduralAnimator.StopAction(model: Model)
	local rig = rigs[model]
	if rig then
		rig.Action = nil
	end
end

function ProceduralAnimator.Forget(model: Model)
	local rig = rigs[model]
	if rig == nil then
		return
	end
	for name in rig.Driven do
		local motor = rig.Motors[name]
		if motor and motor.Parent then
			motor.Transform = CFrame.identity
		end
	end
	rigs[model] = nil
end

-- Advance every rig. `cameraPosition` and `maxDistance` skip far-away rigs.
function ProceduralAnimator.Step(dt: number, blendSpeed: number, cameraPosition: Vector3?, maxDistance: number)
	local now = os.clock()
	local alpha = 1 - math.exp(-blendSpeed * dt)

	for model, rig in rigs do
		if model.Parent == nil then
			rigs[model] = nil
			continue
		end
		if cameraPosition then
			local pivot = model:GetPivot().Position
			if (pivot - cameraPosition).Magnitude > maxDistance then
				continue
			end
		end

		-- Blend the base pose toward its target (or back to rest).
		local target = rig.BaseTarget
		for name in rig.Motors do
			local goal = if target then target[name] else nil
			local current = rig.BaseCurrent[name]
			if goal then
				rig.BaseCurrent[name] = (current or CFrame.identity):Lerp(goal, alpha)
			elseif current then
				local relaxed = current:Lerp(CFrame.identity, alpha)
				local settled = relaxed.Position.Magnitude < 0.01
					and relaxed.LookVector:Dot(Vector3.new(0, 0, -1)) > 0.9999
				rig.BaseCurrent[name] = if settled then nil else relaxed
			end
		end

		-- Layer the action on top.
		local action = rig.Action
		local weight = 0
		if action then
			local finished
			weight, finished = PoseMath.Envelope(now - action.StartedAt, action.Windup, action.Hold, action.Recover)
			if finished then
				rig.Action = nil
				action = nil
			end
		end

		local driven: { [string]: boolean } = {}
		for name, motor in rig.Motors do
			local base = rig.BaseCurrent[name]
			local actionPose = if action then action.Pose[name] else nil
			local final: CFrame? = nil
			if actionPose then
				final = (base or CFrame.identity):Lerp(actionPose, weight)
			elseif base then
				final = base
			end
			if final then
				motor.Transform = final
				driven[name] = true
			elseif rig.Driven[name] then
				motor.Transform = CFrame.identity
			end
		end
		rig.Driven = driven
	end
end

return ProceduralAnimator
