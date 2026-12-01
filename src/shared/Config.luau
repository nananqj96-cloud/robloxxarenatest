--!strict
--[[
	Config
	======
	Every tweakable number, colour and asset id in the blue-jelly knife lives
	here. The client (viewmodel, effects, sound) and the server (damage,
	reach, cooldown) both read from this one module, so they can never drift
	apart.

	Rojo: ReplicatedStorage/Shared/Config.lua -> ModuleScript "Config"
]]

local Config = {}

-- ==========================================================================
-- COLOURS  (blue jelly palette)
-- ==========================================================================

Config.Colors = {
	-- Outer jelly blade: bright translucent blue.
	bladeOuter = Color3.fromRGB(80, 170, 255),
	-- Inner neon core that glows through the jelly.
	bladeCore = Color3.fromRGB(150, 220, 255),
	-- Bubble/sparkle flecks suspended in the jelly.
	bladeSpeck = Color3.fromRGB(225, 245, 255),
	-- Guard ring where the blade meets the handle.
	guard = Color3.fromRGB(120, 200, 255),
	-- Handle body: deep navy.
	handle = Color3.fromRGB(24, 42, 78),
	-- Light-blue accent rings on the handle.
	handleAccent = Color3.fromRGB(130, 205, 255),
	-- Trail gradient: opaque light blue -> transparent.
	trail = Color3.fromRGB(160, 225, 255),
	-- Jelly droplets and splat particles.
	droplet = Color3.fromRGB(105, 190, 255),
	-- Idle bubbles floating off the blade.
	bubble = Color3.fromRGB(190, 235, 255),
	-- Screen tint used by the attack pulse.
	screenPulse = Color3.fromRGB(70, 140, 255),
}

-- ==========================================================================
-- BLADE PROPERTIES
-- ==========================================================================

Config.Blade = {
	-- Outer jelly shell opacity. Lower = more see-through.
	Transparency = 0.32,
	-- Inner neon core opacity.
	CoreTransparency = 0.5,
	-- Glass gives the wet jelly sheen.
	Material = Enum.Material.Glass,
	CoreMaterial = Enum.Material.Neon,
	Reflectance = 0.35,
	-- Size of the jelly blade in studs (width, height/depth, length).
	Size = Vector3.new(0.16, 0.62, 2.15),
	-- How rounded the jelly reads (corner radius on a rounded box).
	CornerRadius = 0.22,
	-- PointLight settings on the blade.
	Light = {
		Enabled = true,
		Brightness = 1.6,
		Range = 9,
		Color = Color3.fromRGB(120, 195, 255),
	},
	-- Number of bubble flecks suspended inside the blade.
	SpeckCount = 7,
}

-- ==========================================================================
-- VIEWMODEL  (first person only)
-- ==========================================================================

Config.Viewmodel = {
	-- Camera-space resting position (studs): bottom-right of the screen.
	Offset = Vector3.new(0.62, -0.62, -1.15),
	-- Resting rotation in degrees.
	Rotation = Vector3.new(-8, -14, 6),
	-- Spring stiffness/damping for the sway following the camera.
	Sway = {
		Stiffness = 90,
		Damping = 12,
		-- How much camera rotation (radians) turns into viewmodel offset.
		RotationInfluence = Vector3.new(0.045, 0.055, 0.02),
		MaxOffset = 0.16,
	},
	-- Positional spring that lags behind the camera when you move.
	PositionSway = {
		Stiffness = 55,
		Damping = 10,
		Influence = 0.012,
	},
	-- Walk bob.
	Bob = {
		IdleAmplitude = 0.012,
		WalkAmplitude = 0.045,
		SprintAmplitude = 0.075,
		Frequency = 9.5,
	},
	-- Strafe tilt (roll) in degrees.
	Strafe = {
		MaxTilt = 7,
		Influence = 0.35,
	},
	-- Idle floating wobble of the whole viewmodel.
	Idle = {
		FloatAmplitude = 0.016,
		FloatSpeed = 1.35,
		WobbleDegrees = 1.6,
	},
	-- Jelly jiggle of the blade itself (the squish).
	Jelly = {
		SquashOnSwing = 0.72, -- multiplied on attack impact
		Stiffness = 140,
		Damping = 7,
		IdleWiggle = 0.035,
	},
	-- How close to the camera before the knife hides (first person check).
	FirstPersonHideDistance = 1.2,
	-- FOV: the fixed field of view the viewmodel assumes.
	BaseFOV = 70,
	-- FOV kick on attack (degrees).
	AttackFOVKick = 4,
}

-- ==========================================================================
-- ANIMATION TIMING  (seconds)
-- ==========================================================================

