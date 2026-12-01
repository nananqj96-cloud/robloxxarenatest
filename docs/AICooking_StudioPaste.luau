--[[
================================================================================
  "AI is cooking" — single-file Roblox GUI
================================================================================

  QUICKEST SETUP (no Rojo needed)
    1. Open your place in Roblox Studio.
    2. In the Explorer, right-click StarterGui -> Insert Object -> ScreenGui.
       Rename it to AICookingGui (optional, the script handles either name).
    3. Hover AICookingGui, click the + button -> insert a LocalScript.
    4. Paste ALL of this file into that LocalScript (replace the default line).
    5. Press Play. The card animates in the centre of the screen.

  With Rojo, this same code already lives at
    src/StarterGui/AICookingGui/init.client.luau
  and is mapped to StarterGui.AICookingGui by default.project.json.

  Everything below builds the GUI in code, so there are no assets to upload.
================================================================================
]]

--[[
	AI is cooking
	====================================================================
	A modern, fully-animated "AI is cooking" card for StarterGui.

	This script is the child of the AICookingGui ScreenGui in StarterGui.
	Everything below is built from code at runtime, so there are no
	external assets to upload and nothing to break in the Explorer.

	What happens when the game starts
	  • A soft scrim fades in over the game.
	  • The card pops in (slight overshoot) and rises into place.
	  • The AI orb, headline and progress bar fade in, staggered.
	  • Ambient motion keeps it alive:
	      - the orb pulses while its gradient slowly rotates
	      - two rings ripple outwards
	      - a warm light sweeps across the glass surface
	      - the progress bar slides like an indeterminate loader
	      - the status line rotates through cooking statuses
	  • Press H to hide / show (keyboard only, hint hides on touch).

	Customise everything in CONFIG and PALETTE below.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

-- ======================================================================
-- Configuration
-- ======================================================================

local CONFIG = {
	title = "AI is cooking",
	hint = "Press H to hide",

	-- Status line that rotates under the title.
	statuses = {
		"gathering ingredients",
		"preheating the oven",
		"simmering the sauce",
		"seasoning to taste",
		"plating up",
	},

	-- Seconds until the card hides itself. 0 = stay on screen.
	autoHideAfter = 0,
}

local PALETTE = {
	scrim = Color3.fromRGB(4, 6, 12),
	surfaceStart = Color3.fromRGB(24, 26, 41),
	surfaceEnd = Color3.fromRGB(12, 11, 20),
	accentWarm = Color3.fromRGB(255, 178, 92),
	accentCoral = Color3.fromRGB(255, 99, 132),
	accentViolet = Color3.fromRGB(148, 108, 255),
	textPrimary = Color3.fromRGB(247, 248, 253),
	textWarm = Color3.fromRGB(255, 214, 178),
	textMuted = Color3.fromRGB(154, 162, 189),
}

-- Layout (offsets, in pixels)
local CARD_HEIGHT = 176
local CARD_MAX_WIDTH = 470
local CARD_MIN_WIDTH = 260
local CARD_PADDING = 26
local ORB_SIZE = 58
local ORB_GAP = 18

-- How dark the backdrop stays once the intro has finished. Keeping it light
-- means the card reads as an overlay without hiding the game.
local SCRIM_REST = 0.72

-- Respect the player's "Reduce Motion" accessibility setting.
local reducedMotion = false
pcall(function()
	reducedMotion = GuiService.ReducedMotionEnabled
end)

-- Every tween duration is multiplied by this. Reduced motion = snappier,
-- and the big sweeping effects are skipped entirely below.
local MOTION = if reducedMotion then 0.45 else 1

-- ======================================================================
-- Small helpers
-- ======================================================================

local function create(className, properties)
	local instance = Instance.new(className)
	local parent = properties and properties.Parent

	if properties then
		for property, value in pairs(properties) do
			if property ~= "Parent" then
				instance[property] = value
			end
		end
	end

	if parent then
		instance.Parent = parent
	end

	return instance
end

local function addGradient(parent, color, rotation, transparency)
	return create("UIGradient", {
		Color = color,
		Rotation = rotation or 0,
		Transparency = transparency or NumberSequence.new(0),
		Parent = parent,
	})
end

local function play(instance, duration, goal, style, direction, delay)
	local animation = TweenService:Create(instance, TweenInfo.new(
		duration * MOTION,
		style or Enum.EasingStyle.Quart,
		direction or Enum.EasingDirection.Out,
		0,
		false,
		delay or 0
	), goal)

	animation:Play()
	return animation
end

local function loop(instance, duration, goal, style, direction, delay)
	local animation = TweenService:Create(instance, TweenInfo.new(
		duration,
		style or Enum.EasingStyle.Linear,
		direction or Enum.EasingDirection.InOut,
		-1,
		false,
		delay or 0
	), goal)

	animation:Play()
	return animation
end

-- ======================================================================
-- Where does the GUI live?
-- ======================================================================

-- Normal case: this script sits inside the AICookingGui ScreenGui that
-- Rojo placed in StarterGui, so its clone is already in PlayerGui.
-- The fallback keeps the script working even if it is pasted somewhere
-- else in the game.
local function resolveScreenGui()
	local parent = script.Parent

	if parent and parent:IsA("ScreenGui") then
		return parent
	end

	local existing = playerGui:FindFirstChild("AICookingGui")
	if existing then
		if existing:IsA("ScreenGui") then
			return existing
		end
		existing:Destroy()
	end

	return create("ScreenGui", { Name = "AICookingGui", Parent = playerGui })
end

local screenGui = resolveScreenGui()

screenGui.Name = "AICookingGui"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.DisplayOrder = 50
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Enabled = true

-- Clean up the visuals from an earlier run, if any.
local previousRoot = screenGui:FindFirstChild("Root")
if previousRoot and previousRoot:IsA("GuiObject") then
	previousRoot:Destroy()
end

-- ======================================================================
-- Build the interface
-- ======================================================================

local root = create("Frame", {
	Name = "Root",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = screenGui,
})

-- Soft dark scrim so the card pops against any scene.
local scrim = create("Frame", {
	Name = "Scrim",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = PALETTE.scrim,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = root,
})

-- The card itself. Anchored in the centre; scaled and moved for the intro.
local card = create("Frame", {
	Name = "Card",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(CARD_MAX_WIDTH, CARD_HEIGHT),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = root,
})
create("UICorner", { CornerRadius = UDim.new(0, 24), Parent = card })
local cardScale = create("UIScale", { Scale = 1, Parent = card })

-- Faint warm halo around the card.
local glow = create("UIStroke", {
	Thickness = 3,
	Color = PALETTE.accentCoral,
	Transparency = 1,
	Parent = card,
})

-- Gradient border: a bright frame, masked by a slightly smaller surface.
local border = create("Frame", {
	Name = "Border",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = card,
})
create("UICorner", { CornerRadius = UDim.new(0, 24), Parent = border })
addGradient(border, ColorSequence.new({
	ColorSequenceKeypoint.new(0, PALETTE.accentWarm),
	ColorSequenceKeypoint.new(0.5, PALETTE.accentCoral),
	ColorSequenceKeypoint.new(1, PALETTE.accentViolet),
}), 25)

local surface = create("Frame", {
	Name = "Surface",
	Position = UDim2.fromOffset(1.4, 1.4),
	Size = UDim2.new(1, -2.8, 1, -2.8),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ClipsDescendants = true,
	Parent = border,
})
create("UICorner", { CornerRadius = UDim.new(0, 23), Parent = surface })
addGradient(surface, ColorSequence.new({
	ColorSequenceKeypoint.new(0, PALETTE.surfaceStart),
	ColorSequenceKeypoint.new(1, PALETTE.surfaceEnd),
}), 115)

-- Warm light beam that sweeps across the glass.
local sheen = create("Frame", {
	Name = "Sheen",
	Size = UDim2.new(0, 90, 2, 0),
	Position = UDim2.new(-0.62, 0, -0.5, 0),
	Rotation = 18,
	BackgroundColor3 = Color3.fromRGB(255, 214, 170),
	BackgroundTransparency = 0.86,
	BorderSizePixel = 0,
	Parent = surface,
})
addGradient(sheen, ColorSequence.new(Color3.new(1, 1, 1)), 0, NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.5, 0.3),
	NumberSequenceKeypoint.new(1, 1),
}))

