--[[
	LockOnController: keeps you facing an opponent so punches land where
	you aim them and you can circle them with your movement keys. Works the
	same with mouse, gamepad and touch, which matters on mobile where
	there's no mouse to aim with.

	Your character is turned by an AlignOrientation constraint (smooth and
	physics-friendly) rather than by setting its CFrame every frame. The
	target gets an outline (Highlight).

	With Config/Movement.LockOn.AutoLockInCombatZone (and the AutoLockOn
	setting), you lock onto the nearest opponent when you step into a combat
	zone. Pressing Lock-On while locked releases it until you leave and
	re-enter the zone.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MovementConfig = require(Shared.Config.Movement)
local UIConfig = require(Shared.Config.UI)
local Signal = require(Shared.Util.Signal)

local DataController = require(script.Parent.DataController)

local LocalPlayer = Players.LocalPlayer

local LockOnController = {}

-- (target: Model?)
LockOnController.TargetChanged = Signal.new()

local target: Model? = nil
local align: AlignOrientation? = nil
local highlight: Highlight? = nil
local manuallyReleased = false
local lastAutoTry = 0

local function getRoot(model: Model?): BasePart?
	if model == nil then
		return nil
	end
	return model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function ownParts(): (Humanoid?, BasePart?)
	local character = LocalPlayer.Character
	if character == nil then
		return nil, nil
	end
	return character:FindFirstChildOfClass("Humanoid"), getRoot(character)
end

local function isValidTarget(model: Model, root: BasePart, maxDistance: number): boolean
	if model == LocalPlayer.Character or model.Parent == nil then
		return false
	end
	if model:GetAttribute("CombatState") == "KO" or not model:GetAttribute("InCombatZone") then
		return false
	end
	local targetRoot = getRoot(model)
	return targetRoot ~= nil and (targetRoot.Position - root.Position).Magnitude <= maxDistance
end

local function ensureAlign(root: BasePart): AlignOrientation
	if align and align.Parent == root then
		return align
	end
	local attachment = root:FindFirstChild("LockOnAttachment") :: Attachment?
	if attachment == nil then
		attachment = Instance.new("Attachment")
		attachment.Name = "LockOnAttachment"
		attachment.Parent = root
	end
	local constraint = Instance.new("AlignOrientation")
	constraint.Name = "LockOnAlign"
	constraint.Mode = Enum.OrientationAlignmentMode.OneAttachment
	constraint.Attachment0 = attachment
	constraint.Responsiveness = MovementConfig.LockOn.Responsiveness
	constraint.MaxTorque = math.huge
	constraint.Enabled = false
	constraint.Parent = root
	align = constraint
	return constraint
end

local function setTarget(model: Model?)
	if model == target then
		return
	end
	target = model
	if highlight then
		highlight:Destroy()
		highlight = nil
	end
	local humanoid = ownParts()
	if model then
		local outline = Instance.new("Highlight")
		outline.Name = "LockOnHighlight"
		outline.FillTransparency = 1
		outline.OutlineColor = UIConfig.Palettes.Default.Accent
		outline.DepthMode = Enum.HighlightDepthMode.Occluded
		outline.Adornee = model
		outline.Parent = model
		highlight = outline
		if humanoid then
			humanoid.AutoRotate = false
		end
	else
		if humanoid then
			humanoid.AutoRotate = true
		end
		if align then
			align.Enabled = false
		end
	end
	LockOnController.TargetChanged:Fire(model)
end

-- The nearest valid opponent, preferring ones in front of the camera.
local function findTarget(): Model?
	local _, root = ownParts()
	local camera = workspace.CurrentCamera
	if root == nil then
		return nil
	end
	local best, bestScore = nil, math.huge
	for _, model in CollectionService:GetTagged("Combatant") do
		if model:IsA("Model") and isValidTarget(model, root, MovementConfig.LockOn.Range) then
			local targetRoot = getRoot(model) :: BasePart
			local offset = targetRoot.Position - root.Position
			local score = offset.Magnitude
			if camera and offset.Magnitude > 0.1 then
				local facing = camera.CFrame.LookVector:Dot(offset.Unit) -- 1 = straight ahead
				score *= 1 + (1 - facing) * 0.5
			end
			if score < bestScore then
				best, bestScore = model, score
			end
		end
	end
	return best
end

function LockOnController:GetTarget(): Model?
	return target
end

function LockOnController:Toggle()
	if target then
		manuallyReleased = true
		setTarget(nil)
	else
		manuallyReleased = false
		setTarget(findTarget())
	end
end

function LockOnController:Release()
	setTarget(nil)
end

local function autoLockEnabled(): boolean
	local setting = DataController:Get({ "Settings", "AutoLockOn" })
	return MovementConfig.LockOn.AutoLockInCombatZone and setting ~= false
end

local function update()
	local humanoid, root = ownParts()
	local character = LocalPlayer.Character
	if humanoid == nil or root == nil or character == nil then
		return
	end
	local inZone = character:GetAttribute("InCombatZone") == true

	if not inZone then
		manuallyReleased = false
		if target then
			setTarget(nil)
		end
		return
	end

	if target and not isValidTarget(target, root, MovementConfig.LockOn.BreakRange) then
		setTarget(nil)
	end

	if target == nil and not manuallyReleased and autoLockEnabled() and os.clock() - lastAutoTry > 0.5 then
		lastAutoTry = os.clock()
		setTarget(findTarget())
	end

	local current = target
	if current then
		local targetRoot = getRoot(current)
		if targetRoot then
			local offset = targetRoot.Position - root.Position
			local flat = Vector3.new(offset.X, 0, offset.Z)
			if flat.Magnitude > 0.1 then
				local constraint = ensureAlign(root)
				constraint.CFrame = CFrame.lookAt(Vector3.zero, flat.Unit)
				constraint.Enabled = true
				humanoid.AutoRotate = false
			end
		end
	end
end

function LockOnController:Start()
	LocalPlayer.CharacterAdded:Connect(function()
		align = nil
		manuallyReleased = false
		setTarget(nil)
	end)
	RunService.Heartbeat:Connect(update)
end

return LockOnController
