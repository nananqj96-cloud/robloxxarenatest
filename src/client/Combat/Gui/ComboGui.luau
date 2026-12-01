--!strict
--[[
	ComboGui
	=========
	The right-hand HUD: combo counter, combo timer bar, finisher meter and
	the "FINISHER READY" state with a vignette.

	Layout (right side, vertically centred):

	        12
	        HITS          <- colour ramps white -> yellow -> orange -> red
	     ▓▓▓▓▓░░░░        <- combo window timer
	   FINISHER READY     <- appears when the finisher unlocks

	Everything is created with Instance.new, driven by springs and
	TweenService, and removed by :destroy().

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/Gui/ComboGui.lua -> ModuleScript
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Maid = require(Shared:WaitForChild("Maid"))
local Spring = require(Shared:WaitForChild("Spring"))

local THEME = Config.Theme
local COMBO = Config.Gui.Combo
local FINISHER_GUI = Config.Gui.Finisher

local ComboGui = {}
ComboGui.__index = ComboGui

export type ComboGui = {
	maid: any,
	gui: ScreenGui,
	comboRoot: Frame,
	comboNumber: TextLabel,
	comboHitsLabel: TextLabel,
	timerBar: Frame,
	timerFill: Frame,
	finisherLabel: TextLabel,
	vignette: Frame,
	comboSpring: any,
	readySpring: any,
	hits: number,
	windowDuration: number,
	windowStartedAt: number,
	finisherReady: boolean,
	pulseTime: number,
	-- methods
	setCombo: (self: ComboGui, hits: number) -> (),
	bumpCombo: (self: ComboGui, hits: number) -> (),
	setFinisherReady: (self: ComboGui, ready: boolean) -> (),
	destroy: (self: ComboGui) -> (),
}

-- ==========================================================================
-- Colour ramp
-- ==========================================================================

--[[
	Returns the combo colour for a given hit count by walking
	Theme.comboRamp, which is an ordered list of { at, color }.
]]
local function comboColor(hits: number): Color3
	local ramp = THEME.comboRamp
	local result = ramp[1].color

	for index = 2, #ramp do
		local previous = ramp[index - 1]
		local current = ramp[index]

		if hits <= current.at then
			local span = current.at - previous.at

			if span <= 0 then
				return current.color
			end

			local alpha = math.clamp((hits - previous.at) / span, 0, 1)
			return previous.color:Lerp(current.color, alpha)
		end

		result = current.color
	end

	return result
end

-- ==========================================================================
-- Construction
-- ==========================================================================

local function addCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

function ComboGui.new(): ComboGui
	local playerGui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")

	-- Destroy any previous copy so a respawn can never stack HUDs.
	local existing = playerGui:FindFirstChild("ComboGui")

	if existing then
		existing:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "ComboGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 9
	gui.Parent = playerGui

	local self = setmetatable({
		maid = Maid.new(),
		gui = gui,
		comboRoot = nil :: any,
		comboNumber = nil :: any,
		comboHitsLabel = nil :: any,
		timerBar = nil :: any,
		timerFill = nil :: any,
		finisherLabel = nil :: any,
		vignette = nil :: any,
		comboSpring = Spring.new(1, { stiffness = COMBO.PopStiffness, damping = COMBO.PopDamping }),
		readySpring = Spring.soft(0),
		hits = 0,
		windowDuration = Config.Combat.ComboWindow,
		windowStartedAt = 0,
		finisherReady = false,
		pulseTime = 0,
	}, ComboGui)

	-- ======================================================================
	-- Vignette (behind everything, only visible when the finisher is ready)
	-- ======================================================================

	local vignette = Instance.new("Frame")
	vignette.Name = "FinisherVignette"
	vignette.Size = UDim2.fromScale(1, 1)
	vignette.BackgroundColor3 = THEME.finisher
	vignette.BackgroundTransparency = 1
	vignette.BorderSizePixel = 0
	vignette.ZIndex = 1
	vignette.Parent = gui

	-- A radial-ish vignette using a gradient from transparent centre to
	-- coloured edges. Rotated 90 so it reads top/bottom rather than left/right.
	local vignetteGradient = Instance.new("UIGradient")
	vignetteGradient.Rotation = 90
	vignetteGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.new(0, 0, 0)),
		ColorSequenceKeypoint.new(0.45, Color3.new(0, 0, 0)),
		ColorSequenceKeypoint.new(1, THEME.finisher),
	})
	vignetteGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 1),
		NumberSequenceKeypoint.new(1, FINISHER_GUI.VignetteTransparency),
	})
	vignetteGradient.Parent = vignette

	self.vignette = vignette

	-- ======================================================================
	-- Combo block (right side)
	-- ======================================================================

	local comboRoot = Instance.new("Frame")
	comboRoot.Name = "ComboRoot"
	comboRoot.AnchorPoint = Vector2.new(1, 0.5)
	comboRoot.Position = UDim2.new(1, -COMBO.OffsetFromRight, 0.5, -COMBO.OffsetFromCenter)
	comboRoot.Size = UDim2.fromOffset(210, 190)
	comboRoot.BackgroundTransparency = 1
	comboRoot.Parent = gui

	local comboScale = Instance.new("UIScale")
	comboScale.Scale = 1
	comboScale.Parent = comboRoot

	self.comboRoot = comboRoot

	-- The big number.
	local number = Instance.new("TextLabel")
	number.Name = "ComboNumber"
	number.AnchorPoint = Vector2.new(1, 0)
	number.Position = UDim2.new(1, 0, 0, 0)
	number.Size = UDim2.fromOffset(210, COMBO.NumberSize)
	number.BackgroundTransparency = 1
	number.Font = THEME.font
	number.Text = "0"
	number.TextColor3 = Color3.new(1, 1, 1)
	number.TextSize = COMBO.NumberSize
	number.TextXAlignment = Enum.TextXAlignment.Right
	number.TextStrokeTransparency = 0.35
	number.TextStrokeColor3 = Color3.new(0, 0, 0)
	number.TextTransparency = 1
	number.Parent = comboRoot

	self.comboNumber = number

	-- "HITS".
	local hitsLabel = Instance.new("TextLabel")
	hitsLabel.Name = "HitsLabel"
	hitsLabel.AnchorPoint = Vector2.new(1, 0)
	hitsLabel.Position = UDim2.new(1, 0, 0, COMBO.NumberSize - 8)
	hitsLabel.Size = UDim2.fromOffset(210, COMBO.HitLabelSize + 6)
	hitsLabel.BackgroundTransparency = 1
	hitsLabel.Font = THEME.font
	hitsLabel.Text = "HITS"
	hitsLabel.TextColor3 = THEME.textDim
	hitsLabel.TextSize = COMBO.HitLabelSize
	hitsLabel.TextXAlignment = Enum.TextXAlignment.Right
	hitsLabel.TextTransparency = 1
	hitsLabel.Parent = comboRoot

	self.comboHitsLabel = hitsLabel

	-- Combo window timer.
	local timerBar = Instance.new("Frame")
	timerBar.Name = "TimerBar"
	timerBar.AnchorPoint = Vector2.new(1, 0)
	timerBar.Position = UDim2.new(1, 0, 0, COMBO.NumberSize + COMBO.HitLabelSize + 6)
	timerBar.Size = UDim2.fromOffset(150, 6)
	timerBar.BackgroundColor3 = Color3.fromRGB(10, 9, 15)
	timerBar.BorderSizePixel = 0
	timerBar.BackgroundTransparency = 0.15
	timerBar.Parent = comboRoot

	addCorner(timerBar, 3)

	local timerFill = Instance.new("Frame")
	timerFill.Name = "Fill"
	timerFill.Size = UDim2.fromScale(1, 1)
	timerFill.BackgroundColor3 = Color3.new(1, 1, 1)
	timerFill.BorderSizePixel = 0
	timerFill.Parent = timerBar

	addCorner(timerFill, 3)

	local fillGradient = Instance.new("UIGradient")
	fillGradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(255, 180, 90))
	fillGradient.Parent = timerFill

	self.timerBar = timerBar
	self.timerFill = timerFill

	-- ======================================================================
	-- Finisher ready text
	-- ======================================================================

	local finisherLabel = Instance.new("TextLabel")
	finisherLabel.Name = "FinisherReady"
	finisherLabel.AnchorPoint = Vector2.new(1, 0)
	finisherLabel.Position = UDim2.new(1, 0, 0, COMBO.NumberSize + COMBO.HitLabelSize + 24)
	finisherLabel.Size = UDim2.fromOffset(240, 30)
	finisherLabel.BackgroundTransparency = 1
	finisherLabel.Font = THEME.font
	finisherLabel.Text = FINISHER_GUI.ReadyText
	finisherLabel.TextColor3 = THEME.finisher
	finisherLabel.TextSize = 22
	finisherLabel.TextXAlignment = Enum.TextXAlignment.Right
	finisherLabel.TextStrokeTransparency = 0.4
	finisherLabel.TextStrokeColor3 = Color3.new(0, 0, 0)
	finisherLabel.TextTransparency = 1
	finisherLabel.Parent = comboRoot

	self.finisherLabel = finisherLabel

	-- ======================================================================
	-- Per-frame animation
	-- ======================================================================

	local renderConnection = RunService.RenderStepped:Connect(function(dt: number)
		self:_update(dt)
	end)

	self.maid:add(renderConnection)

	-- Reset when the character dies so nothing lingers.
	local player = game:GetService("Players").LocalPlayer

	self.maid:add(player.CharacterAdded:Connect(function()
		self:setCombo(0)
	end))

	return self
