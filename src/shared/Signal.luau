--!strict
--[[
	Signal
	======
	A small, dependency-free signal implementation. Used where I need custom
	events that are not RemoteEvents (e.g. GUI refreshes, state changes).

		local Signal = require(ReplicatedStorage.Shared.Signal)
		local changed = Signal.new()
		local conn = changed:connect(function(value) print(value) end)
		changed:fire(42)
		conn:disconnect()

	Rojo: ReplicatedStorage/Shared/Signal.lua -> ModuleScript "Signal"
]]

local Signal = {}
Signal.__index = Signal

local Connection = {}
Connection.__index = Connection

export type Connection = {
	disconnect: (self: Connection) -> (),
	isConnected: (self: Connection) -> boolean,
}

export type Signal = {
	connect: (self: Signal, callback: (...any) -> ()) -> Connection,
	once: (self: Signal, callback: (...any) -> ()) -> Connection,
	fire: (self: Signal, ...any) -> (),
	disconnectAll: (self: Signal) -> (),
	destroy: (self: Signal) -> (),
}

function Signal.new(): Signal
	return setmetatable({
		_handlers = {},
	}, Signal) :: any
end

function Signal:connect(callback: (...any) -> ()): Connection
	local connection = setmetatable({
		_callback = callback,
		_signal = self,
		_disconnected = false,
	}, Connection)

	table.insert(self._handlers, connection)
	return connection :: any
end

function Signal:once(callback: (...any) -> ()): Connection
	local connection

	-- The wrapper must itself be vararg to forward the fire arguments.
	local wrapper = function(...: any)
		if connection then
			connection:disconnect()
		end
		callback(...)
	end

	connection = self:connect(wrapper)
	return connection
end

function Signal:fire(...: any)
	-- Synchronous so ordering is predictable and errors surface at the call
	-- site. Handlers that need to yield should spawn their own thread.
	self:fireSync(...)
end

--[[
	Fires synchronously. Useful when ordering matters.
]]
function Signal:fireSync(...: any)
	local snapshot = table.clone(self._handlers)

	for _, connection in ipairs(snapshot) do
		if not connection._disconnected then
			connection._callback(...)
		end
	end
end

function Signal:disconnectAll()
	for _, connection in ipairs(table.clone(self._handlers)) do
		connection:disconnect()
	end
	table.clear(self._handlers)
end

function Signal:destroy()
	self:disconnectAll()
end

function Connection:disconnect()
	if self._disconnected then
		return
	end
	self._disconnected = true

	local signal = self._signal
	if signal then
		for index, candidate in ipairs(signal._handlers) do
			if candidate == self then
				table.remove(signal._handlers, index)
				break
			end
		end
	end
end

function Connection:isConnected(): boolean
	return not self._disconnected
end

-- Roblox-style alias so a Signal connection can be added to a Maid, which
-- looks for :Disconnect() on anything that is not an Instance.
Connection.Disconnect = Connection.disconnect

return Signal
