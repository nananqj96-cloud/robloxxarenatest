--!strict
--[[
	Effects
	========
	Every visual and audio flourish for the jelly knife:

	  • jelly droplet bursts on a swing
	  • a splat + flash + camera shake on a landed hit
	  • a short blue ColorCorrection / Bloom pulse on attack
	  • a tiny FOV kick
	  • equip / swing / hit / idle-squish sounds with pitch variation

	All instances are created once and reused where possible, and
	Effects.destroy() removes anything still alive so a respawn cannot leak
	particles or lights into the workspace.

	Rojo: StarterPlayer/StarterPlayerScripts/Effects.lua -> ModuleScript
]]

local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local COLORS = Config.Colors
local FX = Config.Effects
local SOUND = Config.Sound

local Effects = {}

-- Live objects we own, so destroy() can clean up on respawn.
local activeParts: { BasePart } = {}
local activeSounds: { Sound } = {}
local screenEffects: { Instance } = {}
local shakeConnection: RBXScriptConnection? = nil
local shakeOffset = Vector3.zero
local screenPulseActive = false

-- ==========================================================================
-- Sound
-- ==========================================================================

local soundFolder: Folder? = nil

local function getSoundFolder(): Folder
	if soundFolder and soundFolder.Parent then
		return soundFolder
	end

	local folder = Instance.new("Folder")
	folder.Name = "JellyKnifeSounds"
	folder.Parent = SoundService

	soundFolder = folder
	return folder
end

--[[
	Plays a 2D (non-positional) sound with random pitch, e.g. equip or swing.
]]
function Effects.playSound(soundId: string, volumeScale: number?): Sound?
	if soundId == "" then
		return nil
	end

	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.Volume = SOUND.Volume * (volumeScale or 1)
	sound.PlaybackSpeed = 1 + (math.random() * 2 - 1) * SOUND.PitchVariation
	sound.RollOffMaxDistance = SOUND.RollOffMaxDistance
	sound.Parent = getSoundFolder()

	table.insert(activeSounds, sound)

	sound.Ended:Once(function()
		sound:Destroy()
	end)

	sound:Play()

	-- Belt and braces: never let a stuck sound live forever.
	Debris:AddItem(sound, 6)

	return sound
end

--[[
	Plays a positional sound at a world CFrame (used for hits).
]]
function Effects.playSoundAt(soundId: string, position: CFrame, volumeScale: number?): Sound?
	if soundId == "" then
		return nil
	end

	local attachment = Instance.new("Attachment")
	attachment.WorldCFrame = position
	attachment.Parent = workspace.Terrain

	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.Volume = SOUND.Volume * (volumeScale or 1)
	sound.PlaybackSpeed = 1 + (math.random() * 2 - 1) * SOUND.PitchVariation
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMaxDistance = SOUND.RollOffMaxDistance
	sound.Parent = attachment

	table.insert(activeSounds, sound)

	sound.Ended:Once(function()
		attachment:Destroy()
	end)

	sound:Play()
	Debris:AddItem(attachment, 6)

	return sound
end

-- ==========================================================================
-- Particle helpers
-- ==========================================================================

--[[
	Creates a one-shot emitter, fires it, and destroys it on a timer.
]]
local function burst(
	position: CFrame,
	texture: string,
	color: Color3,
	count: number,
	lifetime: NumberRange,
	speed: NumberRange,
	size: NumberSequence,
	spread: number
): ParticleEmitter
	local part = Instance.new("Part")
	part.Name = "JellyBurst"
	part.Size = Vector3.new(0.1, 0.1, 0.1)
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.CFrame = position
	part.Parent = workspace

	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = texture
	emitter.Color = ColorSequence.new(color)
	emitter.Lifetime = lifetime
	emitter.Speed = speed
	emitter.Size = size
	emitter.SpreadAngle = Vector2.new(spread, spread)
	emitter.Rate = 0
	emitter.LightEmission = 0.7
	emitter.LightInfluence = 0
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-160, 160)
	emitter.Acceleration = Vector3.new(0, -22, 0)
	emitter.Drag = 2.2
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.75, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Parent = part

	table.insert(activeParts, part)

	emitter:Emit(count)

	local longest = lifetime.Max
	Debris:AddItem(part, longest + 0.6)

	return emitter
