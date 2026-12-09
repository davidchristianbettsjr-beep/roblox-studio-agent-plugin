--[[
	Every RemoteEvent and RemoteFunction the game uses, in one place.

	The server creates them under ReplicatedStorage.Remotes at startup
	(Remotes.CreateAll); clients wait for them (Remotes.Get). Keeping the
	list here means a typo in a remote name fails immediately instead of
	silently never firing.

	Direction and payloads:
	  Action           client -> server  { t = "Punch"|"Block"|"Slip"|"Mash", ... }
	                                     validated by server/Net/ActionValidator
	  ActionResult     server -> client  { s = seq, r = reason } for rejected actions
	  CombatFx         server -> clients cosmetic combat events (unreliable)
	  DataChanged      server -> client  { {path, value}, ... } changes to your saved data
	  GetDataSnapshot  client -> server  returns your saved data once it has loaded
	  Notify           server -> client  { Text, Kind } short on-screen messages
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FOLDER_NAME = "Remotes"

local Remotes = {}

Remotes.Definitions = {
	Action = "RemoteEvent",
	ActionResult = "RemoteEvent",
	CombatFx = "UnreliableRemoteEvent",
	DataChanged = "RemoteEvent",
	GetDataSnapshot = "RemoteFunction",
	Notify = "RemoteEvent",
}

-- Server only: create the folder and all remotes. Safe to call twice.
function Remotes.CreateAll()
	assert(RunService:IsServer(), "Remotes.CreateAll is server-only")
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	for name, className in Remotes.Definitions do
		if folder:FindFirstChild(name) == nil then
			local remote = Instance.new(className)
			remote.Name = name
			remote.Parent = folder
		end
	end
end

-- Returns the remote called `name`, waiting for it on the client.
function Remotes.Get(name: string): any
	assert(Remotes.Definitions[name] ~= nil, `Unknown remote "{name}"`)
	if RunService:IsServer() then
		local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		assert(folder, "Remotes.CreateAll must run before Remotes.Get on the server")
		return folder:FindFirstChild(name)
	end
	local folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
	return folder:WaitForChild(name)
end

return Remotes