end

-- ==========================================================================
-- Update
-- ==========================================================================

function ComboGui:_update(dt: number)
	-- ---- combo number pop ------------------------------------------------
	self.comboSpring:update(dt)

	local scale = 1 + (self.comboSpring.position - 1) * 0.6
	local comboScale = self.comboRoot:FindFirstChildOfClass("UIScale")

	if comboScale then
		comboScale.Scale = math.clamp(scale, 0.6, COMBO.PopScale)
	end

	-- Fade the whole combo block out when there is no combo.
	local targetTransparency = if self.hits > 0 then 0 else 1
	local number = self.comboNumber
	number.TextTransparency = number.TextTransparency + (targetTransparency - number.TextTransparency) * math.clamp(dt * 12, 0, 1)
	self.comboHitsLabel.TextTransparency = number.TextTransparency
	self.timerBar.BackgroundTransparency = if self.hits > 0 then 0.15 else 1

	-- ---- colour ramp -----------------------------------------------------
	number.TextColor3 = comboColor(self.hits)

	-- ---- combo timer -----------------------------------------------------
	if self.hits > 0 and self.windowDuration > 0 then
		local elapsed = os.clock() - self.windowStartedAt
		local remaining = math.clamp(1 - elapsed / self.windowDuration, 0, 1)

		self.timerFill.Size = UDim2.fromScale(remaining, 1)

		if remaining <= 0 then
			self:setCombo(0)
		end
	end

	-- ---- finisher ready pulse -------------------------------------------
	self.pulseTime += dt

	if self.finisherReady then
		self.readySpring.target = 1
		self.readySpring:update(dt)

		local pulse = 0.5 + 0.5 * math.sin(self.pulseTime * FINISHER_GUI.PulseSpeed)

		self.finisherLabel.TextTransparency = 1 - (0.25 + 0.75 * pulse)
		self.finisherLabel.TextSize = 20 + pulse * 4

		-- Vignette breathes with the pulse.
		local gradient = self.vignette:FindFirstChildOfClass("UIGradient")

		if gradient then
			gradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 1),
				NumberSequenceKeypoint.new(1, FINISHER_GUI.VignetteTransparency + 0.2 * (1 - pulse)),
			})
		end
	else
		self.readySpring.target = 0
		self.readySpring:update(dt)
		self.finisherLabel.TextTransparency = 1
		self.finisherLabel.TextSize = 20
	end
