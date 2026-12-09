--[[
	TrainingDummyService: spawns an R15 training dummy at every part tagged
	"DummySpawn", registers it as an NPC fighter, and runs its brain.

	A panel part tagged "DummyPanel" with the same DummyId attribute gets a
	ProximityPrompt that cycles the dummy's mode (Config/TrainingDummy).

	The dummy's root is anchored: it turns to face you but never moves, so
	you can practice ranges. The CPU fighters in Milestone 2 move.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AppearanceConfig = require(Shared.Config.Appearance)
local DummyConfig = require(Shared.Config.TrainingDummy)

local ServerRoot = script.Parent.Parent
local DummyBrain = require(ServerRoot.Npc.DummyBrain)
local CharacterService = require(script.Parent.CharacterService)
local CombatService = require(script.Parent.CombatService)

local TrainingDummyService = {}

type Dummy = {
	Id: string,
	Model: Model,
	Root: BasePart,
	Fighter: any,
	Mode: string,
	Memory: any,
	Prompt: ProximityPrompt?,
}

local dummies: { [string]: Dummy } = {}
local spawning: { [string]: boolean } = {}
local panelsWaiting: { [string]: BasePart } = {}
local random = Random.new()

local function modeLabel(mode: string): string
	return `{mode}: {DummyConfig.ModeDescriptions[mode] or ""}`
end

local function createRig(): Model
	local description = Instance.new("HumanoidDescription")
	local appearance = DummyConfig.Appearance
	description.HeadColor = appearance.SkinColor
	description.LeftArmColor = appearance.SkinColor
	description.RightArmColor = appearance.SkinColor
	description.TorsoColor = appearance.TorsoColor
	description.LeftLegColor = appearance.LegColor
	description.RightLegColor = appearance.LegColor

	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
	end)
	if not ok then
		-- Older engines only have the (now deprecated) synchronous name.
		ok, model = pcall(function()
			return (Players :: any):CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
		end)
	end
	if not ok then
		error(`Couldn't build the dummy rig: {tostring(model)}`)
	end
	return model
end

local function setMode(dummy: Dummy, mode: string)
	dummy.Mode = mode
	dummy.Model:SetAttribute("DummyMode", mode)
	if dummy.Prompt then
		dummy.Prompt.ObjectText = modeLabel(mode)
	end
end

local function attachPanel(dummy: Dummy, panel: BasePart)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Change dummy mode"
	prompt.ObjectText = modeLabel(dummy.Mode)
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 10
	prompt.RequiresLineOfSight = false
	prompt.Parent = panel
	dummy.Prompt = prompt

	local lastUse: { [Player]: number } = {}
	prompt.Triggered:Connect(function(player)
		local now = os.clock()
		if now - (lastUse[player] or -math.huge) < DummyConfig.ControlPanelCooldown then
			return
		end
		lastUse[player] = now
		local modes = DummyConfig.Modes
		local index = table.find(modes, dummy.Mode) or 0
		setMode(dummy, modes[index % #modes + 1])
	end)
	Players.PlayerRemoving:Connect(function(player)
		lastUse[player] = nil
	end)
end

local function spawnDummy(spawnPart: BasePart)
	local id = spawnPart:GetAttribute("DummyId") or spawnPart:GetFullName()
	if dummies[id] or spawning[id] then
		return
	end

	spawning[id] = true
	local ok, model = pcall(createRig)
	spawning[id] = nil
	if not ok then
		warn(`[TrainingDummyService] {model}`)
		return
	end

	model.Name = "TrainingDummy"
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or root == nil then
		warn("[TrainingDummyService] Dummy rig is missing its Humanoid or HumanoidRootPart")
		model:Destroy()
		return
	end
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.BreakJointsOnDeath = false
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Dead, false)
	-- Animations come from clients' procedural poses or from animation
	-- assets played server-side; the default Animate script isn't needed.
	local animate = model:FindFirstChild("Animate")
	if animate then
		animate:Destroy()
	end

	root.Anchored = true
	-- Stand on the floor: the spawn part's bottom face is floor level.
	local floorY = spawnPart.Position.Y - spawnPart.Size.Y / 2
	local height = humanoid.HipHeight + root.Size.Y / 2
	local facing = spawnPart.CFrame - spawnPart.Position
	model:PivotTo(CFrame.new(spawnPart.Position.X, floorY + height, spawnPart.Position.Z) * facing)

	model:SetAttribute("InCombatZone", true)
	model.Parent = spawnPart.Parent or workspace
	CharacterService:AddPlaceholderGloves(model, AppearanceConfig.PlaceholderGloves.DummyColor)

	local dummy: Dummy = {
		Id = id,
		Model = model,
		Root = root,
		Fighter = CombatService:RegisterNpc(model, root, DummyConfig.Stats),
		Mode = DummyConfig.DefaultMode,
		Memory = DummyBrain.NewMemory(),
		Prompt = nil,
	}
	dummies[id] = dummy
	setMode(dummy, dummy.Mode)

	local panel = panelsWaiting[id]
	if panel then
		panelsWaiting[id] = nil
		attachPanel(dummy, panel)
	end
end

local function onPanel(panel: Instance)
	if not panel:IsA("BasePart") then
		return
	end
	local id = panel:GetAttribute("DummyId")
	if id == nil then
		return
	end
	local dummy = dummies[id]
	if dummy then
		attachPanel(dummy, panel)
	else
		panelsWaiting[id] = panel
	end
end

local function isTargetablePlayer(fighter): boolean
	return fighter.Kind == "Player" and fighter.State ~= "KO"
end

-- Turn an anchored root toward `targetPosition` at a limited rate.
local function turnToward(root: BasePart, targetPosition: Vector3, maxRadians: number)
	local position = root.Position
	local flat = Vector3.new(targetPosition.X - position.X, 0, targetPosition.Z - position.Z)
	if flat.Magnitude < 0.1 then
		return
	end
	local look = root.CFrame.LookVector
	local current = math.atan2(-look.X, -look.Z)
	local desired = math.atan2(-flat.X, -flat.Z)
	local delta = (desired - current + math.pi) % (2 * math.pi) - math.pi
	local step = math.clamp(delta, -maxRadians, maxRadians)
	root.CFrame = CFrame.new(position) * CFrame.Angles(0, current + step, 0)
end

local function think(dt: number)
	local now = os.clock()
	for id, dummy in dummies do
		if dummy.Model.Parent == nil then
			CombatService:UnregisterNpc(dummy.Fighter)
			dummies[id] = nil
			continue
		end
		local fighter = dummy.Fighter
		local target, distance = CombatService:GetNearestFighter(dummy.Root.Position, isTargetablePlayer)
		local inRange = target ~= nil and distance <= DummyConfig.FacingRange

		if inRange and fighter.State ~= "KnockedDown" and fighter.State ~= "KO" then
			local targetCFrame = CombatService:GetRootCFrame(target)
			if targetCFrame then
				turnToward(dummy.Root, targetCFrame.Position, math.rad(DummyConfig.TurnSpeedDegrees) * dt)
			end
		end

		local actions = DummyBrain.Decide(
			{
				Mode = dummy.Mode,
				State = fighter.State,
				BlockHeld = fighter.BlockHeld,
				TargetDistance = if inRange then distance else nil,
				Now = now,
				Dt = dt,
			},
			dummy.Memory,
			DummyConfig,
			function()
				return random:NextNumber()
			end
		)
		for _, action in actions do
			CombatService:NpcAction(fighter, action)
		end
	end
end

function TrainingDummyService:Start()
	CollectionService:GetInstanceAddedSignal("DummySpawn"):Connect(function(instance)
		if instance:IsA("BasePart") then
			task.spawn(spawnDummy, instance)
		end
	end)
	CollectionService:GetInstanceAddedSignal("DummyPanel"):Connect(onPanel)
	for _, panel in CollectionService:GetTagged("DummyPanel") do
		onPanel(panel)
	end
	for _, spawnPart in CollectionService:GetTagged("DummySpawn") do
		if spawnPart:IsA("BasePart") then
			task.spawn(spawnDummy, spawnPart)
		end
	end

	local accumulated = 0
	RunService.Heartbeat:Connect(function(dt)
		accumulated += dt
		if accumulated >= DummyConfig.ThinkInterval then
			local step = accumulated
			accumulated = 0
			think(step)
		end
	end)
end

return TrainingDummyService
