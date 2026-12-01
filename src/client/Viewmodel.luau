--!strict
--[[
	Viewmodel
	==========
	Builds the blue-jelly knife entirely from code and animates it in first
	person. Client-side only: the viewmodel lives inside the Camera, so other
	players never see it and the server never trusts it (see KnifeServer).

	COORDINATE SYSTEM
	-----------------
	The knife is assembled in a local space where:
		+X = right      +Y = up      -Z = forward (away from the player)
	Parts sit at the origin and the whole model is moved into camera space
	with a single Model:PivotTo() call each frame.

	TRANSFORM PIPELINE (one writer, no fights)
	------------------------------------------
	step() composes the final CFrame from independent pieces:

		camera * position(sway+bob+idle) * baseRotation
		       * attackCF   (a CFrameValue tweened by the attack animation)
		       * strafeTilt

	Because only step() writes the transform, the attack tween can never
	fight the sway or the bob.

	Rojo: StarterPlayer/StarterPlayerScripts/Viewmodel.lua -> ModuleScript
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Spring = require(Shared:WaitForChild("Spring"))

local COLORS = Config.Colors
local BLADE = Config.Blade
local VM = Config.Viewmodel
local ANIM = Config.Animations

-- ==========================================================================
-- Construction helpers
-- ==========================================================================

--[[
	Creates a configured Part.

	`Shape` is applied before `Size` because changing a Part's Shape resets
	its Size on some shapes (Ball/Cylinder), which would otherwise silently
	stretch the knife.
]]
local function makePart(className: string, props: { [string]: any }): BasePart
	local part = (Instance.new(className) :: any)

	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth

	local shape = props.Shape
	if shape then
		part.Shape = shape
	end

	local size = props.Size
	if size then
		part.Size = size
	end

	local parent = props.Parent

	for key, value in pairs(props) do
		if key ~= "Parent" and key ~= "Shape" and key ~= "Size" then
			part[key] = value
		end
	end

	if parent then
		part.Parent = parent
	end

	return part
end

local function deg(value: number): number
	return math.rad(value)
end

-- ==========================================================================
-- Blade
-- ==========================================================================

--[[
	The blade is an ellipsoid (a scaled Ball) which reads as a soft, gummy
	jelly lozenge. A slightly smaller neon ellipsoid glows inside it, and a
	few tiny neon balls are suspended in the jelly as bubbles.
]]
local function buildBlade(parent: Model): (Model, BasePart, PointLight, ParticleEmitter)
	local blade = Instance.new("Model")
	blade.Name = "Blade"
	blade.Parent = parent

	local size = BLADE.Size

	-- Outer translucent jelly shell.
	local shell = makePart("Part", {
		Name = "JellyShell",
		Shape = Enum.PartType.Ball,
		Size = size,
		Color = COLORS.bladeOuter,
		Material = BLADE.Material,
		Transparency = BLADE.Transparency,
		Reflectance = BLADE.Reflectance,
		Parent = blade,
	})

	-- Inner neon core, visible through the jelly.
	local core = makePart("Part", {
		Name = "NeonCore",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(size.X * 0.5, size.Y * 0.45, size.Z * 0.72),
		Color = COLORS.bladeCore,
		Material = BLADE.CoreMaterial,
		Transparency = BLADE.CoreTransparency,
		Parent = blade,
	})

	-- Bubble flecks suspended in the jelly.
	for index = 1, BLADE.SpeckCount do
		local diameter = 0.05 + math.random() * 0.055

		makePart("Part", {
			Name = "Speck" .. index,
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(diameter, diameter, diameter),
			Color = COLORS.bladeSpeck,
			Material = Enum.Material.Neon,
			Transparency = 0.25,
			CFrame = CFrame.new(
				(math.random() - 0.5) * size.X * 0.5,
				(math.random() - 0.5) * size.Y * 0.4,
				(math.random() - 0.5) * size.Z * 0.75
			),
			Parent = blade,
		})
	end

	-- Soft glow around the blade.
	local light = Instance.new("PointLight")
	light.Brightness = BLADE.Light.Brightness
	light.Range = BLADE.Light.Range
	light.Color = BLADE.Light.Color
	light.Shadows = false
	light.Enabled = BLADE.Light.Enabled
	light.Parent = shell

	-- Ambient bubbles that drift off the blade while idle.
	local bubbles = Instance.new("ParticleEmitter")
	bubbles.Name = "AmbientBubbles"
	bubbles.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	bubbles.Color = ColorSequence.new(COLORS.bubble)
	bubbles.Size = Config.Effects.AmbientBubbles.Size
	bubbles.Lifetime = Config.Effects.AmbientBubbles.Lifetime
	bubbles.Rate = if Config.Effects.AmbientBubbles.Enabled
		then Config.Effects.AmbientBubbles.Rate
		else 0
	bubbles.Speed = Config.Effects.AmbientBubbles.Speed
	bubbles.SpreadAngle = Vector2.new(26, 26)
	bubbles.Acceleration = Vector3.new(0, 2.4, 0)
	bubbles.LightEmission = 0.85
	bubbles.LightInfluence = 0
	bubbles.Rotation = NumberRange.new(0, 360)
	bubbles.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.15, 0.3),
		NumberSequenceKeypoint.new(1, 1),
	})
	bubbles.Parent = shell

	return blade, shell, light, bubbles