end

-- ==========================================================================
-- Public API
-- ==========================================================================

--[[
	Sets the combo count with no pop animation.
]]
function ComboGui:setCombo(hits: number)
	self.hits = math.max(0, hits)
	self.windowStartedAt = os.clock()

	self.comboNumber.Text = tostring(self.hits)

	-- Refill the timer bar whenever the combo changes.
	self.timerFill.Size = UDim2.fromScale(if self.hits > 0 then 1 else 0, 1)
end

--[[
	Adds a hit and plays the bounce.
]]
function ComboGui:bumpCombo(hits: number)
	self.hits = math.max(0, hits)
	self.windowStartedAt = os.clock()

	self.comboNumber.Text = tostring(self.hits)
	self.timerFill.Size = UDim2.fromScale(1, 1)

	-- Spring pop: push the value past 1 so it overshoots.
	self.comboSpring.position = COMBO.PopScale
	self.comboSpring.velocity = 0
	self.comboSpring.target = 1

	-- Number flashes white on each hit regardless of ramp colour.
	self.comboNumber.TextColor3 = Color3.new(1, 1, 1)
end

--[[
	Toggles the "finisher ready" state: pulsing text plus the light vignette.
]]
function ComboGui:setFinisherReady(ready: boolean)
	if self.finisherReady == ready then
		return
	end

	self.finisherReady = ready
	self.pulseTime = 0

	if ready then
		-- Pop the label in.
		self.finisherLabel.TextTransparency = 0
		self.finisherLabel.TextSize = 30

		local gradient = self.vignette:FindFirstChildOfClass("UIGradient")

		if gradient then
			gradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 1),
				NumberSequenceKeypoint.new(1, FINISHER_GUI.VignetteTransparency),
			})
		end
	else
		self.finisherLabel.TextTransparency = 1

		local gradient = self.vignette:FindFirstChildOfClass("UIGradient")

		if gradient then
			gradient.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(1, 1),
			})
		end
	end
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function ComboGui:destroy()
	self.maid:clean()

	if self.gui then
		self.gui:Destroy()
		self.gui = nil :: any
	end

	setmetatable(self, nil)
end

return ComboGui
