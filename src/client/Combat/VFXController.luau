--!strict
--[[
	VFXController
	==============
	Every visual effect in the combat system, built from parts and built-in
	particles. No uploaded assets, no image ids.

	Effects
	  • swing arc trail     — a fading white/blue wedge swept in front of the fist
	  • air wedges          — thin stretched slivers that shoot forward
	  • hit flash           — neon sphere pop
	  • spark burst         — ParticleEmitter
	  • comic impact star   — a flat star-shaped wedge cluster that spins
	  • shockwave ring      — an expanding torus
	  • flying debris       — small tumbling parts
	  • afterimages         — stretched, fading copies for the dash/finisher
	  • screen flash        — ColorCorrection + Blur + FOV (via CameraController)

	POOLING
	Every effect type has a pool. :acquire() reuses an idle instance and
	:release() puts it back, so a 4-hit combo creates almost no garbage.
	The pool is hard-capped, and anything that cannot be pooled is cleaned up
	with Debris, so nothing leaks.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/VFXController.lua -> ModuleScript
]]

local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Maid = require(Shared:WaitForChild("Maid"))

local VFX = Config.VFX

local VFXController = {}
VFXController.__index = VFXController

-- ==========================================================================
-- Effect container
-- ==========================================================================

local function getContainer(): Folder
	local existing = Workspace:FindFirstChild("CombatVFX")

	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "CombatVFX"
	folder.Parent = Workspace

	return folder
end

-- ==========================================================================
-- Pools
-- ==========================================================================

export type Pool = {
	name: string,
	free: { BasePart },
	active: { BasePart },
	factory: () -> BasePart,
	maxSize: number,
}

local function newPool(name: string, factory: () -> BasePart, maxSize: number): Pool
	return {
		name = name,
		free = {},
		active = {},
		factory = factory,
		maxSize = maxSize,
	}
end

--[[
	Takes a part from the pool, or builds one if the pool is empty.
]]
local function acquire(pool: Pool): BasePart
	local part = table.remove(pool.free)

	if not part then
		part = pool.factory()
	end

	part.Transparency = 0
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Anchored = true
	part.CastShadow = false
	part.Parent = getContainer()

	table.insert(pool.active, part)

	return part
end

--[[
	Returns a part to the pool. Destroys it if the pool is already full, so
	the pool can never grow without bound.
]]
local function release(pool: Pool, part: BasePart)
	for index, candidate in ipairs(pool.active) do
		if candidate == part then
			table.remove(pool.active, index)
			break
		end
	end

	if not part.Parent then
		return
	end

	if #pool.free >= pool.maxSize then
		part:Destroy()
		return
	end

	-- Reset anything the effect changed so the next use starts clean.
	part.Transparency = 1
	part.Anchored = true
	part.AssemblyLinearVelocity = Vector3.zero
	part.AssemblyAngularVelocity = Vector3.zero
	part.Parent = nil
	table.insert(pool.free, part)
end

-- ==========================================================================
-- Controller
-- ==========================================================================

export type VFXController = {
	maid: any,
	pools: { [string]: Pool },
	colorCorrection: ColorCorrectionEffect?,
	blur: BlurEffect?,
	-- methods
	moveArc: (self: VFXController, origin: CFrame, color: Color3, duration: number?) -> (),
	airWedges: (self: VFXController, origin: CFrame, color: Color3) -> (),
	impact: (self: VFXController, position: Vector3, normal: Vector3, moveId: string, blocked: boolean?) -> (),
	afterimages: (self: VFXController, character: Model, count: number) -> (),
	shockwave: (self: VFXController, position: Vector3, color: Color3, scale: number?) -> (),
	screenFlash: (self: VFXController, amount: number, duration: number) -> (),
	blurPulse: (self: VFXController, amount: number, duration: number) -> (),
	destroy: (self: VFXController) -> (),
}