end

-- ==========================================================================
-- Handle and guard
-- ==========================================================================

--[[
	A chunky navy grip with glowing accent rings, a round pommel and a glassy
	guard where the blade meets the handle.

	Note: a Part with Shape = Cylinder has its circular axis along X, so a
	cylinder's Size is (length, diameter, diameter). To point the grip along
	Z we rotate it 90 degrees around Y.
]]
local function buildHandle(parent: Model): Model
	local handle = Instance.new("Model")
	handle.Name = "Handle"
	handle.Parent = parent

	-- Grip.
	makePart("Part", {
		Name = "Grip",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1.5, 0.36, 0.36),
		CFrame = CFrame.new(0, 0, 0.98) * CFrame.Angles(0, deg(90), 0),
		Color = COLORS.handle,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.25,
		Parent = handle,
	})

	-- Glowing accent rings around the grip.
	for index = 1, 3 do
		local length = 0.055
		local diameter = 0.42

		makePart("Part", {
			Name = "Accent" .. index,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(length, diameter, diameter),
			CFrame = CFrame.new(0, 0, 0.62 + index * 0.3) * CFrame.Angles(0, deg(90), 0),
			Color = COLORS.handleAccent,
			Material = Enum.Material.Neon,
			Transparency = 0.15,
			Parent = handle,
		})
	end

	-- Pommel at the very back.
	makePart("Part", {
		Name = "Pommel",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(0.38, 0.38, 0.38),
		CFrame = CFrame.new(0, 0, 1.78),
		Color = COLORS.handle,
		Material = Enum.Material.SmoothPlastic,
		Reflectance = 0.3,
		Parent = handle,
	})

	-- Glassy guard ring.
	makePart("Part", {
		Name = "Guard",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.14, 0.92, 0.92),
		CFrame = CFrame.new(0, 0, 0.42) * CFrame.Angles(0, deg(90), 0),
		Color = COLORS.guard,
		Material = Enum.Material.Glass,
		Transparency = 0.2,
		Reflectance = 0.4,
		Parent = handle,
	})

	return handle
end

-- ==========================================================================
-- Viewmodel object
-- ==========================================================================

export type Viewmodel = {
	Root: Model,
	Blade: Model,
	Shell: BasePart,
	Light: PointLight,
	Bubbles: ParticleEmitter,
	Trail: Trail?,

	show: (self: Viewmodel) -> (),
	hide: (self: Viewmodel) -> (),
	step: (self: Viewmodel, dt: number, camera: Camera, moveDir: Vector2, speed: number) -> (),
	playEquip: (self: Viewmodel) -> (),
	playAttack: (self: Viewmodel) -> boolean,
	playInspect: (self: Viewmodel) -> (),
	squash: (self: Viewmodel, amount: number) -> (),
	setStrafe: (self: Viewmodel, value: number) -> (),
	isBusy: (self: Viewmodel) -> boolean,
	destroy: (self: Viewmodel) -> (),
}

local Viewmodel = {}
Viewmodel.__index = Viewmodel