local content = create("Frame", {
	Name = "Content",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = surface,
})

-- ---------------------------------------------------------------------
-- AI orb (pulses, ripples, spinning gradient)
-- ---------------------------------------------------------------------

local orb = create("Frame", {
	Name = "Orb",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, CARD_PADDING, 0.5, 0),
	Size = UDim2.fromOffset(ORB_SIZE, ORB_SIZE),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = content,
})
create("UIScale", { Scale = 1, Parent = orb })

local function makeRing(strokeTransparency)
	local ring = create("Frame", {
		Name = "Ring",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Parent = orb,
	})
	create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = ring })

	local stroke = create("UIStroke", {
		Thickness = 2,
		Color = PALETTE.accentCoral,
		Transparency = strokeTransparency,
		Parent = ring,
	})

	return ring, stroke
end

local ringA, ringAStroke = makeRing(1)
local ringB, ringBStroke = makeRing(1)

local circle = create("Frame", {
	Name = "Circle",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = orb,
})
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = circle })
local orbGradient = addGradient(circle, ColorSequence.new({
	ColorSequenceKeypoint.new(0, PALETTE.accentWarm),
	ColorSequenceKeypoint.new(0.55, PALETTE.accentCoral),
	ColorSequenceKeypoint.new(1, PALETTE.accentViolet),
}), 30)