function VFXController.new(): VFXController
	local self = setmetatable({
		maid = Maid.new(),
		pools = {},
		colorCorrection = nil,
		blur = nil,
	}, VFXController)

	local maxPool = VFX.PoolSize

	-- ---- sphere pool (flash + shockwave cores) --------------------------
	self.pools.sphere = newPool("CombatSphere", function()
		local part = Instance.new("Part")
		part.Name = "CombatSphere"
		part.Shape = Enum.PartType.Ball
		part.Size = Vector3.new(1, 1, 1)
		part.Material = Enum.Material.Neon
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		return part
	end, maxPool)

	-- ---- cylinder pool (rings, wedges) ----------------------------------
	self.pools.cylinder = newPool("CombatCylinder", function()
		local part = Instance.new("Part")
		part.Name = "CombatCylinder"
		part.Shape = Enum.PartType.Cylinder
		part.Size = Vector3.new(0.1, 1, 1)
		part.Material = Enum.Material.Neon
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		return part
	end, maxPool)

	-- ---- wedge pool (arc trails, stars) ---------------------------------
	self.pools.wedge = newPool("CombatWedge", function()
		local part = Instance.new("Part")
		part.Name = "CombatWedge"
		part.Shape = Enum.PartType.Wedge
		part.Size = Vector3.new(1, 1, 1)
		part.Material = Enum.Material.Neon
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		return part
	end, maxPool)

	-- ---- debris pool (small tumbling chunks) ----------------------------
	self.pools.debris = newPool("CombatDebris", function()
		local part = Instance.new("Part")
		part.Name = "CombatDebris"
		part.Size = Vector3.new(0.4, 0.4, 0.4)
		part.Material = Enum.Material.Slate
		part.Anchored = false
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		return part
	end, maxPool)

	-- ---- afterimage pool ------------------------------------------------
	self.pools.afterimage = newPool("CombatAfterimage", function()
		local part = Instance.new("Part")
		part.Name = "CombatAfterimage"
		part.Size = Vector3.new(2, 5, 1)
		part.Material = Enum.Material.ForceField
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		return part
	end, maxPool)

	-- ---- screen effects -------------------------------------------------
	local flash = Instance.new("ColorCorrectionEffect")
	flash.Name = "CombatFlash"
	flash.Brightness = 0
	flash.Contrast = 0
	flash.Saturation = 0
	flash.TintColor = VFX.Screen.FlashColor
	flash.Parent = Lighting
	self.colorCorrection = flash

	local blur = Instance.new("BlurEffect")
	blur.Name = "CombatBlur"
	blur.Size = 0
	blur.Parent = Lighting
	self.blur = blur

	return self
end

-- ==========================================================================
-- Swing arc
-- ==========================================================================

--[[
	A crescent of wedges swept in front of the attacker, fading out. This is
	the "swing trail".
]]
function VFXController:moveArc(origin: CFrame, color: Color3, duration: number?)
	local lifetime = duration or VFX.Swing.TrailLifetime
	local segments = 7

	for index = 1, segments do
		local t = (index - 1) / (segments - 1)
		local angle = math.rad(-70 + t * 140)

		local part = acquire(self.pools.cylinder)

		local size = 0.06
		part.Size = Vector3.new(0.06, 1.4 + t * 0.6, 0.5 + t * 0.3)
		part.Color = color
		part.Transparency = 0.15 + t * 0.3
		part.Material = Enum.Material.Neon

		local radius = 2.6
		local offset = Vector3.new(math.sin(angle) * radius, 0, -math.cos(angle) * radius)

		part.CFrame = origin * CFrame.new(offset) * CFrame.Angles(0, angle, math.rad(90))

		local shrink = part.Size
		TweenService:Create(
			part,
			TweenInfo.new(lifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Transparency = 1, Size = Vector3.new(size, shrink.Y * 0.4, shrink.Z * 0.4) }
		):Play()

		task.delay(lifetime + 0.02, function()
			release(self.pools.cylinder, part)
		end)
	end
end

