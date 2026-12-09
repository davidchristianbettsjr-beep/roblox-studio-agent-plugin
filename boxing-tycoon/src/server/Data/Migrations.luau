--[[
	Saved-data schema versions.

	Every saved record carries the schema version it was written with. When
	data loads, each migration step between that version and CurrentVersion
	runs in order, inside the same UpdateAsync that takes the session lock,
	so a record is never half-migrated.

	To change the shape of saved data:
	  1. Bump CurrentVersion.
	  2. Add Steps[oldVersion], a function that takes data at oldVersion and
	     returns it at oldVersion + 1. Don't edit old steps once shipped.
	  3. Update shared/Data/DataTemplate for new players.
	  4. Add a test in tests/specs/Migrations.spec.luau.

	Example, for a future version 2 that renames Stats.KnockdownsScored:

	    Migrations.Steps[1] = function(data)
	        data.Stats.Knockdowns = data.Stats.KnockdownsScored
	        data.Stats.KnockdownsScored = nil
	        return data
	    end

	A server running older code than the record (during a rolling update)
	refuses to load it rather than overwrite newer data; see SessionStore.
]]

local Migrations = {}

Migrations.CurrentVersion = 1

Migrations.Steps = {} :: { [number]: (data: { [string]: any }) -> { [string]: any } }

--[[
	Upgrades `data` from `fromVersion` to `toVersion` (default CurrentVersion)
	using `steps` (default Migrations.Steps).
	Returns true and the upgraded data, or false and an error message.
]]
function Migrations.Run(
	data: { [string]: any },
	fromVersion: number,
	steps: { [number]: (data: { [string]: any }) -> { [string]: any } }?,
	toVersion: number?
): (boolean, any)
	local useSteps = steps or Migrations.Steps
	local target = toVersion or Migrations.CurrentVersion

	if fromVersion > target then
		return false, `data is version {fromVersion}, newer than this server's version {target}`
	end

	local current = data
	for version = fromVersion, target - 1 do
		local step = useSteps[version]
		if step == nil then
			return false, `no migration from version {version} to {version + 1}`
		end
		local ok, result = pcall(step, current)
		if not ok then
			return false, `migration {version} -> {version + 1} failed: {tostring(result)}`
		end
		if type(result) ~= "table" then
			return false, `migration {version} -> {version + 1} didn't return a table`
		end
		current = result
	end
	return true, current
end

return Migrations