-- Glossy highlight, like light hitting a glass bead.
local gloss = create("Frame", {
	Name = "Gloss",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.36, 0.28),
	Size = UDim2.fromScale(0.34, 0.34),
	BackgroundColor3 = Color3.fromRGB(255, 252, 248),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = circle,
})
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = gloss })

-- ---------------------------------------------------------------------
-- Text column
-- ---------------------------------------------------------------------

local column = create("Frame", {
	Name = "Text",
	Position = UDim2.new(0, CARD_PADDING + ORB_SIZE + ORB_GAP, 0, CARD_PADDING),
	Size = UDim2.new(1, -(CARD_PADDING * 2 + ORB_SIZE + ORB_GAP), 1, -(CARD_PADDING * 2)),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = content,
})
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Vertical,
	HorizontalAlignment = Enum.HorizontalAlignment.Left,
	VerticalAlignment = Enum.VerticalAlignment.Center,
	SortOrder = Enum.SortOrder.LayoutOrder,
	Padding = UDim.new(0, 9),
	Parent = column,
})

local title = create("TextLabel", {
	Name = "Title",
	LayoutOrder = 1,
	Size = UDim2.new(1, 0, 0, 32),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	FontFace = Font.fromEnum(Enum.Font.GothamBold),
	Text = CONFIG.title,
	TextColor3 = PALETTE.textPrimary,
	TextSize = 26,
	TextScaled = true,
	TextTransparency = 1,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Center,
	Parent = column,
})
create("UITextSizeConstraint", { MaxTextSize = 26, MinTextSize = 13, Parent = title })
addGradient(title, ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
	ColorSequenceKeypoint.new(1, PALETTE.textWarm),
}), 0)

local status = create("TextLabel", {
	Name = "Status",
	LayoutOrder = 2,
	Size = UDim2.new(1, 0, 0, 16),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	FontFace = Font.fromEnum(Enum.Font.GothamMedium),
	Text = CONFIG.statuses[1],
	TextColor3 = PALETTE.textMuted,
	TextSize = 14,
	TextScaled = true,
	TextTransparency = 1,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextYAlignment = Enum.TextYAlignment.Center,
	Parent = column,
})
create("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 10, Parent = status })

-- Indeterminate progress rail.
local track = create("Frame", {
	Name = "Track",
	LayoutOrder = 3,
	Size = UDim2.new(1, 0, 0, 5),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	ClipsDescendants = true,
	Parent = column,
})
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = track })

