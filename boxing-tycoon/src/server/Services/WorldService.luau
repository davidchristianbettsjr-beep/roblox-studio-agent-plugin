--[[
	WorldService: builds a placeholder practice ring for Milestone 1 if the
	place doesn't have one, so the game is playable from an empty Baseplate.

	It only builds what's missing: once you build a real TrainingArea in
	Studio (with a CombatZone part and a DummySpawn part, see
	docs/ARCHITECTURE.md "Level design hooks"), this does nothing.

	About 25 parts in total: canvas, 4 posts, 12 ropes, plus invisible
	markers. Ropes don't collide, so players can walk in from any side.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldConfig = require(Shared.Config.World)

local ServerRoot = script.Parent.Parent
local Zones = require(ServerRoot.World.Zones)

local WorldService = {}

local function makePart(props: { [string]: any }): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		if key ~= "Parent" then
			(part :: any)[key] = value
		end
	end
	-- Parent last, once every property is set.
	part.Parent = props.Parent
	return part
end

local function findGroundY(x: number, z: number, exclude: { Instance }): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	local result = workspace:Raycast(Vector3.new(x, 500, z), Vector3.new(0, -1000, 0), params)
	return if result then result.Position.Y else nil
end

local function hasSpawnLocation(): boolean
	for _, descendant in workspace:GetDescendants() do
		if descendant:IsA("SpawnLocation") then
			return true
		end
	end
	return false
end

local function buildTrainingArea()
	local config = WorldConfig.TrainingArea
	local center = config.Center
	local model = Instance.new("Model")
	model.Name = config.ModelName

	local groundY = findGroundY(center.X, center.Z, {})
	if groundY == nil then
		local groundConfig = WorldConfig.FallbackGround
		makePart({
			Name = "Ground",
			Size = groundConfig.Size,
			Position = Vector3.new(center.X, -groundConfig.Size.Y / 2, center.Z),
			Color = groundConfig.Color,
			Material = Enum.Material.Grass,
			Parent = model,
		})
		groundY = 0
	end
	local floorY = groundY :: number

	local size = config.RingSize
	local half = size / 2
	local canvasTop = floorY + config.CanvasThickness

	makePart({
		Name = "Canvas",
		Size = Vector3.new(size, config.CanvasThickness, size),
		Position = Vector3.new(center.X, floorY + config.CanvasThickness / 2, center.Z),
		Color = config.CanvasColor,
		Material = Enum.Material.Fabric,
		Parent = model,
	})

	-- Corner posts (cylinders lie along X, so turn them upright).
	local corners = {
		Vector3.new(-half, 0, -half),
		Vector3.new(half, 0, -half),
		Vector3.new(half, 0, half),
		Vector3.new(-half, 0, half),
	}
	for index, corner in corners do
		local base = Vector3.new(center.X, canvasTop, center.Z) + corner
		makePart({
			Name = `Post{index}`,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(config.PostHeight, 0.8, 0.8),
			CFrame = CFrame.new(base + Vector3.new(0, config.PostHeight / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			Color = config.PostColor,
			Material = Enum.Material.Metal,
			Parent = model,
		})
	end

	-- Ropes between consecutive corners.
	for index, corner in corners do
		local nextCorner = corners[index % 4 + 1]
		local midpoint = (corner + nextCorner) / 2
		local alongX = math.abs(corner.X - nextCorner.X) > 0.1
		for ropeIndex, height in config.RopeHeights do
			makePart({
				Name = `Rope{index}_{ropeIndex}`,
				Size = if alongX then Vector3.new(size, 0.22, 0.22) else Vector3.new(0.22, 0.22, size),
				Position = Vector3.new(center.X, canvasTop + height, center.Z) + midpoint,
				Color = config.RopeColor,
				Material = Enum.Material.SmoothPlastic,
				CanCollide = false,
				Parent = model,
			})
		end
	end

	-- The fight area (invisible).
	local zoneSize = size + config.ZoneMargin * 2
	local zone = makePart({
		Name = "CombatZone",
		Size = Vector3.new(zoneSize, config.ZoneHeight, zoneSize),
		Position = Vector3.new(center.X, floorY + config.ZoneHeight / 2, center.Z),
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Parent = model,
	})
	CollectionService:AddTag(zone, Zones.Tag)

	-- Where the dummy stands (invisible; its bottom is the floor).
	local dummyPosition = Vector3.new(center.X, canvasTop + 0.5, center.Z) + config.DummyOffset
	local spawnMarker = makePart({
		Name = "DummySpawn",
		Size = Vector3.new(1, 1, 1),
		-- Facing +Z: toward the side players enter from.
		CFrame = CFrame.lookAt(dummyPosition, dummyPosition + Vector3.new(0, 0, 1)),
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Parent = model,
	})
	spawnMarker:SetAttribute("DummyId", "TrainingRing")
	CollectionService:AddTag(spawnMarker, "DummySpawn")

	-- Control panel for the dummy's mode.
	local panelPosition = Vector3.new(center.X, canvasTop + 1.75, center.Z) + config.PanelOffset
	local panel = makePart({
		Name = "DummyPanel",
		Size = Vector3.new(2, 3.5, 1),
		CFrame = CFrame.lookAt(panelPosition, panelPosition + Vector3.new(0, 0, 1)),
		Color = Color3.fromRGB(35, 35, 40),
		Material = Enum.Material.SmoothPlastic,
		Parent = model,
	})
	panel:SetAttribute("DummyId", "TrainingRing")
	CollectionService:AddTag(panel, "DummyPanel")

	if not hasSpawnLocation() then
		local spawnPosition = Vector3.new(center.X, floorY + 0.5, center.Z + half + 12)
		local spawnLocation = Instance.new("SpawnLocation")
		spawnLocation.Anchored = true
		spawnLocation.Size = Vector3.new(8, 1, 8)
		spawnLocation.CFrame = CFrame.lookAt(spawnPosition, Vector3.new(center.X, spawnPosition.Y, center.Z))
		spawnLocation.Duration = 0
		spawnLocation.Parent = model
	end

	model.Parent = workspace
	return model
end

function WorldService:Init()
	if workspace:FindFirstChild(WorldConfig.TrainingArea.ModelName) == nil then
		buildTrainingArea()
	end
end

return WorldService