Config.Animations = {
	Equip = {
		Duration = 0.55,
		PopScale = 0.4, -- starts small, springs past 1
	},
	Idle = {
		Speed = 1,
	},
	-- Alternate combo: 1 = horizontal slash, 2 = diagonal slash.
	Attacks = {
		{
			Name = "SlashHorizontal",
			Anticipation = 0.14,
			Strike = 0.09,
			Recovery = 0.26,
			WindupRotation = Vector3.new(18, -55, -28),
			StrikeRotation = Vector3.new(-6, 62, 34),
			Squash = 0.62,
			Damage = 18,
		},
		{
			Name = "SlashDiagonal",
			Anticipation = 0.11,
			Strike = 0.08,
			Recovery = 0.3,
			WindupRotation = Vector3.new(-34, 40, 26),
			StrikeRotation = Vector3.new(30, -58, -40),
			Squash = 0.58,
			Damage = 22,
		},
	},
	-- Duration of the combo window after a swing.
	ComboWindow = 0.85,
	-- Small delay before the blade can swing again.
	Cooldown = 0.34,
	-- Inspect (F key).
	Inspect = {
		Duration = 1.5,
		Key = Enum.KeyCode.F,
	},
}

-- ==========================================================================
-- GAMEPLAY  (server-authoritative)
-- ==========================================================================

Config.Gameplay = {
	-- Damage is per attack entry above; this multiplies it.
	DamageMultiplier = 1,
	-- How far the server lets a hit land (studs) from the attacker.
	Reach = 9,
	-- Radius of the hit box sweep on the server.
	HitRadius = 2.6,
	-- Server-side minimum time between accepted attacks (anti-spam).
	MinAttackInterval = 0.28,
	-- Max distance a client can claim a hit from (anti-exploit).
	MaxClientHitDistance = 14,
	-- Ignore characters in these teams / groups, e.g. same-team friendly fire.
	FriendlyFire = false,
	-- If true, hitting a player's character is allowed (testing).
	AllowPlayerTargets = true,
	-- Hand every player a JellyKnife Tool on spawn. Set to false if your own
	-- inventory system grants the knife instead.
	GiveStarterKnife = true,
	-- How long a swing's hit window stays open for the server.
	HitWindow = 0.35,
}

-- ==========================================================================
-- TRAIL / EFFECTS
-- ==========================================================================

Config.Effects = {
	Trail = {
		Enabled = true,
		Lifetime = 0.22,
		MinLength = 0.06,
		LightEmission = 0.65,
		Texture = "rbxasset://textures/particles/sparkles_main.dds",
	},
	-- Jelly droplets shed during a slash.
	Droplets = {
		Count = 14,
		Speed = NumberRange.new(6, 13),
		Lifetime = NumberRange.new(0.3, 0.6),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(1, 0),
		}),
	},
	-- Impact splat on a landed hit.
	Impact = {
		Count = 22,
		Speed = NumberRange.new(8, 18),
		Lifetime = NumberRange.new(0.25, 0.5),
		FlashBrightness = 3,
		FlashDuration = 0.12,
		CameraShake = {
			Intensity = 0.35,
			Duration = 0.18,
			Frequency = 26,
		},
	},
	-- Ambient bubbles while the knife is out.
	AmbientBubbles = {
		Enabled = true,
		Rate = 4, -- bubbles per second
		Speed = NumberRange.new(0.4, 1.1),
		Lifetime = NumberRange.new(1.2, 2.4),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.12),
			NumberSequenceKeypoint.new(0.7, 0.2),
			NumberSequenceKeypoint.new(1, 0),
		}),
	},
	-- Screen pulse on attack.
	ScreenPulse = {
		Enabled = true,
		Saturation = 0.18,
		Contrast = 0.06,
		Brightness = 0.03,
		TintColor = Color3.fromRGB(150, 205, 255),
		FadeIn = 0.05,
		FadeOut = 0.22,
	},
}

-- ==========================================================================
-- SOUND  (placeholder ids - swap these for your own)
-- ==========================================================================

Config.Sound = {
	-- These are stock Roblox asset ids used as placeholders.
	-- Replace with your uploaded ids. Marked clearly on purpose.
	Equip = "rbxassetid://187659689", -- placeholder: soft pop
	Swing = "rbxassetid://12221967", -- placeholder: whoosh
	Hit = "rbxassetid://12221971", -- placeholder: impact
	Squish = "rbxassetid://6645329394", -- placeholder: squishy idle
	Volume = 0.55,
	PitchVariation = 0.12, -- +/- random pitch
	IdleSquishInterval = 3.5, -- seconds between idle squishes
	RollOffMaxDistance = 60,
}

-- ==========================================================================
-- INPUT
-- ==========================================================================

Config.Input = {
	AttackButton = Enum.UserInputType.MouseButton1,
	ToggleViewmodel = Enum.KeyCode.V, -- optional: hide/show the knife
}

return Config