end

--[[
	Spawns a shared light flash + lens flare style pop at a world CFrame.
]]
local function flash(position: CFrame, brightness: number, duration: number)
	local part = Instance.new("Part")
	part.Name = "JellyFlash"
	part.Size = Vector3.new(0.2, 0.2, 0.2)
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.CFrame = position
	part.Parent = workspace

	local light = Instance.new("PointLight")
	light.Color = COLORS.bladeCore
	light.Brightness = brightness
	light.Range = 14
	light.Shadows = false
	light.Parent = part

	local sparkle = Instance.new("Sparkles")
	sparkle.SparkleColor = COLORS.bubble
	sparkle.Parent = part

	table.insert(activeParts, part)

	TweenService:Create(
		light,
		TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Brightness = 0, Range = 2 }
	):Play()

	Debris:AddItem(part, duration + 0.2)
end

-- ==========================================================================
-- Camera shake
-- ==========================================================================

local shakeStartedAt = 0
local shakeEndsAt = 0
local shakeIntensity = 0

--[[
	Adds a decaying shake. The offset is sampled by KnifeClient through
	Effects.getShakeOffset() and applied in its single camera update, so it
	never fights another camera script.
]]
function Effects.shake(intensity: number, duration: number)
	shakeIntensity = math.max(shakeIntensity, intensity)
	shakeStartedAt = os.clock()
	shakeEndsAt = math.max(shakeEndsAt, os.clock() + duration)

	if shakeConnection then
		return
	end

	shakeConnection = RunService.RenderStepped:Connect(function()
		local now = os.clock()

		if now >= shakeEndsAt then
			shakeIntensity = 0
			shakeOffset = Vector3.zero

			if shakeConnection then
				shakeConnection:Disconnect()
				shakeConnection = nil
			end
			return
		end

		local span = math.max(shakeEndsAt - shakeStartedAt, 0.001)
		local falloff = math.clamp((shakeEndsAt - now) / span, 0, 1)
		-- Ease the falloff so it snaps then settles.
		local magnitude = shakeIntensity * falloff * falloff

		shakeOffset = Vector3.new(
			(math.random() * 2 - 1) * magnitude,
			(math.random() * 2 - 1) * magnitude,
			0
		)
	end)
end

--[[
	Current shake offset in studs, or zero. Sampled once per frame.
]]
function Effects.getShakeOffset(): Vector3
	return shakeOffset
end

-- ==========================================================================
-- Screen pulse (ColorCorrection + Bloom + FOV kick)
-- ==========================================================================

--[[
	Starts a short blue pulse. Reuses the same effects instances so rapid
	attacks do not stack corrections.
]]
function Effects.screenPulse(camera: Camera, withFovKick: boolean?)
	if not FX.ScreenPulse.Enabled then
		return
	end

	local existingCorrection: ColorCorrectionEffect? = nil
	local existingBloom: BloomEffect? = nil

	for _, effect in ipairs(screenEffects) do
		if effect:IsA("ColorCorrectionEffect") then
			existingCorrection = effect
		elseif effect:IsA("BloomEffect") then
			existingBloom = effect
		end
	end

	local correction = existingCorrection
	if not correction then
		correction = Instance.new("ColorCorrectionEffect")
		correction.Name = "JellyKnifePulse"
		correction.Saturation = 0
		correction.Contrast = 0
		correction.Brightness = 0
		correction.TintColor = Color3.new(1, 1, 1)
		correction.Enabled = false
		correction.Parent = Lighting

		table.insert(screenEffects, correction)
	end

	local bloom = existingBloom
	if not bloom then
		bloom = Instance.new("BloomEffect")
		bloom.Name = "JellyKnifeBloom"
		bloom.Intensity = 0
		bloom.Size = 24
		bloom.Threshold = 0.9
		bloom.Enabled = false
		bloom.Parent = Lighting

		table.insert(screenEffects, bloom)
	end

	if screenPulseActive then
		return
	end
	screenPulseActive = true

	local pulseConfig = FX.ScreenPulse

	correction.Enabled = true
	bloom.Enabled = true

	local fadeIn = TweenInfo.new(pulseConfig.FadeIn, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local fadeOut = TweenInfo.new(pulseConfig.FadeOut, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)

	TweenService:Create(correction, fadeIn, {
		Saturation = pulseConfig.Saturation,
		Contrast = pulseConfig.Contrast,
		Brightness = pulseConfig.Brightness,
		TintColor = pulseConfig.TintColor,
	}):Play()

	TweenService:Create(bloom, fadeIn, { Intensity = 0.55 }):Play()

	if withFovKick then
		local baseFov = camera.FieldOfView

		TweenService:Create(
			camera,
			TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ FieldOfView = baseFov + Config.Viewmodel.AttackFOVKick }
		):Play()

		task.delay(0.08, function()
			TweenService:Create(
				camera,
				TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ FieldOfView = baseFov }
			):Play()
		end)
	end

	task.delay(pulseConfig.FadeIn, function()
		TweenService:Create(correction, fadeOut, {
			Saturation = 0,
			Contrast = 0,
			Brightness = 0,
			TintColor = Color3.new(1, 1, 1),
		}):Play()

		TweenService:Create(bloom, fadeOut, { Intensity = 0 }):Play()

		task.delay(pulseConfig.FadeOut, function()
			screenPulseActive = false
		end)
	end)
