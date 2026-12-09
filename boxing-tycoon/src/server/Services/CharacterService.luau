--[[
	CharacterService: one place that waits for a character to be usable
	(Humanoid and HumanoidRootPart present) and tells everyone else.
	Other services listen to CharacterReady / CharacterRemoving instead of
	each hooking CharacterAdded and racing each other.

	Also adds the placeholder boxing gloves (Config/Appearance) until real
	glove models arrive with equipment in Milestone 3.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AppearanceConfig = require(Shared.Config.Appearance)
local Signal = require(Shared.Util.Signal)

local CharacterService = {}

-- (player, character, humanoid, rootPart)
CharacterService.CharacterReady = Signal.new()
-- (player, character)
CharacterService.CharacterRemoving = Signal.new()

local READY_TIMEOUT = 10

-- Welds a sphere "glove" to each hand of an R15 rig. Returns the gloves.
function CharacterService:AddPlaceholderGloves(model: Model, color: Color3): { BasePart }
	local settings = AppearanceConfig.PlaceholderGloves
	local gloves = {}
	if not settings.Enabled then
		return gloves
	end
	for _, handName in { "LeftHand", "RightHand" } do
		local hand = model:FindFirstChild(handName)
		if hand and hand:IsA("BasePart") and hand:FindFirstChild("PlaceholderGlove") == nil then
			local glove = Instance.new("Part")
			glove.Name = "PlaceholderGlove"
			glove.Shape = Enum.PartType.Ball
			glove.Size = Vector3.one * settings.Size
			glove.Color = color
			glove.Material = Enum.Material.SmoothPlastic
			glove.CanCollide = false
			glove.CanQuery = false
			glove.CanTouch = false
			glove.Massless = true
			glove.CastShadow = false
			glove.CFrame = hand.CFrame
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = hand
			weld.Part1 = glove
			weld.Parent = glove
			glove.Parent = hand
			table.insert(gloves, glove)
		end
	end
	return gloves
end

local function onCharacterAdded(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", READY_TIMEOUT)
	local root = character:WaitForChild("HumanoidRootPart", READY_TIMEOUT)
	if humanoid == nil or root == nil or character.Parent == nil or player.Character ~= character then
		return
	end
	-- Hands load with the rest of the body; wait briefly so gloves attach.
	character:WaitForChild("RightHand", 2)
	CharacterService:AddPlaceholderGloves(character, AppearanceConfig.PlaceholderGloves.PlayerColor)
	CharacterService.CharacterReady:Fire(player, character, humanoid, root)
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	player.CharacterRemoving:Connect(function(character)
		CharacterService.CharacterRemoving:Fire(player, character)
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
end

function CharacterService:Start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return CharacterService
