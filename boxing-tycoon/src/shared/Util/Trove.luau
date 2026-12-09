--[[
	Collects things that need cleaning up (connections, instances, callbacks)
	and cleans them all at once, e.g. when a character despawns:

	    local trove = Trove.new()
	    trove:Add(humanoid.Died:Connect(onDied))
	    trove:Add(glovePart)
	    trove:Add(function() print("cleaned") end)
	    trove:Clean()
]]

local Trove = {}
Trove.__index = Trove

export type Trove = typeof(setmetatable({} :: { _items: { any } }, Trove))

function Trove.new(): Trove
	return setmetatable({ _items = {} }, Trove)
end

function Trove.Add<T>(self: Trove, item: T): T
	table.insert(self._items, item)
	return item
end

local function cleanItem(item: any)
	local kind = typeof(item)
	if kind == "function" then
		item()
	elseif kind == "RBXScriptConnection" then
		item:Disconnect()
	elseif kind == "Instance" then
		item:Destroy()
	elseif kind == "thread" then
		pcall(task.cancel, item)
	elseif kind == "table" then
		if type(item.Destroy) == "function" then
			item:Destroy()
		elseif type(item.Disconnect) == "function" then
			item:Disconnect()
		elseif type(item.Clean) == "function" then
			item:Clean()
		end
	end
end

function Trove.Clean(self: Trove)
	local items = self._items
	self._items = {}
	-- Clean in reverse order, like a stack: things added later may depend
	-- on things added earlier.
	for index = #items, 1, -1 do
		local ok, err = pcall(cleanItem, items[index])
		if not ok then
			warn("[Trove] cleanup failed:", err)
		end
	end
end

Trove.Destroy = Trove.Clean

return Trove