local fill = create("Frame", {
	Name = "Fill",
	Position = UDim2.fromScale(-0.34, 0),
	Size = UDim2.fromScale(0.34, 1),
	BackgroundColor3 = Color3.new(1, 1, 1),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Parent = track,
})
create("UICorner", { CornerRadius = UDim.new(1, 0), Parent = fill })
addGradient(fill, ColorSequence.new({
	ColorSequenceKeypoint.new(0, PALETTE.accentWarm),
	ColorSequenceKeypoint.new(1, PALETTE.accentCoral),
}), 0, NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.2, 0.15),
	NumberSequenceKeypoint.new(0.8, 0.15),
	NumberSequenceKeypoint.new(1, 1),
}))

local hint = create("TextLabel", {
	Name = "Hint",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 1, 12),
	Size = UDim2.new(1, 0, 0, 16),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	FontFace = Font.fromEnum(Enum.Font.GothamMedium),
	Text = CONFIG.hint,
	TextColor3 = PALETTE.textMuted,
	TextSize = 12,
	TextTransparency = 1,
	Visible = UserInputService.KeyboardEnabled,
	Parent = card,
})
addGradient(hint, ColorSequence.new({
	ColorSequenceKeypoint.new(0, PALETTE.textMuted),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(120, 128, 156)),
}), 0)

-- ======================================================================
-- Responsive width
-- ======================================================================

local function updateWidth()
	local camera = workspace.CurrentCamera
	local viewportWidth = 1280
	if camera then
		viewportWidth = camera.ViewportSize.X
	end

	local width = math.clamp(viewportWidth - 48, CARD_MIN_WIDTH, CARD_MAX_WIDTH)
	card.Size = UDim2.fromOffset(width, CARD_HEIGHT)
end

updateWidth()

local function watchCamera()
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateWidth)
	end
end

watchCamera()
workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)

-- ======================================================================
-- Ambient animation
-- ======================================================================

local function animateRing(ring, stroke, delay)
	local ringScale = create("UIScale", { Scale = 1, Parent = ring })

	TweenService:Create(ringScale, TweenInfo.new(
		2.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, -1, false, delay
	), { Scale = 2.1 }):Play()

	TweenService:Create(stroke, TweenInfo.new(
		2.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, -1, false, delay
	), { Transparency = 1 }):Play()
end

local isVisible = true

