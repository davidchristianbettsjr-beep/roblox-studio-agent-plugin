--[[
	A tiny test framework: describe / it / expect.

	    describe("Jab", function()
	        it("costs stamina", function()
	            expect(fighter.Stamina).toBe(97)
	        end)
	    end)
]]

local TestKit = {}

type Test = { Name: string, Fn: () -> () }

local tests: { Test } = {}
local prefix: { string } = {}

function TestKit.describe(name: string, fn: () -> ())
	table.insert(prefix, name)
	fn()
	table.remove(prefix)
end

function TestKit.it(name: string, fn: () -> ())
	local fullName = table.concat(prefix, " > ") .. " > " .. name
	table.insert(tests, { Name = fullName, Fn = fn })
end

local function show(value: any): string
	if type(value) == "string" then
		return string.format("%q", value)
	end
	return tostring(value)
end

local function deepEqual(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for key, value in a do
		if not deepEqual(value, b[key]) then
			return false
		end
	end
	for key in b do
		if a[key] == nil then
			return false
		end
	end
	return true
end

function TestKit.expect(actual: any)
	local matchers = {}

	function matchers.toBe(expected: any)
		if actual ~= expected then
			error(`expected {show(expected)}, got {show(actual)}`, 2)
		end
	end

	function matchers.never(expected: any)
		if actual == expected then
			error(`expected anything but {show(expected)}`, 2)
		end
	end

	function matchers.toEqual(expected: any)
		if not deepEqual(actual, expected) then
			error("tables differ", 2)
		end
	end

	function matchers.toBeNear(expected: number, epsilon: number?)
		local tolerance = epsilon or 1e-6
		if type(actual) ~= "number" or math.abs(actual - expected) > tolerance then
			error(`expected {expected} (±{tolerance}), got {show(actual)}`, 2)
		end
	end

	function matchers.toBeTruthy()
		if not actual then
			error(`expected a truthy value, got {show(actual)}`, 2)
		end
	end

	function matchers.toBeFalsy()
		if actual then
			error(`expected a falsy value, got {show(actual)}`, 2)
		end
	end

	function matchers.toBeGreaterThan(expected: number)
		if not (actual > expected) then
			error(`expected more than {expected}, got {show(actual)}`, 2)
		end
	end

	function matchers.toBeLessThan(expected: number)
		if not (actual < expected) then
			error(`expected less than {expected}, got {show(actual)}`, 2)
		end
	end

	function matchers.toThrow(pattern: string?)
		local ok, err = pcall(actual)
		if ok then
			error("expected an error, but none was thrown", 2)
		end
		if pattern and not tostring(err):find(pattern, 1, true) then
			error(`expected error containing {show(pattern)}, got {show(tostring(err))}`, 2)
		end
	end

	return matchers
end

-- Runs every registered test; returns passed, failed, failure messages.
function TestKit.run(): (number, number, { string })
	local passed, failed = 0, 0
	local failures = {}
	for _, test in tests do
		local ok, err = pcall(test.Fn)
		if ok then
			passed += 1
		else
			failed += 1
			table.insert(failures, `{test.Name}\n      {tostring(err)}`)
		end
	end
	table.clear(tests)
	return passed, failed, failures
end

return TestKit
