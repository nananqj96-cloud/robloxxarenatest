--!strict
--[[
	Config
	======
	EVERY tweakable value for the combat system lives here, so you never have
	to hunt through the code to change how something feels.

	Rojo: ReplicatedStorage/Shared/Config.lua -> ModuleScript "Config"

	Sections
	  1.  Colours & fonts
	  2.  Hotbar / GUI
	  3.  Combo & combat tuning
	  4.  Moves (damage, timings, hitboxes)
	  5.  Finisher
	  6.  Crater
	  7.  Dummy NPC
	  8.  Camera
	  9.  VFX
	  10. Debug
]]

local Config = {}

-- ==========================================================================
-- 1. COLOURS & FONTS
-- ==========================================================================

Config.Theme = {
	-- JJS-ish anime palette: near-black panel with a violet/blue tint.
	panel = Color3.fromRGB(14, 12, 22),
	panelEnd = Color3.fromRGB(24, 18, 40),
	slot = Color3.fromRGB(22, 20, 33),
	slotHover = Color3.fromRGB(38, 33, 58),
	slotLocked = Color3.fromRGB(12, 11, 18),

	outline = Color3.fromRGB(122, 110, 255),
	outlineBright = Color3.fromRGB(180, 172, 255),
	outlineLocked = Color3.fromRGB(58, 55, 78),

	-- Accent colours per move, used by the GUI, VFX and trails.
	punch = Color3.fromRGB(240, 244, 255), -- white
	heavy = Color3.fromRGB(160, 120, 255), -- purple/blue
	uppercut = Color3.fromRGB(255, 196, 84), -- yellow/orange
	finisher = Color3.fromRGB(255, 58, 58), -- red

	text = Color3.fromRGB(245, 245, 255),
	textDim = Color3.fromRGB(150, 148, 175),

	-- Combo counter ramp as the combo grows.
	comboRamp = {
		{ at = 0, color = Color3.fromRGB(255, 255, 255) },
		{ at = 4, color = Color3.fromRGB(255, 236, 120) },
		{ at = 8, color = Color3.fromRGB(255, 160, 60) },
		{ at = 12, color = Color3.fromRGB(255, 70, 70) },
	},

	font = Enum.Font.GothamBlack,
	fontAlt = Enum.Font.GothamBold,
}

-- ==========================================================================
-- 2. HOTBAR / GUI
-- ==========================================================================

Config.Gui = {
	-- Master switch. Set false to keep Roblox's default backpack instead.
	Enabled = true,
	DisableDefaultBackpack = true,

	Hotbar = {
		-- Slot size in pixels (desktop).
		SlotSize = Vector2.new(118, 118),
		SlotPadding = 8,
		CornerRadius = UDim.new(0, 14),
		OutlineThickness = 2,
		OutlineTransparency = 0.25,

		BottomOffset = 26,
		-- Scale applied on phones so the hotbar does not cover the jump button.
		MobileScale = 0.82,
		-- How far above the very bottom the hotbar sits on touch devices.
		MobileBottomOffset = 96,

		-- Hover / selection spring.
		HoverScale = 1.08,
		SpringStiffness = 140,
		SpringDamping = 14,

		-- Name label only appears on hover / selection.
		ShowNameAlways = false,
	},

	Combo = {
		-- Right-hand combo counter.
		AnchorX = 1,
		OffsetFromRight = 34,
		OffsetFromCenter = 40,
		NumberSize = 84,
		HitLabelSize = 20,

		-- Pop animation on each hit.
		PopScale = 1.35,
		PopStiffness = 260,
		PopDamping = 16,
	},

	Finisher = {
		-- "FINISHER READY" text under the combo counter.
		ReadyText = "FINISHER READY",
		LockedHint = "Finish a combo",
		PulseSpeed = 4,
		-- Vignette strength when ready.
		VignetteTransparency = 0.55,
	},
}

-- ==========================================================================
-- 3. COMBO & COMBAT TUNING
-- ==========================================================================