local function startAmbient()
	-- Breathing orb.
	TweenService:Create(
		orb:FindFirstChildOfClass("UIScale"),
		TweenInfo.new(1.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Scale = 1.06 }
	):Play()

	-- Ripples are large sweeping motion, so they only run when motion is allowed.
	if not reducedMotion then
		animateRing(ringA, ringAStroke, 0)
		animateRing(ringB, ringBStroke, 1.2)
	end

	-- Slowly spinning gradient inside the orb.
	TweenService:Create(
		orbGradient,
		TweenInfo.new(7, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
		{ Rotation = 390 }
	):Play()

	-- The card's halo breathes along with the orb.
	TweenService:Create(
		glow,
		TweenInfo.new(3.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Transparency = 0.55 }
	):Play()

	-- Sliding progress bar (indeterminate loader).
	task.spawn(function()
		while screenGui.Parent do
			fill.Position = UDim2.fromScale(-0.34, 0)
			play(fill, 2, { Position = UDim2.fromScale(1, 0) },
				Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
			task.wait(2.35)
		end
	end)

	-- Rotating status text.
	if #CONFIG.statuses > 1 then
		task.spawn(function()
			local index = 1
			while screenGui.Parent do
				task.wait(2.9)
				play(status, 0.25, { TextTransparency = 1 })
				task.wait(0.28)
				index = index % #CONFIG.statuses + 1
				status.Text = CONFIG.statuses[index]
				play(status, 0.35, { TextTransparency = 0 })
			end
		end)
	end

	-- Big sweeping effects are skipped for players who reduce motion.
	if not reducedMotion then
		task.spawn(function()
			while screenGui.Parent do
				sheen.Position = UDim2.new(-0.62, 0, -0.5, 0)
				play(sheen, 1.1, { Position = UDim2.new(1.45, 0, -0.5, 0) },
					Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
				task.wait(3.4)
			end
		end)
	end
end

-- ======================================================================
-- Intro: fade + pop + rise
-- ======================================================================

local function hideCard()
	if not isVisible then return end
	isVisible = false

	play(card, 0.3, { Position = UDim2.new(0.5, 0, 0.5, 16) },
		Enum.EasingStyle.Back, Enum.EasingDirection.In)
	play(cardScale, 0.3, { Scale = 0.92 })
	play(hint, 0.2, { TextTransparency = 1 })
	play(scrim, 0.3, { BackgroundTransparency = 1 })

	task.delay(0.34 * MOTION, function()
		if not isVisible then
			screenGui.Enabled = false
		end
	end)
end

local function showCard()
	if isVisible then return end
	isVisible = true

	screenGui.Enabled = true
	cardScale.Scale = 0.92
	card.Position = UDim2.new(0.5, 0, 0.5, 16)

	play(card, 0.45, { Position = UDim2.fromScale(0.5, 0.5) }, Enum.EasingStyle.Quart)
	play(cardScale, 0.45, { Scale = 1 }, Enum.EasingStyle.Back)
	play(scrim, 0.35, { BackgroundTransparency = SCRIM_REST })
	play(hint, 0.3, { TextTransparency = 0.55 })
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end

	if input.KeyCode == Enum.KeyCode.H then
		if isVisible then
			hideCard()
		else
			showCard()
		end
	end
end)

if CONFIG.autoHideAfter > 0 then
	task.delay(CONFIG.autoHideAfter, hideCard)
end

-- Start from the "hidden" state, then animate in.
cardScale.Scale = 0.9
card.Position = UDim2.new(0.5, 0, 0.5, 20)

task.spawn(function()
	play(scrim, 0.6, { BackgroundTransparency = SCRIM_REST }, Enum.EasingStyle.Quad)
	play(card, 0.75, { Position = UDim2.fromScale(0.5, 0.5) }, Enum.EasingStyle.Quart)
	play(cardScale, 0.75, { Scale = 1 }, Enum.EasingStyle.Back)

	task.wait(0.2 * MOTION)
	play(glow, 0.6, { Transparency = 0.9 }, Enum.EasingStyle.Quad)
	play(border, 0.5, { BackgroundTransparency = 0 }, Enum.EasingStyle.Quad)
	play(surface, 0.5, { BackgroundTransparency = 0 }, Enum.EasingStyle.Quad)

	task.wait(0.15 * MOTION)
	play(circle, 0.55, { BackgroundTransparency = 0 }, Enum.EasingStyle.Quad)
	play(gloss, 0.55, { BackgroundTransparency = 0.55 }, Enum.EasingStyle.Quad)
	play(ringAStroke, 0.55, { Transparency = 0.45 }, Enum.EasingStyle.Quad)
	play(ringBStroke, 0.55, { Transparency = 0.6 }, Enum.EasingStyle.Quad)

	task.wait(0.1 * MOTION)
	play(title, 0.5, { TextTransparency = 0 }, Enum.EasingStyle.Quad)

	task.wait(0.12 * MOTION)
	play(status, 0.45, { TextTransparency = 0 }, Enum.EasingStyle.Quad)

	task.wait(0.1 * MOTION)
	play(track, 0.4, { BackgroundTransparency = 0.88 }, Enum.EasingStyle.Quad)
	play(fill, 0.4, { BackgroundTransparency = 0 }, Enum.EasingStyle.Quad)

	task.wait(0.3 * MOTION)
	play(hint, 0.5, { TextTransparency = 0.55 }, Enum.EasingStyle.Quad)

	startAmbient()
end)
