--[[
	A small event object for module-to-module events, so services and
	controllers don't need BindableEvents (which copy their arguments).

	    local changed = Signal.new()
	    local connection = changed:Connect(function(value) print(value) end)
	    changed:Fire(42)
	    connection:Disconnect()

	Each handler runs in its own thread, so one handler erroring or yielding
	doesn't stop the others.
]]

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

local Signal = {}
Signal.__index = Signal

export type Signal = typeof(setmetatable({} :: { _connections: { any } }, Signal))

function Signal.new(): Signal
	return setmetatable({ _connections = {} }, Signal)
end

function Signal.Connect(self: Signal, handler: (...any) -> ()): Connection
	local connections = self._connections
	local connection = { Connected = true, _handler = handler }

	function connection.Disconnect(conn)
		if not conn.Connected then
			return
		end
		conn.Connected = false
		local index = table.find(connections, conn)
		if index then
			table.remove(connections, index)
		end
	end

	table.insert(connections, connection)
	return connection :: any
end

function Signal.Once(self: Signal, handler: (...any) -> ()): Connection
	local connection
	connection = self:Connect(function(...)
		connection:Disconnect()
		handler(...)
	end)
	return connection
end

function Signal.Fire(self: Signal, ...: any)
	-- Iterate over a copy so handlers can connect or disconnect safely.
	for _, connection in table.clone(self._connections) do
		if connection.Connected then
			task.spawn(connection._handler, ...)
		end
	end
end

function Signal.Wait(self: Signal): ...any
	local thread = coroutine.running()
	self:Once(function(...)
		task.spawn(thread, ...)
	end)
	return coroutine.yield()
end

function Signal.DisconnectAll(self: Signal)
	for _, connection in table.clone(self._connections) do
		connection:Disconnect()
	end
end

return Signal