Config.Combat = {
	-- Seconds you have to press again to continue the chain.
	ComboWindow = 0.9,
	-- Seconds before the combo counter decays back to zero.
	-- (config.Combat.ComboDecay) after the last hit lands.
	ComboDecay = 2.2,

	-- Movement damping while attacking (0 = frozen, 1 = full speed).
	AttackMoveSpeedMultiplier = 0.25,

	-- How far in front of the attacker a hitbox is placed.
	HitboxForwardOffset = 3,

	-- Aim assist: snap toward a nearby enemy when starting an attack.
	AimAssist = {
		Enabled = true,
		Range = 16,
		-- Max angle in degrees between where you look and a valid target.
		ConeDegrees = 55,
		-- How strongly the character turns toward the target (0-1).
		TurnStrength = 0.85,
	},

	-- Lunge step forward on each attack.
	Lunge = {
		Enabled = true,
		-- Studs per second applied at the start of a swing.
		Speed = 26,
		Duration = 0.14,
	},

	-- Server-side rate limit, per player.
	MinAttackInterval = 0.12,
	-- Max server-accepted attack requests per second (anti-spam).
	MaxRequestsPerSecond = 20,
}

-- ==========================================================================
-- 4. MOVES
-- ==========================================================================
-- Every move is described declaratively; the animation engine, hitbox and
-- VFX all read these numbers.

Config.Moves = {
	-- ---- M1: 4 hit punch chain ------------------------------------------
	Punch = {
		Id = "Punch",
		Name = "Punch",
		Keybind = Enum.KeyCode.One,
		SlotIndex = 1,
		Icon = "P",

		Cooldown = 0.34,
		Damage = { 6, 7, 8, 16 },
		Knockback = { 4, 4, 5, 26 },
		-- Hitbox (studs) in front of the character.
		HitboxSize = Vector3.new(6, 6, 7),
		Range = 9,
		-- Hit stop in seconds; grows along the chain.
		HitStop = { 0.05, 0.055, 0.065, 0.09 },
		ShakeIntensity = { 0.4, 0.45, 0.6, 1.4 },
		ShakeDuration = 0.16,
		UnlocksFinisher = true,
		IsComboMove = true,
	},

	Heavy = {
		Id = "Heavy",
		Name = "Heavy Punch",
		Keybind = Enum.KeyCode.Two,
		SlotIndex = 2,
		Icon = "H",

		Cooldown = 2.4,
		Damage = 24,
		Knockback = 40,
		HitboxSize = Vector3.new(7, 7, 8),
		Range = 10,
		HitStop = 0.1,
		ShakeIntensity = 1.8,
		ShakeDuration = 0.32,
		ChargeTime = 0.45,
		UnlocksFinisher = false,
	},

	Uppercut = {
		Id = "Uppercut",
		Name = "Uppercut",
		Keybind = Enum.KeyCode.Three,
		SlotIndex = 3,
		Icon = "U",

		Cooldown = 1.6,
		Damage = 16,
		Knockback = 12,
		-- Vertical launch applied to the target's LinearVelocity.
		LaunchVelocity = 42,
		-- The attacker hops slightly.
		SelfHopVelocity = 18,
		HitboxSize = Vector3.new(6, 8, 6),
		Range = 9,
		HitStop = 0.08,
		ShakeIntensity = 1.1,
		ShakeDuration = 0.24,
		UnlocksFinisher = false,
	},

	Dash = {
		Id = "Dash",
		Name = "Dash",
		Keybind = Enum.KeyCode.Q,
		SlotIndex = 4,
		Icon = "D",

		Cooldown = 1.8,
		Speed = 78,
		Duration = 0.18,
		-- Fading afterimages left behind.
		AfterimageCount = 5,
		HitboxSize = Vector3.zero, -- not an attack
	},

	Block = {
		Id = "Block",
		Name = "Block",
		Keybind = Enum.KeyCode.F,
		SlotIndex = 5,
		Icon = "B",

		-- Damage multiplier while blocking (0.25 = 75% reduction).
		DamageMultiplier = 0.25,
		KnockbackMultiplier = 0.3,
		-- Cannot block while this many seconds into an attack.
		MinGuardTime = 0,
	},
}

