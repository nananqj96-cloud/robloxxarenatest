--!strict
--[[
	HotbarGui
	==========
	The custom bottom-centre ability bar. Replaces the Roblox backpack.

	Each slot shows
	  • the keybind (1/2/3/Q/F…)
	  • the move name
	  • an icon built from text/emoji + UIStroke (swap the string for an
	    ImageLabel if you ever upload art — see Config.Gui.Icons)
	  • a radial cooldown wipe plus a numeric countdown
	  • a locked state for the finisher (dark, lock glyph, "Finish a combo")

	Interaction
	  • hover: spring scale-up, brighter outline, name fade-in
	  • press: spring squash feedback
	  • touch: enlarged slots, raised above the jump button

	Everything is created with Instance.new and destroyed by :destroy().
	Nothing is parented to the character, so it survives respawn.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/Gui/HotbarGui.lua -> ModuleScript
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Maid = require(Shared:WaitForChild("Maid"))
local Signal = require(Shared:WaitForChild("Signal"))
local Spring = require(Shared:WaitForChild("Spring"))

local THEME = Config.Theme

-- Config stays read-only; these locals are just short names for the values we
-- use a lot. Note the GUI config is nested (Config.Gui.Hotbar.*) so a human
-- editing it reads it as a hierarchy.
local HOTBAR = Config.Gui.Hotbar

local SCREEN_GUI_NAME = "CombatGui"
local SLOT_SIZE = HOTBAR.SlotSize
local TOUCH_SLOT_SIZE = Vector2.new(
	math.floor(HOTBAR.SlotSize.X * HOTBAR.MobileScale),
	math.floor(HOTBAR.SlotSize.Y * HOTBAR.MobileScale)
)
local SLOT_CORNER_RADIUS = HOTBAR.CornerRadius.Offset
local OUTLINE_THICKNESS = HOTBAR.OutlineThickness
local SLOT_GAP = HOTBAR.SlotPadding
local BOTTOM_OFFSET = HOTBAR.BottomOffset
local TOUCH_BOTTOM_OFFSET = HOTBAR.MobileBottomOffset
local HOVER_SCALE = HOTBAR.HoverScale
local EMPTY_SLOTS = 2

local HotbarGui = {}
HotbarGui.__index = HotbarGui

export type Slot = {
	moveId: string,
	name: string,
	keybind: string,
	icon: string,
	color: Color3,
	-- instances
	button: TextButton,
	root: Frame,
	scale: UIScale,
	stroke: UIStroke,
	nameLabel: TextLabel,
	keyLabel: TextLabel,
	iconLabel: TextLabel,
	cooldownFrame: Frame,
	cooldownLabel: TextLabel,
	cooldownCover: Frame,
	lockGroup: Frame?,
	-- state
	hovered: boolean,
	pressed: boolean,
	hoverSpring: any,
	cooldownUntil: number,
	duration: number,
}

export type HotbarGui = {
	maid: any,
	gui: ScreenGui,
	slots: { [string]: Slot },
	slotPressed: any, -- Signal (moveId)
	-- methods
	setLocked: (self: HotbarGui, locked: boolean) -> (),
	startCooldown: (self: HotbarGui, moveId: string, duration: number) -> (),
	flashSlot: (self: HotbarGui, moveId: string, color: Color3?) -> (),
	destroy: (self: HotbarGui) -> (),
}

-- ==========================================================================
-- Small builders
-- ==========================================================================

local function corner(parent: Instance, radius: number): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function gradient(parent: Instance, from: Color3, to: Color3, rotation: number?): UIGradient
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(from, to)
	g.Rotation = rotation or 90
	g.Parent = parent
	return g
end

local function stroke(parent: Instance, color: Color3, thickness: number, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

-- ==========================================================================
-- Construction
-- ==========================================================================

--[[
	Creates one slot's full visual tree.
]]
local function buildSlot(
	parent: Instance,
	moveId: string,
	name: string,
	keybind: string,
	icon: string,
	color: Color3,
	order: number,
	isTouch: boolean
): Slot
	local slotSize = if isTouch then TOUCH_SLOT_SIZE else SLOT_SIZE

	local button = Instance.new("TextButton")
	button.Name = "Slot_" .. moveId
	button.Size = UDim2.fromOffset(slotSize.X, slotSize.Y)
	button.BackgroundColor3 = THEME.slot
	button.BackgroundTransparency = 0.05
	button.BorderSizePixel = 0
	button.Text = ""
	button.AutoButtonColor = false
	button.LayoutOrder = order
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.Parent = parent

	corner(button, SLOT_CORNER_RADIUS)
	local slotGradient = gradient(button, THEME.slot, THEME.panelEnd, 90)

	local outline = stroke(button, THEME.outline, OUTLINE_THICKNESS, 0.25)

	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = button

	-- Icon: an emoji / glyph. Swap for an ImageLabel if you upload art.
	local iconLabel = Instance.new("TextLabel")
	iconLabel.Name = "Icon"
	iconLabel.Size = UDim2.fromScale(1, 0.58)
	iconLabel.Position = UDim2.fromScale(0, 0.06)
	iconLabel.BackgroundTransparency = 1
	iconLabel.Font = THEME.font
	iconLabel.Text = icon
	iconLabel.TextColor3 = color
	iconLabel.TextScaled = true
	iconLabel.TextXAlignment = Enum.TextXAlignment.Center
	iconLabel.Parent = button

	local iconScale = Instance.new("UIScale")
	iconScale.Scale = 0.62
	iconScale.Parent = iconLabel

	local iconGlow = Instance.new("UIStroke")
	iconGlow.Color = color
	iconGlow.Thickness = 1
	iconGlow.Transparency = 0.55
	iconGlow.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	iconGlow.Parent = iconLabel

	-- Move name, fades in on hover.
	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "MoveName"
	nameLabel.Size = UDim2.new(1, -4, 0, 14)
	nameLabel.Position = UDim2.new(0, 2, 1, -17)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Font = THEME.fontAlt
	nameLabel.Text = string.upper(name)
	nameLabel.TextColor3 = THEME.text
	nameLabel.TextSize = if isTouch then 12 else 10
	nameLabel.TextTransparency = 1
	nameLabel.Parent = button

	-- Keybind badge, top-left.
	local keyLabel = Instance.new("TextLabel")
	keyLabel.Name = "Keybind"
	keyLabel.Size = UDim2.fromOffset(if isTouch then 20 else 15, if isTouch then 20 else 15)
	keyLabel.Position = UDim2.fromOffset(3, 2)
	keyLabel.BackgroundColor3 = Color3.fromRGB(6, 5, 10)
	keyLabel.BackgroundTransparency = 0.25
	keyLabel.BorderSizePixel = 0
	keyLabel.Font = THEME.font
	keyLabel.Text = keybind
	keyLabel.TextColor3 = THEME.textDim
	keyLabel.TextSize = if isTouch then 12 else 9
	keyLabel.Parent = button

	corner(keyLabel, 4)

	-- Cooldown: a vertical wipe (cheap, crisp, reads at any size).
	local cooldownFrame = Instance.new("Frame")
	cooldownFrame.Name = "Cooldown"
	cooldownFrame.Size = UDim2.fromScale(1, 0)
	cooldownFrame.Position = UDim2.fromScale(0, 1)
	cooldownFrame.AnchorPoint = Vector2.new(0, 1)
	cooldownFrame.BackgroundColor3 = Color3.fromRGB(5, 4, 9)
	cooldownFrame.BackgroundTransparency = 0.2
	cooldownFrame.BorderSizePixel = 0
	cooldownFrame.Visible = false
	cooldownFrame.ZIndex = 3
	cooldownFrame.Parent = button

	corner(cooldownFrame, SLOT_CORNER_RADIUS - 2)
	local cooldownCover = Instance.new("Frame")
	cooldownCover.Name = "Cover"
	cooldownCover.Size = UDim2.fromScale(1, 1)
	cooldownCover.BackgroundTransparency = 1
	cooldownCover.Parent = cooldownFrame

	local cooldownLabel = Instance.new("TextLabel")
	cooldownLabel.Name = "Countdown"
	cooldownLabel.Size = UDim2.fromScale(1, 1)
	cooldownLabel.BackgroundTransparency = 1
	cooldownLabel.Font = THEME.font
	cooldownLabel.Text = ""
	cooldownLabel.TextColor3 = Color3.fromRGB(255, 220, 220)
	cooldownLabel.TextScaled = true
	cooldownLabel.TextTransparency = 1
	cooldownLabel.ZIndex = 4
	cooldownLabel.Parent = button

	local countdownScale = Instance.new("UIScale")
	countdownScale.Scale = 0.4
	countdownScale.Parent = cooldownLabel

	return {
		moveId = moveId,
		name = name,
		keybind = keybind,
		icon = icon,
		color = color,
		button = button,
		root = button,
		scale = scale,
		stroke = outline,
		nameLabel = nameLabel,
		keyLabel = keyLabel,
		iconLabel = iconLabel,
		cooldownFrame = cooldownFrame,
		cooldownLabel = cooldownLabel,
		cooldownCover = cooldownCover,
		lockGroup = nil,
		hovered = false,
		pressed = false,
		hoverSpring = Spring.snappy(1),
		cooldownUntil = 0,
		duration = 0,
	}
end

--[[
	Builds the locked overlay for the finisher slot: dark cover, lock glyph
	and the hint text.
]]
local function buildLock(slot: Slot, isTouch: boolean)
	local lock = Instance.new("Frame")
	lock.Name = "LockOverlay"
	lock.Size = UDim2.fromScale(1, 1)
	lock.BackgroundColor3 = THEME.slotLocked
	lock.BackgroundTransparency = 0.12
	lock.BorderSizePixel = 0
	lock.Visible = false
	lock.ZIndex = 5
	lock.Parent = slot.button

	corner(lock, SLOT_CORNER_RADIUS)

	local lockGlyph = Instance.new("TextLabel")
	lockGlyph.Name = "LockGlyph"
	lockGlyph.Size = UDim2.fromScale(1, 0.5)
	lockGlyph.Position = UDim2.fromScale(0, 0.08)
	lockGlyph.BackgroundTransparency = 1
	lockGlyph.Font = THEME.font
	lockGlyph.Text = "🔒"
	lockGlyph.TextColor3 = THEME.outlineLocked
	lockGlyph.TextScaled = true
	lockGlyph.ZIndex = 6
	lockGlyph.Parent = lock

	local lockScale = Instance.new("UIScale")
	lockScale.Scale = 0.5
	lockScale.Parent = lockGlyph

	local hint = Instance.new("TextLabel")
	hint.Name = "Hint"
	hint.Size = UDim2.new(1, -4, 0, 18)
	hint.Position = UDim2.new(0, 2, 1, -22)
	hint.BackgroundTransparency = 1
	hint.Font = THEME.fontAlt
	hint.Text = "FINISH A COMBO"
	hint.TextColor3 = Color3.fromRGB(120, 116, 145)
	hint.TextSize = if isTouch then 9 else 8
	hint.TextWrapped = true
	hint.ZIndex = 6
	hint.Parent = lock

	slot.lockGroup = lock
end

-- ==========================================================================
-- Public methods
-- ==========================================================================

function HotbarGui.new(): HotbarGui
	local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

	local self = setmetatable({
		maid = Maid.new(),
		gui = nil :: any,
		slots = {},
		slotPressed = Signal.new(),
	}, HotbarGui)

	-- ---- the ScreenGui ---------------------------------------------------
	local existing = nil

	for _, child in ipairs(game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui"):GetChildren()) do
		if child.Name == SCREEN_GUI_NAME then
			existing = child
		end
	end

	if existing then
		existing:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = SCREEN_GUI_NAME
	gui.ResetOnSpawn = false -- must survive respawn
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 10
	gui.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")

	self.gui = gui

	-- ---- container -------------------------------------------------------
	local container = Instance.new("Frame")
	container.Name = "HotbarRoot"
	container.AnchorPoint = Vector2.new(0.5, 1)
	container.Position = UDim2.new(
		0.5,
		0,
		1,
		-(if isTouch then TOUCH_BOTTOM_OFFSET else BOTTOM_OFFSET)
	)
	container.Size = UDim2.fromOffset(0, 0)
	container.BackgroundTransparency = 1
	container.Parent = gui

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, SLOT_GAP)
	layout.Parent = container

	local padding = Instance.new("UIPadding")
	padding.PaddingBottom = UDim.new(0, 0)
	padding.Parent = container

	-- ---- slots -----------------------------------------------------------
	local definitions = {
		{ moveId = "Punch", name = "Punch", key = "1", icon = "👊", color = THEME.punch },
		{ moveId = "Heavy", name = "Heavy", key = "2", icon = "💥", color = THEME.heavy },
		{ moveId = "Uppercut", name = "Upper", key = "3", icon = "⬆", color = THEME.uppercut },
		{ moveId = "Finisher", name = "Finisher", key = "4", icon = "✹", color = THEME.finisher },
		{ moveId = "Dash", name = "Dash", key = "Q", icon = "⤢", color = THEME.outlineBright },
		{ moveId = "Block", name = "Block", key = "F", icon = "🛡", color = THEME.outline },
	}

	for index, definition in ipairs(definitions) do
		local slot = buildSlot(
			container,
			definition.moveId,
			definition.name,
			definition.key,
			definition.icon,
			definition.color,
			index,
			isTouch
		)

		if definition.moveId == "Finisher" then
			buildLock(slot, isTouch)
		end

		self.slots[definition.moveId] = slot
		self:_wireSlot(slot)
	end

	-- ---- empty placeholder slots ----------------------------------------
	for index = 1, EMPTY_SLOTS do
		local empty = Instance.new("Frame")
		empty.Name = "EmptySlot"
		empty.Size = UDim2.fromOffset(
			if isTouch then TOUCH_SLOT_SIZE.X else SLOT_SIZE.X,
			if isTouch then TOUCH_SLOT_SIZE.Y else SLOT_SIZE.Y
		)
		empty.BackgroundColor3 = THEME.panel
		empty.BackgroundTransparency = 0.55
		empty.BorderSizePixel = 0
		empty.LayoutOrder = #definitions + index
		empty.Parent = container

		corner(empty, SLOT_CORNER_RADIUS)
		stroke(empty, THEME.outlineLocked, 1, 0.6)
	end

	-- ---- per-frame: springs + cooldown ----------------------------------
	local renderConnection = RunService.RenderStepped:Connect(function(dt: number)
		self:_update(dt)
	end)

	self.maid:add(renderConnection)

	return self
end

--[[
	Hooks hover, press and touch events for one slot.
]]
function HotbarGui:_wireSlot(slot: Slot)
	local maid = Maid.new()

	maid:add(slot.button.MouseEnter:Connect(function()
		slot.hovered = true
		slot.hoverSpring.target = HOVER_SCALE
		TweenService:Create(slot.nameLabel, TweenInfo.new(0.16), { TextTransparency = 0 }):Play()
		TweenService:Create(slot.stroke, TweenInfo.new(0.16), {
			Color = THEME.outlineBright,
			Transparency = 0,
		}):Play()
	end))

	maid:add(slot.button.MouseLeave:Connect(function()
		slot.hovered = false
		slot.hoverSpring.target = 1
		TweenService:Create(slot.nameLabel, TweenInfo.new(0.22), { TextTransparency = 1 }):Play()
		TweenService:Create(slot.stroke, TweenInfo.new(0.22), {
			Color = THEME.outline,
			Transparency = 0.25,
		}):Play()
	end))

	maid:add(slot.button.MouseButton1Down:Connect(function()
		slot.pressed = true
		slot.hoverSpring:impulse(-4)
		self.slotPressed:fire(slot.moveId)
	end))

	maid:add(slot.button.MouseButton1Up:Connect(function()
		slot.pressed = false
	end))

	-- Touch needs explicit handling; MouseButton1Down does not fire on mobile
	-- for all device types.
	maid:add(slot.button.TouchTap:Connect(function()
		self.slotPressed:fire(slot.moveId)
	end))

	self.maid:add(maid)
end

--[[
	Per-frame: settle hover springs and drive the cooldown wipe.
]]
function HotbarGui:_update(dt: number)
	local now = os.clock()

	for _, slot in pairs(self.slots) do
		slot.hoverSpring:update(dt)
		local target = slot.hoverSpring.position
		slot.scale.Scale = math.clamp(target, 0.85, HOVER_SCALE)

		-- Cooldown wipe.
		if slot.cooldownUntil > now and slot.duration > 0 then
			local remaining = slot.cooldownUntil - now
			local progress = math.clamp(remaining / slot.duration, 0, 1)

			slot.cooldownFrame.Visible = true
			slot.cooldownFrame.Size = UDim2.fromScale(1, progress)
			slot.cooldownLabel.Text = string.format("%.1f", remaining)
			slot.cooldownLabel.TextTransparency = 1 - progress * 0.4
		elseif slot.cooldownFrame.Visible then
			slot.cooldownFrame.Visible = false
			slot.cooldownLabel.Text = ""
			slot.cooldownLabel.TextTransparency = 1
		end
	end
end

--[[
	Locks or unlocks the finisher slot with the full ceremony: flash, shake,
	glow, lock-break.
]]
function HotbarGui:setLocked(locked: boolean)
	local slot = self.slots.Finisher

	if not slot then
		return
	end

	local overlay = slot.lockGroup

	if not overlay then
		return
	end

	if locked then
		overlay.Visible = true
		overlay.BackgroundTransparency = 0.12
		slot.button.BackgroundColor3 = THEME.slot
		return
	end

	if not overlay.Visible then
		return
	end

	-- ---- unlock animation ------------------------------------------------
	overlay.Visible = true

	-- 1. Flash the overlay white.
	local flash = Instance.new("Frame")
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	flash.BackgroundTransparency = 0.1
	flash.BorderSizePixel = 0
	flash.ZIndex = 8
	flash.Parent = slot.button

	local flashCorner = Instance.new("UICorner")
	flashCorner.CornerRadius = UDim.new(0, SLOT_CORNER_RADIUS)
	flashCorner.Parent = flash

	TweenService:Create(flash, TweenInfo.new(0.25), { BackgroundTransparency = 1 }):Play()

	-- 2. Shake the slot.
	local basePosition = slot.button.Position
	local shakeStrength = 6
	local shakeStart = os.clock()

	local shakeConnection
	shakeConnection = RunService.RenderStepped:Connect(function()
		local elapsed = os.clock() - shakeStart

		if elapsed > 0.35 then
			shakeConnection:Disconnect()
			slot.button.Position = basePosition
			return
		end

		local decay = 1 - elapsed / 0.35
		slot.button.Position = basePosition + UDim2.fromOffset(
			math.noise(elapsed * 40, 0) * shakeStrength * decay,
			math.noise(0, elapsed * 40) * shakeStrength * decay
		)
	end)

	-- 3. Burst of glow on the outline.
	slot.stroke.Color = THEME.outlineBright
	slot.stroke.Transparency = 0
	slot.stroke.Thickness = OUTLINE_THICKNESS * 3

	TweenService:Create(
		slot.stroke,
		TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Thickness = OUTLINE_THICKNESS, Color = THEME.outline }
	):Play()

	-- 4. The lock glyph breaks: scale up and fade.
	local lockGlyph = overlay:FindFirstChild("LockGlyph")

	if lockGlyph and lockGlyph:IsA("TextLabel") then
		local glyphScale = lockGlyph:FindFirstChildOfClass("UIScale")

		if glyphScale then
			TweenService:Create(
				glyphScale,
				TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = 1.6 }
			):Play()
		end

		TweenService:Create(
			lockGlyph,
			TweenInfo.new(0.3),
			{ TextTransparency = 1, TextColor3 = Color3.fromRGB(255, 255, 255) }
		):Play()
	end

	local hint = overlay:FindFirstChild("Hint")

	if hint and hint:IsA("TextLabel") then
		TweenService:Create(hint, TweenInfo.new(0.2), { TextTransparency = 1 }):Play()
	end

	-- 5. Hide the overlay once the ceremony finishes.
	task.delay(0.36, function()
		if overlay.Parent then
			overlay.Visible = false

			-- Reset glyph state for a future lock.
			if lockGlyph and lockGlyph:IsA("TextLabel") then
				local glyphScale = lockGlyph:FindFirstChildOfClass("UIScale")

				if glyphScale then
					glyphScale.Scale = 0.5
				end

				lockGlyph.TextTransparency = 0
				lockGlyph.TextColor3 = THEME.outlineLocked
			end

			if hint and hint:IsA("TextLabel") then
				hint.TextTransparency = 0
			end

			if flash.Parent then
				flash:Destroy()
			end
		end
	end)
end

--[[
	Starts the cooldown wipe for a slot.
]]
function HotbarGui:startCooldown(moveId: string, duration: number)
	local slot = self.slots[moveId]

	if not slot then
		return
	end

	slot.cooldownUntil = os.clock() + duration
	slot.duration = duration

	slot.cooldownLabel.TextTransparency = 1
	slot.cooldownFrame.Visible = true
end

--[[
	A short colour flash on a slot (used when the finisher fires).
]]
function HotbarGui:flashSlot(moveId: string, color: Color3?)
	local slot = self.slots[moveId]

	if not slot then
		return
	end

	local flashColor = color or slot.color

	slot.stroke.Color = flashColor
	slot.stroke.Thickness = OUTLINE_THICKNESS * 2.5

	TweenService:Create(
		slot.stroke,
		TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Thickness = OUTLINE_THICKNESS, Color = THEME.outline }
	):Play()

	-- Brief icon glow.
	local originalColor = slot.iconLabel.TextColor3

	TweenService:Create(slot.iconLabel, TweenInfo.new(0.1), { TextColor3 = Color3.new(1, 1, 1) }):Play()

	task.delay(0.14, function()
		if slot.iconLabel.Parent then
			TweenService:Create(slot.iconLabel, TweenInfo.new(0.3), { TextColor3 = originalColor }):Play()
		end
	end)
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function HotbarGui:destroy()
	self.slotPressed:destroy()
	self.maid:clean()

	if self.gui then
		self.gui:Destroy()
		self.gui = nil :: any
	end

	table.clear(self.slots)
	setmetatable(self, nil)
end

return HotbarGui
