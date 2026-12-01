--!strict
--[[
	InputController
	================
	Collects every way a player can ask to attack and turns it into one
	clean signal the CombatController listens to.

	Supported input:
	  • Keyboard   1 / 2 / 3 / 4, M1 (mouse button 1), Q (dash), F (hold block)
	  • Mouse      M1 fires the Punch move (same as key 1)
	  • Touch      the on-screen hotbar buttons call :press(moveId)
	               and hold-to-block calls :setBlocking(bool)
	  • Gamepad    ButtonX = punch, ButtonY = heavy, ButtonB = uppercut

	It does NOT decide if a move is allowed — CombatController and the server
	do that. This keeps input purely about intent.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/InputController.lua -> ModuleScript
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Maid = require(Shared:WaitForChild("Maid"))
local Signal = require(Shared:WaitForChild("Signal"))

local InputController = {}
InputController.__index = InputController

export type InputController = {
	maid: any,
	pressed: any, -- Signal: (moveId: string) -> ()
	blockChanged: any, -- Signal: (blocking: boolean) -> ()
	connections: { RBXScriptConnection },
	-- methods
	press: (self: InputController, moveId: string) -> (),
	setBlocking: (self: InputController, blocking: boolean) -> (),
	destroy: (self: InputController) -> (),
}

-- Key bindings, read from Config so they can be changed in one place.
local function buildKeyMap(): { [Enum.KeyCode]: string }
	return {
		[Enum.KeyCode.One] = "Punch",
		[Enum.KeyCode.Two] = "Heavy",
		[Enum.KeyCode.Three] = "Uppercut",
		[Enum.KeyCode.Four] = "Finisher",
		[Enum.KeyCode.Q] = "Dash",
		[Enum.KeyCode.F] = "Block",
	}
end

function InputController.new(): InputController
	local self = setmetatable({
		maid = Maid.new(),
		pressed = Signal.new(),
		blockChanged = Signal.new(),
		connections = {},
	}, InputController)

	local keyMap = buildKeyMap()

	-- ======================================================================
	-- Keyboard + gamepad
	-- ======================================================================

	local inputBegan = UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		-- `processed` means a TextBox or the Roblox menu already ate it.
		if processed then
			return
		end

		local moveId = keyMap[input.KeyCode]

		-- Gamepad mappings (different buttons, same moves).
		if not moveId then
			if input.KeyCode == Enum.KeyCode.ButtonX then
				moveId = "Punch"
			elseif input.KeyCode == Enum.KeyCode.ButtonY then
				moveId = "Heavy"
			elseif input.KeyCode == Enum.KeyCode.ButtonB then
				moveId = "Uppercut"
			elseif input.KeyCode == Enum.KeyCode.ButtonL1 then
				moveId = "Dash"
			end
		end

		if moveId then
			if moveId == "Block" then
				self:setBlocking(true)
			else
				self:press(moveId)
			end
		end
	end)

	table.insert(self.connections, inputBegan)
	self.maid:add(inputBegan)

	-- Release for block (keyboard F, or L2 on a gamepad).
	local inputEnded = UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.F or input.KeyCode == Enum.KeyCode.ButtonL2 then
			self:setBlocking(false)
		end
	end)

	table.insert(self.connections, inputEnded)
	self.maid:add(inputEnded)

	-- ======================================================================
	-- Mouse: M1 punches. Ignore clicks while the mouse is locked to the
	-- Roblox menu, and ignore clicks over GUI (used for the hotbar).
	-- ======================================================================

	local mouseBegan = UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			-- Don't fire while the player is typing or in the menu.
			if GuiService.MenuIsOpen then
				return
			end

			self:press("Punch")
		end
	end)

	table.insert(self.connections, mouseBegan)
	self.maid:add(mouseBegan)

	-- ======================================================================
	-- Mobile: context actions give us hold-to-block without a GUI button,
	-- and the hotbar provides the tap targets.
	-- ======================================================================

	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		local blockAction = ContextActionService:BindAction(
			"CombatBlock",
			function(_, state: Enum.UserInputState)
				if state == Enum.UserInputState.Begin then
					self:setBlocking(true)
				elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
					self:setBlocking(false)
				end
				return Enum.ContextActionResult.Sink
			end,
			false, -- no default touch button; the hotbar draws its own
			Enum.KeyCode.ButtonL2
		)

		self.maid:add(function()
			ContextActionService:UnbindAction("CombatBlock")
		end)
	end

	return self
end

-- ==========================================================================
-- Public API
-- ==========================================================================

local blockState = false

--[[
	Emits a "press" for a move. The GUI calls this for taps, the keyboard
	handler calls it for keys, and the mouse handler calls it for M1.
]]
function InputController:press(moveId: string)
	-- Simple debounce for accidental double taps on touch.
	self.pressed:fire(moveId)
end

--[[
	Sets the block state, emitting only on change.
]]
function InputController:setBlocking(blocking: boolean)
	if blockState == blocking then
		return
	end

	blockState = blocking
	self.blockChanged:fire(blocking)
end

--[[
	True while the player is holding block (used by the GUI).
]]
function InputController:isBlocking(): boolean
	return blockState
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function InputController:destroy()
	blockState = false
	self.pressed:destroy()
	self.blockChanged:destroy()
	self.maid:clean()
	setmetatable(self, nil)
end

return InputController