--[[
	Thin stretched slivers shooting forward — "air wedges".
]]
function VFXController:airWedges(origin: CFrame, color: Color3)
	for index = 1, 4 do
		local part = acquire(self.pools.wedge)

		local lateral = (index - 2.5) * 0.55
		part.Size = Vector3.new(0.18, 0.9, 2.4)
		part.Color = color
		part.Transparency = 0.3

		local startCFrame = origin * CFrame.new(lateral, (index % 2) * 0.4 - 0.2, -2)
		part.CFrame = startCFrame

		local destination = startCFrame * CFrame.new(0, 0, -6)

		TweenService:Create(
			part,
			TweenInfo.new(0.22, Enum.EasingStyle.Exponential, Enum.EasingDirection.Out),
			{ CFrame = destination, Transparency = 1 }
		):Play()

		task.delay(0.24, function()
			release(self.pools.wedge, part)
		end)
	end
end

-- ==========================================================================
-- Impact
-- ==========================================================================

--[[
	Spawns sparks at a position using a short-lived emitter.
]]
local function sparkBurst(position: Vector3, color: Color3, count: number)
	local emitterPart = Instance.new("Part")
	emitterPart.Name = "SparkBurst"
	emitterPart.Size = Vector3.new(0.2, 0.2, 0.2)
	emitterPart.Transparency = 1
	emitterPart.Anchored = true
	emitterPart.CanCollide = false
	emitterPart.CanQuery = false
	emitterPart.CanTouch = false
	emitterPart.CastShadow = false
	emitterPart.Position = position
	emitterPart.Parent = getContainer()

	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "Sparks"
	emitter.Texture = "" -- no texture: uses the default particle square
	emitter.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.7, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.2, 0.45)
	emitter.Speed = NumberRange.new(14, 26)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-400, 400)
	emitter.Enabled = true
	emitter.Parent = emitterPart

	emitter:Emit(count)
	Debris:AddItem(emitterPart, 1.2)
end

--[[
	The full hit package: flash, sparks, comic star, shockwave, debris.
]]
function VFXController:impact(position: Vector3, normal: Vector3, moveId: string, blocked: boolean?)
	local color = (VFX.Colors :: any)[moveId] or VFX.Colors.Punch

	if blocked then
		color = Color3.fromRGB(120, 200, 255)
	end

	local hit = VFX.Hit

	-- ---- flash sphere ----------------------------------------------------
	local flash = acquire(self.pools.sphere)
	flash.Size = Vector3.one * (hit.FlashSize * (if blocked then 0.7 else 1))
	flash.Color = color
	flash.Transparency = 0.15
	flash.CFrame = CFrame.new(position)

	TweenService:Create(
		flash,
		TweenInfo.new(hit.FlashDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Transparency = 1, Size = flash.Size * 1.8 }
	):Play()

	task.delay(hit.FlashDuration + 0.02, function()
		release(self.pools.sphere, flash)
	end)

	-- ---- sparks ----------------------------------------------------------
	sparkBurst(position, color, hit.SparkCount)

	-- ---- comic impact star ----------------------------------------------
	for index = 1, hit.StarCount do
		local spike = acquire(self.pools.wedge)

		local angle = (index / hit.StarCount) * math.pi * 2
		spike.Size = Vector3.new(0.5, 0.25, 1.8)
		spike.Color = Color3.new(1, 1, 1)
		spike.Transparency = 0.05 * index
		spike.CFrame = CFrame.new(position)
			* CFrame.Angles(0, angle, math.rad(90))
			* CFrame.new(0, 1.4, 0)

		TweenService:Create(
			spike,
			TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ CFrame = spike.CFrame * CFrame.new(0, 2.4, 0), Transparency = 1 }
		):Play()

		task.delay(0.3, function()
			release(self.pools.wedge, spike)
		end)
	end

	-- ---- shockwave ring --------------------------------------------------
	self:shockwave(position, color, if blocked then 0.7 else 1)

	-- ---- debris ----------------------------------------------------------
	for index = 1, hit.DebrisCount do
		local chunk = acquire(self.pools.debris)

		chunk.Size = Vector3.new(
			math.random(20, 50) / 100,
			math.random(20, 50) / 100,
			math.random(20, 50) / 100
		)
		chunk.Color = Color3.fromRGB(90, 85, 80)
		chunk.CFrame = CFrame.new(position)
		-- acquire() sets Anchored = true so the part can be positioned; debris
		-- needs real physics, so unanchor it after placing it.
		chunk.Anchored = false

		local direction = Vector3.new(
			(math.random() - 0.5) * 2,
			math.random() * 1.2,
			(math.random() - 0.5) * 2
		).Unit

		chunk.AssemblyLinearVelocity = direction * math.random(14, 30)
		chunk.AssemblyAngularVelocity = Vector3.new(
			math.random(-8, 8),
			math.random(-8, 8),
			math.random(-8, 8)
		)

		task.delay(0.9, function()
			if chunk.Parent then
				chunk.AssemblyLinearVelocity = Vector3.zero
			end
			release(self.pools.debris, chunk)
		end)
	end
