--[[
	Placeholder world for Milestone 1. When the place doesn't already have a
	model named TrainingArea in Workspace, the server builds a simple practice
	ring from these numbers. Once you build a real ring in Studio, name it
	TrainingArea and tag its parts as described in docs/ARCHITECTURE.md
	("Level design hooks"); the placeholder then stays out of the way.
]]

local World = {}

World.TrainingArea = {
	ModelName = "TrainingArea",
	Center = Vector3.new(0, 0, -36), -- x and z; y is found by raycasting down to the ground
	RingSize = 34, -- studs, square
	CanvasThickness = 0.4,
	PostHeight = 5,
	RopeHeights = { 1.6, 2.8, 4 },
	ZoneHeight = 14, -- combat zone height above the canvas
	ZoneMargin = 2, -- the combat zone extends this far past the ropes
	DummyOffset = Vector3.new(0, 0, -6), -- from the ring center
	PanelOffset = Vector3.new(8, 0, -6),
	CanvasColor = Color3.fromRGB(225, 225, 215),
	PostColor = Color3.fromRGB(40, 40, 45),
	RopeColor = Color3.fromRGB(200, 40, 40),
}

-- Ground created only if nothing is under the training area.
World.FallbackGround = {
	Size = Vector3.new(512, 4, 512),
	Color = Color3.fromRGB(90, 110, 90),
}

return World
