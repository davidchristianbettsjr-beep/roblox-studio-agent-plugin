--[[
	Client entry point: loads the controllers in order, calls Init() on
	each (if it has one), then Start(). Same pattern as the server's
	services. Controllers only present and predict; the server decides.
]]

local CONTROLLER_ORDER = {
	"DataController",
	"InputController",
	"MovementController",
	"LockOnController",
	"AnimationController",
	"HudController",
	"CombatController",
	"FeedbackController",
	"NameplateController",
	"TouchControlsController",
}

local controllersFolder = script.Parent:WaitForChild("Controllers")
local controllers = {}
for _, name in CONTROLLER_ORDER do
	controllers[name] = require(controllersFolder:WaitForChild(name))
end

for _, name in CONTROLLER_ORDER do
	local controller = controllers[name]
	if type(controller.Init) == "function" then
		controller:Init()
	end
end

for _, name in CONTROLLER_ORDER do
	local controller = controllers[name]
	if type(controller.Start) == "function" then
		task.spawn(function()
			controller:Start()
		end)
	end
end
