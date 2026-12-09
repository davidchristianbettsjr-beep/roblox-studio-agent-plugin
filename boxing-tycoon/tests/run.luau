--[[
	Test runner. From the boxing-tycoon folder:

	    lune run tests/run

	1. Compiles every .luau file in src/ and tests/ (catches syntax errors
	   in code the tests don't reach, including client code).
	2. Runs every tests/specs/*.spec.luau file. Each spec gets describe, it,
	   expect, a fresh `Harness.new()` world as `world`, and Roblox
	   datatypes, and registers tests with them.

	Exits with code 1 if anything fails, so it can gate CI.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local task = require("@lune/task")

local Harness = require("./harness/Harness")
local TestKit = require("./harness/TestKit")

local totalFailures = {}

-- 1. Compile everything.
local files = Harness.ListFiles("src")
Harness.ListFiles("tests", files)
local compileErrors = 0
for _, path in files do
	local ok, err = pcall(luau.compile, fs.readFile(path))
	if not ok then
		compileErrors += 1
		table.insert(totalFailures, `compile {path}\n      {tostring(err)}`)
	end
end
print(`Compiled {#files} files, {compileErrors} with errors`)

-- 2. Run specs.
local specs = {}
for _, entry in fs.readDir("tests/specs") do
	if entry:match("%.spec%.luau$") then
		table.insert(specs, entry)
	end
end
table.sort(specs)

local passedTotal, failedTotal = 0, 0
for _, specName in specs do
	local path = "tests/specs/" .. specName
	local environment = {
		describe = TestKit.describe,
		it = TestKit.it,
		expect = TestKit.expect,
		world = Harness.new(),
		task = task,
		Vector3 = roblox.Vector3,
		CFrame = roblox.CFrame,
		Color3 = roblox.Color3,
		Enum = roblox.Enum,
	}
	local ok, err = pcall(function()
		luau.load(fs.readFile(path), { debugName = path, environment = environment })()
	end)
	if not ok then
		failedTotal += 1
		table.insert(totalFailures, `{specName} failed to load\n      {tostring(err)}`)
	else
		local passed, failed, failures = TestKit.run()
		passedTotal += passed
		failedTotal += failed
		print(string.format("  %-32s %3d passed, %d failed", specName, passed, failed))
		for _, failure in failures do
			table.insert(totalFailures, `{specName}: {failure}`)
		end
	end
end

print(`\n{passedTotal} tests passed, {failedTotal} failed`)
if #totalFailures > 0 then
	print("\nFailures:")
	for _, failure in totalFailures do
		print("  - " .. failure)
	end
	process.exit(1)
end