-- ==========================================================================
-- 5. FINISHER
-- ==========================================================================

Config.Finisher = {
	-- Number of connected M1 hits in one chain needed to unlock.
	UnlockCombo = 4,
	-- Cooldown before the finisher can be used again.
	Cooldown = 1.0,

	-- Target must be within this distance and in front of the player.
	Range = 26,
	ConeDegrees = 70,

	-- ---- sequence timings (seconds) --------------------------------------
	Times = {
		TurnToTarget = 0.35,
		EyeFlash = 0.9,
		Crouch = 0.35,
		Launch = 0.1,
		-- How long the high jump arc takes to reach the peak.
		Ascend = 0.85,
		Dive = 0.32,
		ImpactHold = 0.14, -- hit stop
		Recovery = 0.8,
	},

	-- ---- high jump -------------------------------------------------------
	JumpHeight = 150, -- studs above the target
	-- Time scale during the cinematic (1 = normal). 0.55 = slight slow-mo.
	TimeScale = 0.55,

	-- ---- eyes ------------------------------------------------------------
	EyeColor = Color3.fromRGB(255, 255, 255),
	EyeFlashColor = Color3.fromRGB(255, 60, 60),
	EyeSize = Vector3.new(0.42, 0.22, 0.12),

	-- ---- impact ----------------------------------------------------------
	Damage = 85,
	Knockback = 30,
	HitStop = 0.14,
	ShakeIntensity = 4.5,
	ShakeDuration = 0.7,
	FovPunch = 18,
	BlurAmount = 24,

	-- ---- camera ----------------------------------------------------------
	Camera = {
		StartDistance = 18,
		StartHeight = 6,
		CloseUpDistance = 5,
		PeakDistance = 40,
		ImpactDistance = 12,
		SpringStiffness = 60,
		SpringDamping = 11,
		-- Where to look, offset from the target's HumanoidRootPart.
		LookOffset = Vector3.new(0, 2, 0),
	},

	-- The finisher is allowed to one-shot normal NPCs but the combo dummy
	-- only shows the reaction (see Config.Dummy.NeverDie).
	AllowPlayerTargets = true,
}

-- ==========================================================================
-- 6. CRATER
-- ==========================================================================

Config.Crater = {
	Enabled = true,
	-- Seconds a crater lasts before it fades away.
	Lifetime = 40,
	-- Hard cap; the oldest crater is removed when exceeded.
	MaxCraters = 10,

	Radius = 16,
	Depth = 2.4,
	-- Number of rock chunks scattered around the rim.
	RockCount = 18,
	-- Number of radiating crack parts.
	CrackCount = 12,
	-- Fade-out duration at the end of its life.
	FadeTime = 1.6,

	Colors = {
		rock = Color3.fromRGB(58, 56, 62),
		rockDark = Color3.fromRGB(34, 33, 38),
		depression = Color3.fromRGB(18, 17, 21),
		crack = Color3.fromRGB(12, 11, 14),
		glow = Color3.fromRGB(255, 120, 60),
	},
}

-- ==========================================================================
-- 7. DUMMY NPC
-- ==========================================================================

