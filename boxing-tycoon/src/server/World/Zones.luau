--[[
	Combat zones: invisible, non-colliding parts tagged "CombatZone" (rings,
	the training area, arena floors). Fighting only works inside one. That
	stops players punching each other in the hub and gives level designers
	a simple way to mark where fights happen: drop in a part and tag it.
]]

local CollectionService = game:GetService("CollectionService")

local Zones = {}

Zones.Tag = "CombatZone"

-- Whether `position` is inside `part`'s box (rotation respected).
function Zones.PartContains(part: BasePart, position: Vector3): boolean
	local relative = part.CFrame:PointToObjectSpace(position)
	local half = part.Size / 2
	return math.abs(relative.X) <= half.X and math.abs(relative.Y) <= half.Y and math.abs(relative.Z) <= half.Z
end

-- The zone part containing `position`, if any.
function Zones.Find(position: Vector3): BasePart?
	for _, zone in CollectionService:GetTagged(Zones.Tag) do
		if zone:IsA("BasePart") and zone:IsDescendantOf(workspace) and Zones.PartContains(zone, position) then
			return zone
		end
	end
	return nil
end

return Zones