--[[
	Builds the whole knife and parents it to the camera.
]]
function Viewmodel.new(camera: Camera): Viewmodel
	local root = Instance.new("Model")
	root.Name = "JellyKnifeViewmodel"
	root.WorldPivot = CFrame.new()

	local blade, shell, light, bubbles = buildBlade(root)
	local handle = buildHandle(root)

	local self = setmetatable({
		Root = root,
		Blade = blade,
		Shell = shell,
		Light = light,
		Bubbles = bubbles,
		Trail = nil :: Trail?,

		-- springs ----------------------------------------------------------
		_swayX = Spring.new(0, { stiffness = VM.Sway.Stiffness, damping = VM.Sway.Damping }),
		_swayY = Spring.new(0, { stiffness = VM.Sway.Stiffness, damping = VM.Sway.Damping }),
		_lagX = Spring.new(0, { stiffness = VM.PositionSway.Stiffness, damping = VM.PositionSway.Damping }),
		_lagY = Spring.new(0, { stiffness = VM.PositionSway.Stiffness, damping = VM.PositionSway.Damping }),
		_strafe = Spring.new(0, { stiffness = 80, damping = 10 }),
		_jelly = Spring.new(1, { stiffness = VM.Jelly.Stiffness, damping = VM.Jelly.Damping }),
		_pop = Spring.new(0, { stiffness = 150, damping = 9 }),

		-- state ------------------------------------------------------------
		_time = 0,
		_lastCameraCF = camera.CFrame,
		_visible = false,
		_busy = false,
		_strafeInput = 0,
		_destroyed = false,
		_attackValue = Instance.new("CFrameValue"),
	}, Viewmodel) :: any

	self._attackValue.Name = "AttackCF"
	self._attackValue.Value = CFrame.new()
	self._attackValue.Parent = root

	root.Parent = camera

	self:_cacheBaseSizes()
	self:_buildTrail()

	return self
end

--[[
	Remembers every part's original size so the jelly squash always scales
	from the true shape instead of compounding frame after frame.
]]
function Viewmodel:_cacheBaseSizes()
	for _, descendant in ipairs((self.Root :: any):GetDescendants()) do
		if descendant:IsA("BasePart") then
			descendant:SetAttribute("BaseSize", descendant.Size)
		end
	end
end

--[[
	Creates the blade trail with attachments at the base and the tip.
]]
function Viewmodel:_buildTrail()
	if not Config.Effects.Trail.Enabled then
		return
	end

	local shell = self.Shell
	local size = (shell:GetAttribute("BaseSize") :: Vector3?) or shell.Size

	local base = Instance.new("Attachment")
	base.Name = "TrailBase"
	base.Position = Vector3.new(0, 0, size.Z * 0.42)
	base.Parent = shell

	local tip = Instance.new("Attachment")
	tip.Name = "TrailTip"
	tip.Position = Vector3.new(0, 0, -size.Z * 0.48)
	tip.Parent = shell

	local trail = Instance.new("Trail")
	trail.Name = "JellyTrail"
	trail.Attachment0 = base
	trail.Attachment1 = tip
	trail.Lifetime = Config.Effects.Trail.Lifetime
	trail.MinLength = Config.Effects.Trail.MinLength
	trail.LightEmission = Config.Effects.Trail.LightEmission
	trail.LightInfluence = 0
	trail.Texture = Config.Effects.Trail.Texture
	trail.TextureMode = Enum.TextureMode.Stretch
	trail.FaceCamera = true
	trail.Enabled = false
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.45, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, COLORS.trail),
		ColorSequenceKeypoint.new(1, COLORS.bladeOuter),
	})
	trail.Parent = self.Blade

	self.Trail = trail
end

-- ==========================================================================
-- Visibility
-- ==========================================================================

function Viewmodel:show()
	if self._destroyed then
		return
	end
	self._visible = true
	if not self.Root.Parent then
		self.Root.Parent = workspace.CurrentCamera
	end
end

function Viewmodel:hide()
	if self._destroyed then
		return
	end
	self._visible = false
	self.Root.Parent = nil
end

function Viewmodel:isBusy(): boolean
	return self._busy
end

-- ==========================================================================
-- Animation
-- ==========================================================================

--[[
	Equip: a jelly pop. The spring overshoots past 1 which gives the bounce.
]]
function Viewmodel:playEquip()
	self:show()

	self._pop.position = 0
	self._pop.velocity = 0
	self._pop.target = 1

	self._jelly.position = 1
	self._jelly.velocity = 0
	self._jelly:impulse(-2.4)
