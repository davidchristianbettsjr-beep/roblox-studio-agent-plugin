--[[
	Table helpers for saved data. Pure Luau (no Roblox services), so they're
	unit-tested in tests/specs/DataUtil.spec.luau.
]]

local DataUtil = {}

function DataUtil.DeepCopy<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, child in value :: any do
		copy[DataUtil.DeepCopy(key)] = DataUtil.DeepCopy(child)
	end
	return copy :: any
end

--[[
	Fills in every key that's in `template` but missing from `data`, deeply.
	Existing values are kept, even when their type differs from the template:
	changing a type is a migration's job, not this function's.
	Returns `data` (changed in place).
]]
function DataUtil.Reconcile(data: { [any]: any }, template: { [any]: any }): { [any]: any }
	for key, templateValue in template do
		local current = data[key]
		if current == nil then
			data[key] = DataUtil.DeepCopy(templateValue)
		elseif type(current) == "table" and type(templateValue) == "table" then
			DataUtil.Reconcile(current, templateValue)
		end
	end
	return data
end

-- Reads a value at a path like {"Stats", "PunchesLanded"}.
function DataUtil.GetPath(data: { [any]: any }, path: { string }): any
	local node: any = data
	for _, key in path do
		if type(node) ~= "table" then
			return nil
		end
		node = node[key]
	end
	return node
end

-- Writes a value at a path, creating tables along the way.
function DataUtil.SetPath(data: { [any]: any }, path: { string }, value: any)
	assert(#path > 0, "path must not be empty")
	local node: any = data
	for index = 1, #path - 1 do
		local key = path[index]
		if type(node[key]) ~= "table" then
			node[key] = {}
		end
		node = node[key]
	end
	node[path[#path]] = value
end

local function isArray(value: { [any]: any }): boolean
	local count = 0
	for _ in value do
		count += 1
	end
	for index = 1, count do
		if value[index] == nil then
			return false
		end
	end
	return true
end

--[[
	Checks that a value can be saved to a DataStore without losing anything:
	only strings, finite numbers, booleans and tables; tables are either
	arrays (1..n) or have only string keys; no cycles.
	Returns true, or false plus the path to the first problem.
]]
function DataUtil.ValidateSerializable(value: any, path: string?, seen: { [any]: boolean }?): (boolean, string?)
	local here = path or "data"
	local kind = type(value)

	if kind == "string" or kind == "boolean" then
		return true
	elseif kind == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return false, `{here} is not a finite number`
		end
		return true
	elseif kind ~= "table" then
		return false, `{here} has unsupported type {typeof(value)}`
	end

	local visited = seen or {}
	if visited[value] then
		return false, `{here} contains a cycle`
	end
	visited[value] = true

	local array = isArray(value)
	for key, child in value do
		if not array and type(key) ~= "string" then
			return false, `{here} mixes non-string keys into a dictionary (key {tostring(key)})`
		end
		local ok, err = DataUtil.ValidateSerializable(child, `{here}.{tostring(key)}`, visited)
		if not ok then
			return false, err
		end
	end

	visited[value] = nil
	return true
end

return DataUtil
