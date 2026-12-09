--[[
	MovementController: applies movement speeds to your own character.

	The server publishes the baseline (BaseWalkSpeed, BaseJumpHeight
	attributes, which change in combat zones). This scales it by your combat
	state (Config/Movement.StateSpeedMultipliers): slower while blocking or
	mid-punch, frozen while knocked down. It uses your predicted local state
	first, so slowing down for a punch is instant, then the server's state.

	It also performs slips: a short burst of velocity sideways or backward.
	The server's speed check allows for that burst.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MovementConfig = require(Shared.Config.Movement)

local LocalPlayer = Players.LocalPlayer

local MovementController = {}

local stateProvider: (() -> string?)? = nil
local slipEndsAt = 0
local slipVelocity: LinearVelocity? = nil

-- CombatController supplies its predicted state ("Windup", "Blocking", ...).
function MovementController:SetStateProvider(provider: () -> string?)
	stateProvider = provider
end

local function getParts(): (Humanoid?, BasePart?)
	local character = LocalPlayer.Character
	if character == nil then
		return nil, nil
	end
	return character:FindFirstChildOfClass("Humanoid"), character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function slipDirectionVector(root: BasePart, direction: string): Vector3
	local cframe = root.CFrame
	local right = Vector3.new(cframe.RightVector.X, 0, cframe.RightVector.Z)
	local forward = Vector3.new(cframe.LookVector.X, 0, cframe.LookVector.Z)
	if direction == "Left" then
		return -right.Unit
	elseif direction == "Right" then
		return right.Unit
	elseif direction == "Back" then
		return -forward.Unit
	end
	return Vector3.zero
end

local function ensureSlipVelocity(root: BasePart): LinearVelocity?
	if slipVelocity and slipVelocity.Parent == root then
		return slipVelocity
	end
	local ok, constraint = pcall(function()
		local attachment = Instance.new("Attachment")
		attachment.Name = "SlipAttachment"
		attachment.Parent = root

		local velocity = Instance.new("LinearVelocity")
		velocity.Name = "SlipVelocity"
		velocity.Attachment0 = attachment
		velocity.RelativeTo = Enum.ActuatorRelativeTo.World
		-- Constrain only the horizontal plane so gravity still works.
		velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
		velocity.PrimaryTangentAxis = Vector3.xAxis
		velocity.SecondaryTangentAxis = Vector3.zAxis
		velocity.MaxForce = 1e6
		velocity.Enabled = false
		velocity.Parent = root
		return velocity
	end)
	if not ok then
		warn("[MovementController] Couldn't create slip constraint:", constraint)
		return nil
	end
	slipVelocity = constraint
	return constraint
end

-- Move for a slip in `direction` ("Left", "Right", "Back" or "Duck").
function MovementController:ApplySlip(direction: string)
	local distance = MovementConfig.Slip.Distance[direction] or 0
	local _, root = getParts()
	if root == nil or distance <= 0 then
		return
	end
	local dir = slipDirectionVector(root, direction)
	if dir.Magnitude < 0.5 then
		return
	end
	local seconds = MovementConfig.Slip.MoveSeconds
	local velocity = dir * (distance / seconds)
	local constraint = ensureSlipVelocity(root)
	if constraint then
		constraint.PlaneVelocity = Vector2.new(velocity.X, velocity.Z)
		constraint.Enabled = true
		slipEndsAt = os.clock() + seconds
	else
		-- Fallback: a direct nudge.
		root.CFrame += dir * distance
	end
end

local function update()
	local humanoid, root = getParts()
	if humanoid == nil or root == nil then
		return
	end
	local character = humanoid.Parent :: Model
	local baseSpeed = character:GetAttribute("BaseWalkSpeed")
	local baseJump = character:GetAttribute("BaseJumpHeight")
	if type(baseSpeed) ~= "number" or type(baseJump) ~= "number" then
		return -- the server hasn't published speeds yet
	end

	local state = (stateProvider and stateProvider()) or character:GetAttribute("CombatState") or "Idle"
	-- Server-side stuns and knockdowns win over local predictions.
	local serverState = character:GetAttribute("CombatState")
	if
		serverState
		and (MovementConfig.StateSpeedMultipliers[serverState] or 1)
			< (MovementConfig.StateSpeedMultipliers[state] or 1)
	then
		state = serverState
	end
	local multiplier = if character:GetAttribute("InCombatZone")
		then MovementConfig.StateSpeedMultipliers[state] or 1
		else 1

	local walkSpeed = baseSpeed * multiplier
	if humanoid.WalkSpeed ~= walkSpeed then
		humanoid.WalkSpeed = walkSpeed
	end
	if humanoid.UseJumpPower then
		humanoid.UseJumpPower = false
	end
	if humanoid.JumpHeight ~= baseJump then
		humanoid.JumpHeight = baseJump
	end
	local canJump = baseJump > 0 and multiplier > 0
	if humanoid:GetStateEnabled(Enum.HumanoidStateType.Jumping) ~= canJump then
		humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, canJump)
	end

	if slipVelocity and slipVelocity.Enabled and os.clock() >= slipEndsAt then
		slipVelocity.Enabled = false
	end
end

function MovementController:Start()
	LocalPlayer.CharacterAdded:Connect(function()
		slipVelocity = nil
		slipEndsAt = 0
	end)
	RunService.Heartbeat:Connect(update)
end

return MovementController
