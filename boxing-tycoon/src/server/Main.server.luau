--[[
	Server entry point. The only Script on the server; everything else is a
	ModuleScript service it loads.

	Startup order:
	  1. Validate every Config module. A bad value stops here with a clear
	     message instead of misbehaving mid-fight.
	  2. Create all remotes.
	  3. Require services in the order below, call Init() on each (wiring
	     only, no yielding), then Start() on each in its own thread (work
	     that may yield, like DataStore requests).

	Services talk to each other by requiring each other directly and
	listening to each other's Signals. No framework: fewer moving parts and
	nothing to learn beyond plain modules.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
require(Shared.ConfigValidator).AssertValid(Shared)
require(Shared.Net.Remotes).CreateAll()

local SERVICE_ORDER = {
	"DataService",
	"WorldService",
	"CharacterService",
	"MovementService",
	"CombatService",
	"StatsService",
	"TrainingDummyService",
}

local servicesFolder = script.Parent:WaitForChild("Services")
local services = {}
for _, name in SERVICE_ORDER do
	services[name] = require(servicesFolder:WaitForChild(name))
end

for _, name in SERVICE_ORDER do
	local service = services[name]
	if type(service.Init) == "function" then
		service:Init()
	end
end

for _, name in SERVICE_ORDER do
	local service = services[name]
	if type(service.Start) == "function" then
		task.spawn(function()
			service:Start()
		end)
	end
end

print("[BoxingTycoon] Server started")
