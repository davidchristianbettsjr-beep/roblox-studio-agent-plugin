--[[
	Parses the payload of the Action remote. Anything that isn't exactly one
	of these shapes is rejected:

	  { t = "Punch", m = <move name>, b = <boolean body shot>?, s = <seq> }
	  { t = "Block", h = <boolean held> }
	  { t = "Slip",  d = <direction>, s = <seq> }
	  { t = "Mash" }

	`seq` is a small integer the client uses to match rejections to the
	action it predicted. Unknown keys are ignored. Pure function, unit-tested
	in tests/specs/ActionValidator.spec.luau.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.Config.Combat)

local ActionValidator = {}

local MAX_SEQ = 2 ^ 30

local slipDirections = {}
for _, direction in CombatConfig.Slip.Directions do
	slipDirections[direction] = true
end

local function parseSeq(value: any): number?
	if type(value) ~= "number" or value ~= value then
		return nil
	end
	if value < 0 or value > MAX_SEQ or value % 1 ~= 0 then
		return nil
	end
	return value
end

export type Action =
	{ Type: "Punch", Move: string, Body: boolean, Seq: number }
	| { Type: "Block", Held: boolean }
	| { Type: "Slip", Direction: string, Seq: number }
	| { Type: "Mash" }

function ActionValidator.Parse(raw: any): Action?
	if type(raw) ~= "table" then
		return nil
	end
	local kind = raw.t
	if kind == "Punch" then
		local move = raw.m
		if type(move) ~= "string" or CombatConfig.Moves[move] == nil then
			return nil
		end
		local body = raw.b
		if body ~= nil and type(body) ~= "boolean" then
			return nil
		end
		local seq = parseSeq(raw.s)
		if seq == nil then
			return nil
		end
		return { Type = "Punch", Move = move, Body = body == true, Seq = seq }
	elseif kind == "Block" then
		if type(raw.h) ~= "boolean" then
			return nil
		end
		return { Type = "Block", Held = raw.h }
	elseif kind == "Slip" then
		local direction = raw.d
		if type(direction) ~= "string" or not slipDirections[direction] then
			return nil
		end
		local seq = parseSeq(raw.s)
		if seq == nil then
			return nil
		end
		return { Type = "Slip", Direction = direction, Seq = seq }
	elseif kind == "Mash" then
		return { Type = "Mash" }
	end
	return nil
end

return ActionValidator