end

--[[
	An expanding torus made from cylinder segments. Reads as a shockwave from
	any angle.
]]
function VFXController:shockwave(position: Vector3, color: Color3, scale: number?)
	local multiplier = scale or 1
	local segments = 12

	for index = 1, segments do
		local part = acquire(self.pools.cylinder)

		local angle = (index / segments) * math.pi * 2
		part.Size = Vector3.new(0.12, 0.55, 1.1)
		part.Color = color
		part.Transparency = 0.2
		part.CFrame = CFrame.new(position)
			* CFrame.Angles(0, angle, 0)
			* CFrame.new(0, 0, -0.5)

		local targetCFrame = CFrame.new(position)
			* CFrame.Angles(0, angle, 0)
			* CFrame.new(0, 0, -0.5 - VFX.Hit.RingMaxScale * multiplier)

		TweenService:Create(
			part,
			TweenInfo.new(VFX.Hit.RingDuration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ CFrame = targetCFrame, Transparency = 1 }
		):Play()

		task.delay(VFX.Hit.RingDuration + 0.02, function()
			release(self.pools.cylinder, part)
		end)
	end
end

-- ==========================================================================
-- Afterimages
-- ==========================================================================

--[[
	Leaves stretched, fading copies of the character behind it. Used by the
	dash and the finisher dive.
]]
function VFXController:afterimages(character: Model, count: number)
	local root = character:FindFirstChild("HumanoidRootPart")

	if not root or not root:IsA("BasePart") then
		return
	end

	local color = (Config.Theme :: any).outline

	for index = 1, count do
		task.delay((index - 1) * 0.03, function()
			local ghost = acquire(self.pools.afterimage)

			ghost.Size = Vector3.new(2.2, 5, 1.1)
			ghost.Color = color
			ghost.Transparency = 0.4
			ghost.CFrame = root.CFrame

			TweenService:Create(
				ghost,
				TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Transparency = 1 }
			):Play()

			task.delay(0.32, function()
				release(self.pools.afterimage, ghost)
			end)
		end)
	end
end

-- ==========================================================================
-- Screen effects
-- ==========================================================================

--[[
	White flash over the screen.
]]
function VFXController:screenFlash(amount: number, duration: number)
	local flash = self.colorCorrection

	if not flash then
		return
	end

	flash.Brightness = amount

	TweenService:Create(
		flash,
		TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Brightness = 0 }
	):Play()
end

--[[
	Blur pulse, for the finisher impact.
]]
function VFXController:blurPulse(amount: number, duration: number)
	local blur = self.blur

	if not blur then
		return
	end

	blur.Size = amount

	TweenService:Create(
		blur,
		TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = 0 }
	):Play()
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function VFXController:destroy()
	-- Return everything, then remove the container.
	for _, pool in pairs(self.pools) do
		for _, part in ipairs(pool.free) do
			part:Destroy()
		end
		for _, part in ipairs(pool.active) do
			part:Destroy()
		end
		pool.free = {}
		pool.active = {}
	end

	local container = Workspace:FindFirstChild("CombatVFX")

	if container then
		container:Destroy()
	end

	if self.colorCorrection then
		self.colorCorrection:Destroy()
		self.colorCorrection = nil
	end

	if self.blur then
		self.blur:Destroy()
		self.blur = nil
	end

	self.maid:clean()
	setmetatable(self, nil)
end

return VFXController
