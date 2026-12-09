--[[
	DataController: a read-only copy of your saved data on the client, for
	UI. The server sends a full snapshot once your data loads and then each
	change (DataChanged). The client never writes saved data; changes only
	happen on the server.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DataTemplate = require(Shared.Data.DataTemplate)
local DataUtil = require(Shared.Data.DataUtil)
local Remotes = require(Shared.Net.Remotes)
local Signal = require(Shared.Util.Signal)

local DataController = {}

-- (path: {string}, value)
DataController.Changed = Signal.new()
-- (data)
DataController.Loaded = Signal.new()

local data = DataUtil.DeepCopy(DataTemplate)
local loaded = false
local queued: { any } = {}

local function apply(batch: { any })
	for _, change in batch do
		local path, value = change[1], change[2]
		if type(path) == "table" and #path > 0 then
			DataUtil.SetPath(data, path, value)
			DataController.Changed:Fire(path, value)
		end
	end
end

function DataController:Get(path: { string }): any
	return DataUtil.GetPath(data, path)
end

function DataController:IsLoaded(): boolean
	return loaded
end

function DataController:Start()
	Remotes.Get("DataChanged").OnClientEvent:Connect(function(batch)
		if loaded then
			apply(batch)
		else
			table.insert(queued, batch)
		end
	end)

	task.spawn(function()
		local snapshot = Remotes.Get("GetDataSnapshot"):InvokeServer()
		if type(snapshot) ~= "table" then
			warn("[DataController] No data snapshot received")
			return
		end
		data = DataUtil.Reconcile(snapshot, DataTemplate)
		loaded = true
		DataController.Loaded:Fire(data)
		for _, batch in queued do
			apply(batch)
		end
		table.clear(queued)
	end)
end

return DataController
