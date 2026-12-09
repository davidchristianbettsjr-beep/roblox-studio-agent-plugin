--[[
	Runs the game's ModuleScripts outside Roblox, in Lune.

	It mirrors default.project.json with a fake instance tree:
	  ReplicatedStorage.Shared                  <- src/shared
	  ServerScriptService.Server                <- src/server
	  StarterPlayer.StarterPlayerScripts.Client <- src/client
	and gives each module the globals it expects: `script` (its node in that
	tree), `require` (accepting tree nodes), `game:GetService`, `task`, and
	Roblox datatypes (Vector3, CFrame, Color3, Enum, ...) from @lune/roblox.

	Services the tested modules touch at load time (Players, RunService)
	are small stubs. Anything else a module asks for errors loudly, so a
	test never silently depends on a missing piece of Roblox.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local Harness = {}

---------------------------------------------------------------------------
-- Fake instance tree
---------------------------------------------------------------------------

local Node = {}
local methods = {}

function methods.FindFirstChild(self, name: string)
	return rawget(self, "__children")[name]
end

function methods.WaitForChild(self, name: string)
	local child = rawget(self, "__children")[name]
	if child == nil then
		error(`WaitForChild would wait forever: no "{name}" in {self:GetFullName()}`, 2)
	end
	return child
end

function methods.GetChildren(self)
	local list = {}
	for _, child in rawget(self, "__children") do
		table.insert(list, child)
	end
	return list
end

function methods.IsA(self, className: string)
	local own = rawget(self, "ClassName")
	if own == className or className == "Instance" then
		return true
	end
	return className == "LuaSourceContainer" and (own == "ModuleScript" or own == "Script" or own == "LocalScript")
end

function methods.GetFullName(self)
	local parts = {}
	local node = self
	while node do
		table.insert(parts, 1, rawget(node, "Name"))
		node = rawget(node, "Parent")
	end
	return table.concat(parts, ".")
end

Node.__index = function(self, key)
	local method = methods[key]
	if method then
		return method
	end
	local child = rawget(self, "__children")[key]
	if child ~= nil then
		return child
	end
	error(`{tostring(key)} is not a valid member of {self:GetFullName()}`, 2)
end

Node.__tostring = function(self)
	return rawget(self, "Name")
end

local function newNode(name: string, className: string, parent: any?, path: string?)
	local node = setmetatable({
		Name = name,
		ClassName = className,
		Parent = parent,
		__children = {},
		__path = path,
	}, Node)
	if parent then
		rawget(parent, "__children")[name] = node
	end
	return node
end

local function classify(fileName: string): (string?, string?)
	if fileName:match("%.server%.luau$") then
		return (fileName:gsub("%.server%.luau$", "")), "Script"
	elseif fileName:match("%.client%.luau$") then
		return (fileName:gsub("%.client%.luau$", "")), "LocalScript"
	elseif fileName:match("%.luau$") then
		return (fileName:gsub("%.luau$", "")), "ModuleScript"
	end
	return nil, nil
end

local function mountDirectory(parent: any, name: string, directory: string)
	local initPath = directory .. "/init.luau"
	local hasInit = fs.isFile(initPath)
	local node = newNode(name, if hasInit then "ModuleScript" else "Folder", parent, if hasInit then initPath else nil)
	local entries = fs.readDir(directory)
	table.sort(entries)
	for _, entry in entries do
		local full = directory .. "/" .. entry
		if fs.isDir(full) then
			mountDirectory(node, entry, full)
		elseif entry ~= "init.luau" then
			local childName, className = classify(entry)
			if childName and className then
				newNode(childName, className, node, full)
			end
		end
	end
	return node
end

---------------------------------------------------------------------------
-- Stub services
---------------------------------------------------------------------------

local function stubSignal()
	return {
		Connect = function()
			return { Disconnect = function() end, Connected = true }
		end,
	}
end

local function stubService(name: string, members: { [string]: any })
	return setmetatable(members, {
		__index = function(_, key)
			error(`The test harness has no stub for {name}.{tostring(key)}`, 2)
		end,
	})
end

---------------------------------------------------------------------------
-- Loader
---------------------------------------------------------------------------

-- Creates a fresh world: new tree, empty module cache.
function Harness.new()
	local root = newNode("game", "DataModel", nil, nil)
	local replicatedStorage = newNode("ReplicatedStorage", "ReplicatedStorage", root, nil)
	local serverScriptService = newNode("ServerScriptService", "ServerScriptService", root, nil)
	local starterPlayer = newNode("StarterPlayer", "StarterPlayer", root, nil)
	local starterPlayerScripts = newNode("StarterPlayerScripts", "StarterPlayerScripts", starterPlayer, nil)
	mountDirectory(replicatedStorage, "Shared", "src/shared")
	mountDirectory(serverScriptService, "Server", "src/server")
	mountDirectory(starterPlayerScripts, "Client", "src/client")

	local services = {
		ReplicatedStorage = replicatedStorage,
		ServerScriptService = serverScriptService,
		StarterPlayer = starterPlayer,
		RunService = stubService("RunService", {
			IsServer = function()
				return true
			end,
			IsClient = function()
				return false
			end,
			IsStudio = function()
				return true
			end,
			Heartbeat = stubSignal(),
		}),
		Players = stubService("Players", {
			PlayerAdded = stubSignal(),
			PlayerRemoving = stubSignal(),
			GetPlayers = function()
				return {}
			end,
		}),
	}

	local game = setmetatable({}, {
		__index = function(_, key)
			if key == "GetService" then
				return function(_, serviceName)
					local service = services[serviceName]
					if service == nil then
						error(`The test harness has no stub for service {serviceName}`, 2)
					end
					return service
				end
			end
			error(`The test harness has no stub for game.{tostring(key)}`, 2)
		end,
	})

	local cache = {}
	local loading = {}
	local requireNode

	local function makeEnvironment(node)
		return {
			script = node,
			require = requireNode,
			game = game,
			task = task,
			Vector3 = roblox.Vector3,
			Vector2 = roblox.Vector2,
			CFrame = roblox.CFrame,
			Color3 = roblox.Color3,
			UDim = roblox.UDim,
			UDim2 = roblox.UDim2,
			Enum = roblox.Enum,
		}
	end

	function requireNode(node)
		if getmetatable(node) ~= Node then
			error("require() was given something that isn't a ModuleScript node", 2)
		end
		local cached = cache[node]
		if cached ~= nil then
			return cached
		end
		if rawget(node, "ClassName") ~= "ModuleScript" then
			error(`{node:GetFullName()} is not a ModuleScript`, 2)
		end
		if loading[node] then
			error(`Circular require of {node:GetFullName()}`, 2)
		end
		loading[node] = true
		local path = rawget(node, "__path")
		local chunk = luau.load(fs.readFile(path), { debugName = path, environment = makeEnvironment(node) })
		local result = chunk()
		loading[node] = nil
		cache[node] = result
		return result
	end

	local world = {
		Root = root,
		Services = services,
	}

	-- Require by dotted path, e.g. "ServerScriptService.Server.Combat.CombatCore".
	function world.Require(dottedPath: string)
		local node = root
		for part in dottedPath:gmatch("[^%.]+") do
			node = node[part]
		end
		return requireNode(node)
	end

	return world
end

-- Every .luau file under `directory`, recursively.
function Harness.ListFiles(directory: string, into: { string }?): { string }
	local files = into or {}
	local entries = fs.readDir(directory)
	table.sort(entries)
	for _, entry in entries do
		local full = directory .. "/" .. entry
		if fs.isDir(full) then
			Harness.ListFiles(full, files)
		elseif entry:match("%.luau$") then
			table.insert(files, full)
		end
	end
	return files
end

return Harness