Config.Dummy = {
	Enabled = true,
	-- Where the main dummy spawns (studs).
	SpawnPosition = Vector3.new(0, 6, -22),
	-- Extra dummies relative to the main one.
	ExtraSpawns = {
		Vector3.new(16, 6, -22),
	},
	-- How far the dummy can be knocked back before springing home.
	MaxKnockbackDistance = 6,
	-- Spring used to return the dummy to its spawn.
	ReturnStiffness = 45,
	ReturnDamping = 9,

	NeverDie = true,
	-- If true the dummy never moves at all (no knockback).
	Anchored = false,
	-- Randomly blocks, to test block interactions later.
	Blocks = false,
	BlockChance = 0.25,

	-- Seconds without being hit before the combo stats reset.
	ResetTime = 4,

	NameTag = {
		Text = "COMBO DUMMY",
		Height = 4.2,
	},

	Colors = {
		body = Color3.fromRGB(255, 140, 40),
		limb = Color3.fromRGB(240, 240, 240),
		head = Color3.fromRGB(255, 190, 120),
	},

	-- Floating damage numbers.
	DamageNumbers = {
		Enabled = true,
		Lifetime = 0.9,
		RiseStuds = 3.5,
		BaseSize = 26,
		-- Extra size per point of damage, capped.
		SizePerDamage = 0.9,
		MaxSize = 64,
	},
}

-- ==========================================================================
-- 8. CAMERA
-- ==========================================================================

Config.Camera = {
	-- Base shake multiplier applied to every hit.
	ShakeMultiplier = 1,
	-- FOV added per hit, scaled by move strength.
	FovPunch = 6,
	FovReturnTime = 0.35,
	-- Field of view used while the finisher cinematic runs.
	CinematicFov = 78,

	-- ---- toggles ---------------------------------------------------------
	ShakeEnabled = true,
	FovPunchEnabled = true,

	-- ---- shake tuning ----------------------------------------------------
	-- How fast the shake noise moves. Higher = more jittery.
	ShakeFrequency = 26,
	-- Hard cap so a bug can never make the screen unusable.
	MaxShakeIntensity = 8,

	-- ---- finisher camera -------------------------------------------------
	-- How far behind the fight the cinematic camera sits.
	FinisherCameraDistance = 22,
	-- How high above the midpoint it sits.
	FinisherCameraHeight = 14,
	-- Close-up distance for the eye-flash beat.
	FinisherCloseUpDistance = 9,
	-- How far back it pulls for the jump.
	FinisherWideDistance = 46,
	FinisherWideHeight = 26,
	-- Spring stiffness/damping for cinematic camera moves.
	SpringStiffness = 55,
	SpringDamping = 11,

	-- ---- optional shift lock --------------------------------------------
	-- Off by default. When true, the character faces the camera direction.
	ShiftLock = false,
	ShiftLockSensitivity = 1,
}

-- ==========================================================================
-- 9. VFX
-- ==========================================================================

Config.VFX = {
	-- Object pooling: how many of each effect instance to pre-create.
	PoolSize = 40,

	Swing = {
		TrailLifetime = 0.14,
		ArcColor = Color3.fromRGB(220, 235, 255),
		ArcTransparency = 0.15,
	},

	Hit = {
		FlashSize = 3.2,
		FlashDuration = 0.14,
		SparkCount = 16,
		StarCount = 6,
		RingDuration = 0.4,
		RingMaxScale = 5,
		DebrisCount = 8,
	},

	-- Impact colour per move.
	Colors = {
		Punch = Color3.fromRGB(240, 244, 255),
		Heavy = Color3.fromRGB(170, 120, 255),
		Uppercut = Color3.fromRGB(255, 190, 80),
		Finisher = Color3.fromRGB(255, 70, 70),
	},

	Screen = {
		-- ColorCorrection flash on strong hits.
		FlashColor = Color3.fromRGB(255, 255, 255),
		FlashBrightness = 0.35,
		FlashDuration = 0.12,
		BlurSize = 18,
		-- Slow motion applied locally on big hits (time scale on the
		-- client animation + VFX only, never the server).
		SlowMotionScale = 0.45,
		SlowMotionTime = 0.12,
	},
}

-- ==========================================================================
-- 10. DEBUG
-- ==========================================================================

Config.Debug = {
	-- Show translucent red boxes where hitboxes are.
	Hitboxes = false,
	-- Print state transitions of the combat state machine.
	States = false,
	-- Print every server-validated hit.
	Hits = false,
}

return Config