end

-- ==========================================================================
-- High-level effect entry points
-- ==========================================================================

--[[
	Droplets thrown off the blade during a slash.
]]
function Effects.swing(worldCFrame: CFrame, camera: Camera)
	burst(
		worldCFrame,
		"rbxasset://textures/particles/sparkles_main.dds",
		COLORS.droplet,
		FX.Droplets.Count,
		FX.Droplets.Lifetime,
		FX.Droplets.Speed,
		FX.Droplets.Size,
		55
	)

	Effects.playSound(SOUND.Swing, 0.8)
	Effects.screenPulse(camera, true)
end

--[[
	A landed hit: splat, flash, shake and sound.
]]
function Effects.hit(worldCFrame: CFrame)
	burst(
		worldCFrame,
		"rbxasset://textures/particles/sparkles_main.dds",
		COLORS.droplet,
		FX.Impact.Count,
		FX.Impact.Lifetime,
		FX.Impact.Speed,
		FX.Droplets.Size,
		75
	)

	-- A second, whiter burst reads as the "splat" highlight.
	burst(
		worldCFrame,
		"rbxasset://textures/particles/sparkles_main.dds",
		COLORS.bladeSpeck,
		math.floor(FX.Impact.Count * 0.5),
		FX.Impact.Lifetime,
		FX.Impact.Speed,
		NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.5),
			NumberSequenceKeypoint.new(1, 0),
		}),
		75
	)

	flash(worldCFrame, FX.Impact.FlashBrightness, FX.Impact.FlashDuration)

	Effects.shake(FX.Impact.CameraShake.Intensity, FX.Impact.CameraShake.Duration)
	Effects.playSoundAt(SOUND.Hit, worldCFrame, 1)
end

--[[
	Equip pop.
]]
function Effects.equip()
	Effects.playSound(SOUND.Equip, 1)
end

--[[
	Periodic squishy idle noise.
]]
function Effects.idleSquish()
	Effects.playSound(SOUND.Squish, 0.35)
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

--[[
	Clears every effect instance and connection. Call on unequip / respawn.
]]
function Effects.destroy()
	for _, part in ipairs(activeParts) do
		if part.Parent then
			part:Destroy()
		end
	end
	table.clear(activeParts)

	for _, sound in ipairs(activeSounds) do
		if sound.Parent then
			sound:Destroy()
		end
	end
	table.clear(activeSounds)

	for _, effect in ipairs(screenEffects) do
		if effect.Parent then
			effect:Destroy()
		end
	end
	table.clear(screenEffects)

	if shakeConnection then
		shakeConnection:Disconnect()
		shakeConnection = nil
	end

	shakeOffset = Vector3.zero
	shakeIntensity = 0
	shakeEndsAt = 0
	screenPulseActive = false
end

return Effects
