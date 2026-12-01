--!strict
--[[
	Maid
	====
	A tiny cleanup helper (often called a Janitor). Add every connection,
	instance, tween and thread you create to a Maid; calling :clean() removes
	them all. This is what keeps the combat system leak-free across respawns.

		local Maid = require(ReplicatedStorage.Shared.Maid)
		local maid = Maid.new()

		maid:add(part, someConnection, someThread)
		maid:clean()

	Supported values:
		RBXScriptConnection -> :Disconnect()
		Instance            -> :Destroy()
		thread              -> task.cancel()
		function            -> called
		Maid                -> :clean()

	Rojo: ReplicatedStorage/Shared/Maid.lua -> ModuleScript "Maid"
]]

local Maid = {}
Maid.__index = Maid

export type Maid = typeof(setmetatable(
	{} :: { _items: { any }, _cleaned: boolean },
	Maid
))

--[[
	Creates an empty Maid.
]]
function Maid.new(): Maid
	return setmetatable({
		_items = {},
		_cleaned = false,
	}, Maid)
end

--[[
	Registers one or more items for cleanup. Returns the Maid so calls chain.
]]
function Maid:add(...: any): Maid
	if self._cleaned then
		-- Adding to a cleaned maid would leak silently, so destroy immediately.
		for _, item in ipairs({ ... }) do
			self:_destroyItem(item)
		end
		return self
	end

	for _, item in ipairs({ ... }) do
		table.insert(self._items, item)
	end

	return self
end

--[[
	Removes and cleans a single item early.
]]
function Maid:remove(item: any): Maid
	for index, candidate in ipairs(self._items) do
		if candidate == item then
			table.remove(self._items, index)
			self:_destroyItem(item)
			break
		end
	end
	return self
end

function Maid:_destroyItem(item: any)
	local kind = typeof(item)

	-- RBXScriptConnection
	if kind == "RBXScriptConnection" then
		item:Disconnect()
		return
	end

	-- Instance
	if kind == "Instance" then
		item:Destroy()
		return
	end

	-- thread
	if kind == "thread" then
		task.cancel(item)
		return
	end

	-- Any object with a :destroy() method (our own controllers / maids).
	if type(item) == "table" then
		local destroy = (item :: any).destroy
		if type(destroy) == "function" then
			destroy(item)
			return
		end

		local clean = (item :: any).clean
		if type(clean) == "function" then
			clean(item)
			return
		end

		-- Signal.Connection exposes :Disconnect() (and :disconnect()).
		local disconnect = (item :: any).Disconnect or (item :: any).disconnect
		if type(disconnect) == "function" then
			disconnect(item)
			return
		end
	end

	if type(item) == "function" then
		item()
	end
end

--[[
	Cleans everything and marks the Maid as finished.
]]
function Maid:clean()
	if self._cleaned then
		return
	end
	self._cleaned = true

	-- Clean in reverse creation order so dependants go before their parents.
	for index = #self._items, 1, -1 do
		self:_destroyItem(self._items[index])
	end

	table.clear(self._items)
end

-- Alias so the Maid works with either :clean() or :destroy().
Maid.destroy = Maid.clean

return Maid
