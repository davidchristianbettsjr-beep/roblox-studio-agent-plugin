--[[
	NameplateController: a small health / knockdown bar over every other
	fighter in a combat zone (the training dummy shows its mode too).

	Works off the "Combatant" tag and replicated attributes, so it handles
	fighters streaming in and out with StreamingEnabled for free.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.Config.Combat)
local UIConfig = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local ClientRoot = script.Parent.Parent
local Create = require(ClientRoot.UI.Create)

local LocalPlayer = Players.LocalPlayer

local NameplateController = {}

local plates: { [Model]: any } = {}

local function displayName(model: Model): string
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		return player.DisplayName
	end
	local mode = model:GetAttribute("DummyMode")
	if type(mode) == "string" then
		return `Training Dummy · {mode}`
	end
	return model.Name
end

local function addPlate(instance: Instance)
	if not instance:IsA("Model") or instance == LocalPlayer.Character or plates[instance] then
		return
	end
	local model = instance :: Model
	local adornee = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
	if adornee == nil then
		return
	end

	local palette = UIConfig.Palettes[UIConfig.DefaultPalette]
	local config = UIConfig.Nameplate
	local trove = Trove.new()

	local healthFill = Create("Frame", {
		BackgroundColor3 = palette.Health,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
	})
	local knockdownFill = Create("Frame", {
		BackgroundColor3 = palette.Knockdown,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
	})
	local nameLabel = Create("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 16),
		Font = UIConfig.Font,
		TextColor3 = palette.Text,
		TextStrokeTransparency = 0.4,
		TextSize = 14,
		Text = displayName(model),
	})
	local billboard = trove:Add(Create("BillboardGui", {
		Name = "Nameplate",
		Adornee = adornee,
		Size = UDim2.fromOffset(config.Width, 34),
		StudsOffset = Vector3.new(0, 2.2, 0),
		MaxDistance = config.MaxDistance,
		AlwaysOnTop = false,
		LightInfluence = 0,
		Parent = LocalPlayer:WaitForChild("PlayerGui"),
	}, {
		nameLabel,
		Create("Frame", {
			Position = UDim2.fromOffset(0, 18),
			Size = UDim2.new(1, 0, 0, 8),
			BackgroundColor3 = palette.Background,
			BorderSizePixel = 0,
		}, { healthFill }),
		Create("Frame", {
			Position = UDim2.fromOffset(0, 28),
			Size = UDim2.new(1, 0, 0, 4),
			BackgroundColor3 = palette.Background,
			BorderSizePixel = 0,
		}, { knockdownFill }),
	}))

	local function refresh()
		billboard.Enabled = model:GetAttribute("InCombatZone") == true
		local health = model:GetAttribute("Health") or 0
		local maxHealth = model:GetAttribute("MaxHealth") or 1
		local knockdown = model:GetAttribute("KnockdownMeter") or 0
		healthFill.Size = UDim2.fromScale(math.clamp(health / maxHealth, 0, 1), 1)
		knockdownFill.Size = UDim2.fromScale(math.clamp(knockdown / CombatConfig.Knockdown.Threshold, 0, 1), 1)
		nameLabel.Text = displayName(model)
	end

	for _, name in { "Health", "MaxHealth", "KnockdownMeter", "InCombatZone", "DummyMode" } do
		trove:Add(model:GetAttributeChangedSignal(name):Connect(refresh))
	end
	refresh()
	plates[model] = trove
end

local function removePlate(instance: Instance)
	local trove = plates[instance :: Model]
	if trove then
		plates[instance :: Model] = nil
		trove:Clean()
	end
end

function NameplateController:Start()
	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(addPlate)
	CollectionService:GetInstanceRemovedSignal("Combatant"):Connect(removePlate)
	for _, model in CollectionService:GetTagged("Combatant") do
		addPlate(model)
	end
	-- Our own character must never get a plate, even if tagged before it
	-- became LocalPlayer.Character.
	LocalPlayer.CharacterAdded:Connect(removePlate)
end

return NameplateController
