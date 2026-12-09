--[[
	An in-memory stand-in for a DataStore, with the one method SessionStore
	uses (UpdateAsync). Used in Studio when the place has no API access, and
	by the tests, which also use FailNext to simulate outages.

	Values are deep-copied in and out, like a real DataStore serializes them,
	so code can't accidentally keep a live reference to stored data.
	Data in a mock store disappears when the server stops.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DataUtil = require(ReplicatedStorage:WaitForChild("Shared").Data.DataUtil)

local MockDataStore = {}
MockDataStore.__index = MockDataStore

export type MockDataStore = typeof(setmetatable(
	{} :: { _values: { [string]: any }, _failures: { string }, UpdateCount: number },
	MockDataStore
))

function MockDataStore.new(): MockDataStore
	return setmetatable({ _values = {}, _failures = {}, UpdateCount = 0 }, MockDataStore)
end

-- The next `count` requests error with `message`.
function MockDataStore.FailNext(self: MockDataStore, count: number, message: string?)
	for _ = 1, count do
		table.insert(self._failures, message or "Mock DataStore failure")
	end
end

function MockDataStore.UpdateAsync(self: MockDataStore, key: string, transform: (any, any) -> ...any): any
	if #self._failures > 0 then
		error(table.remove(self._failures, 1), 0)
	end
	self.UpdateCount += 1
	local current = DataUtil.DeepCopy(self._values[key])
	local newValue = transform(current, nil)
	if newValue == nil then
		return DataUtil.DeepCopy(self._values[key])
	end
	self._values[key] = DataUtil.DeepCopy(newValue)
	return DataUtil.DeepCopy(newValue)
end

function MockDataStore.GetAsync(self: MockDataStore, key: string): any
	if #self._failures > 0 then
		error(table.remove(self._failures, 1), 0)
	end
	return DataUtil.DeepCopy(self._values[key])
end

-- Test helpers: read or write the raw stored record.
function MockDataStore.Peek(self: MockDataStore, key: string): any
	return DataUtil.DeepCopy(self._values[key])
end

function MockDataStore.Poke(self: MockDataStore, key: string, value: any)
	self._values[key] = DataUtil.DeepCopy(value)
end

return MockDataStore