end

--[[
	Squash/stretch the blade. amount < 1 squashes it flat, > 1 stretches it.
]]
function Viewmodel:squash(amount: number)
	self._jelly.position = amount
	self._jelly.velocity = 0
	self._jelly:impulse((1 - amount) * 9)
end

function Viewmodel:setStrafe(value: number)
	self._strafeInput = value
end

--[[
	Plays one attack swing through a CFrameValue.

	Returns false if a swing is already running, so the caller can decide not
	to consume the input.
]]
function Viewmodel:playAttack(): boolean
	if self._destroyed or not self._visible or self._busy then
		return false
	end

	local index: number = self._nextAttack or 1
	local data = ANIM.Attacks[index]
	if not data then
		return false
	end

	self._busy = true
	self._nextAttack = (index % #ANIM.Attacks) + 1

	local rest = CFrame.new()
	local windup = CFrame.Angles(
		deg(data.WindupRotation.X),
		deg(data.WindupRotation.Y),
		deg(data.WindupRotation.Z)
	)
	local strike = CFrame.Angles(
		deg(data.StrikeRotation.X),
		deg(data.StrikeRotation.Y),
		deg(data.StrikeRotation.Z)
	)

	local value = self._attackValue
	value.Value = rest

	local function tweenTo(goal: CFrame, duration: number, style: Enum.EasingStyle, direction: Enum.EasingDirection)
		local tween = TweenService:Create(
			value,
			TweenInfo.new(duration, style, direction),
			{ Value = goal }
		)
		tween:Play()
		return tween
	end

	-- 1) Anticipation: pull back, slightly overshooting.
	tweenTo(windup, data.Anticipation, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

	task.delay(data.Anticipation, function()
		if self._destroyed then
			return
		end

		-- 2) Strike: fast, accelerating in.
		if self.Trail then
			self.Trail.Enabled = true
		end

		tweenTo(strike, data.Strike, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

		task.delay(data.Strike, function()
			if self._destroyed then
				return
			end

			-- Impact: squash the jelly and stop the trail.
			self:squash(data.Squash)

			task.delay(0.05, function()
				if self.Trail and not self._destroyed then
					self.Trail.Enabled = false
				end
			end)

			-- 3) Recovery: settle back with a soft overshoot.
			tweenTo(rest, data.Recovery, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

			task.delay(data.Recovery, function()
				if self._destroyed then
					return
				end

				value.Value = rest
				self._busy = false
			end)
		end)
	end)

	return true
end

--[[
	Inspect (F): a slow roll to show off the jelly.
]]
function Viewmodel:playInspect()
	if self._destroyed or not self._visible or self._busy then
		return
	end

	self._busy = true

	local value = self._attackValue
	local rest = CFrame.new()
	local shown = CFrame.Angles(deg(-16), deg(150), deg(14))

	TweenService:Create(
		value,
		TweenInfo.new(ANIM.Inspect.Duration * 0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Value = shown }
	):Play()

	task.delay(ANIM.Inspect.Duration * 0.45, function()
		if self._destroyed then
			return
		end

		TweenService:Create(
			value,
			TweenInfo.new(ANIM.Inspect.Duration * 0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut),
			{ Value = rest }
		):Play()

		task.delay(ANIM.Inspect.Duration * 0.55, function()
			if self._destroyed then
				return
			end
			value.Value = rest
			self._busy = false
		end)
	end)
end

-- ==========================================================================
-- Per-frame update
-- ==========================================================================

--[[
	Composes the viewmodel transform and applies the jelly scale.

	@param dt       frame delta time
	@param camera   active camera
	@param moveDir  normalised input direction (X = strafe, Y = forward)
	@param speed    current planar speed, roughly 0..1 where 1 is a walk
]]
function Viewmodel:step(dt: number, camera: Camera, moveDir: Vector2, speed: number)
	if self._destroyed or not self._visible then
		return
	end

	self._time += dt

	-- ---- camera sway -----------------------------------------------------
	-- Convert this frame's camera rotation delta into a target offset.
	local delta = self._lastCameraCF:ToObjectSpace(camera.CFrame)
	local _, yawDelta, rollDelta = delta:ToEulerAnglesYXZ()
	self._lastCameraCF = camera.CFrame

	local maxOffset = VM.Sway.MaxOffset

	self._swayX.target = math.clamp(
		-math.deg(yawDelta) * VM.Sway.RotationInfluence.X,
		-maxOffset,
		maxOffset
	)
	self._swayY.target = math.clamp(
		-math.deg(rollDelta) * VM.Sway.RotationInfluence.Y,
		-maxOffset,
		maxOffset
	)

	self._swayX:update(dt)
	self._swayY:update(dt)

	-- ---- movement lag ----------------------------------------------------
	self._lagX.target = math.clamp(-moveDir.X * VM.PositionSway.Influence, -0.05, 0.05)
	self._lagY.target = math.clamp(moveDir.Y * VM.PositionSway.Influence * 0.5, -0.03, 0.03)
	self._lagX:update(dt)
	self._lagY:update(dt)

	-- ---- strafe tilt -----------------------------------------------------
	self._strafe.target = math.clamp(
		-self._strafeInput * VM.Strafe.MaxTilt,
		-VM.Strafe.MaxTilt,
		VM.Strafe.MaxTilt
	)
	self._strafe:update(dt)

	-- ---- idle float ------------------------------------------------------
	local idleY = math.sin(self._time * VM.Idle.FloatSpeed) * VM.Idle.FloatAmplitude
	local idleRoll = math.sin(self._time * VM.Idle.FloatSpeed * 0.65) * VM.Idle.WobbleDegrees

	-- ---- walk bob --------------------------------------------------------
	local speed01 = math.clamp(speed, 0, 1)
	local amplitude = if speed01 > 0.6 then VM.Bob.SprintAmplitude else VM.Bob.WalkAmplitude
	local bobY = math.sin(self._time * VM.Bob.Frequency) * amplitude * speed01
	local bobX = math.cos(self._time * VM.Bob.Frequency * 0.5) * amplitude * 0.4 * speed01

	-- ---- springs ---------------------------------------------------------
	self._jelly.target = 1
	self._jelly:update(dt)
	self._pop:update(dt)

	-- ---- FOV compensation ------------------------------------------------
	-- Keep the knife framed the same when the player zooms or we kick FOV.
	local fovRatio = VM.BaseFOV / math.max(camera.FieldOfView, 1)
	fovRatio = math.clamp(fovRatio, 0.6, 1.6)

	-- ---- compose the transform -------------------------------------------
	local pop = math.clamp(self._pop.position, 0, 1.4)

	local position = VM.Offset * fovRatio
		+ Vector3.new(
			(self._swayX.position + self._lagX.position + bobX) * fovRatio,
			(self._swayY.position + self._lagY.position + idleY + bobY) * fovRatio,
			0
		)
		-- While popping in, start slightly further back.
		+ Vector3.new(0, 0, (1 - pop) * 0.5)

	local baseRotation = CFrame.Angles(
		deg(VM.Rotation.X),
		deg(VM.Rotation.Y),
		deg(VM.Rotation.Z)
	)

	local swayRotation = CFrame.Angles(
		deg(self._swayY.position * 60),
		deg(self._swayX.position * 60),
		deg(self._strafe.position + idleRoll)
	)

	local transform = camera.CFrame
		* CFrame.new(position)
		* baseRotation
		* (self._attackValue :: any).Value
		* swayRotation

	self.Root:PivotTo(transform)

	-- ---- jelly squash ----------------------------------------------------
	-- Squash keeps volume roughly constant: thinner in Y, longer in Z.
	local jelly = self._jelly.position
	local squash = math.clamp(jelly, 0.3, 1.6)
	local thin = 1 / math.sqrt(squash)

	local scale = Vector3.new(thin, thin, squash) * math.max(pop, 0.001)

	for _, descendant in ipairs(self.Blade:GetDescendants()) do
		if descendant:IsA("BasePart") then
			local baseSize = descendant:GetAttribute("BaseSize") :: Vector3?
			if baseSize then
				descendant.Size = baseSize * scale
			end
		end
	end
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function Viewmodel:destroy()
	if self._destroyed then
		return
	end

	self._destroyed = true

	if self.Trail then
		self.Trail.Enabled = false
	end

	self.Root:Destroy()
end

return Viewmodel
