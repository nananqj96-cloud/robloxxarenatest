--!strict
--[[
	DummyService
	=============
	Spawns the combo-testing dummies and keeps them alive, upright and close
	to their spawn point.

	The dummy is a hand-built R15 rig (no external assets, no Animation
	objects). It:
	  • never dies   - health is reset to MaxHealth and NeverDie is set
	  • never falls  - FallingDown / Ragdoll / Physics states are disabled and
	                   a strong AlignOrientation keeps it upright
	  • springs back - knockback moves it, then a spring returns it home
	  • shows stats  - hits, total damage, DPS, time since last hit
	  • pops numbers - floating damage labels on every hit

	Rojo: ServerScriptService/Combat/DummyService.lua -> ModuleScript
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local DUMMY = Config.Dummy

local DummyService = {}

type Dummy = {
	model: Model,
	humanoid: Humanoid,
	root: BasePart,
	spawnPosition: Vector3,
	spawnCFrame: CFrame,
	nameTag: BillboardGui,
	-- stats
	hits: number,
	damage: number,
	firstHitAt: number?,
	lastHitAt: number?,
	lastComboDamage: number,
	-- presentation
	highlight: Highlight?,
	align: AlignOrientation?,
	spring: any,
	connections: { RBXScriptConnection },
}

local dummies: { [Model]: Dummy } = {}
local container: Folder? = nil

-- Injected by CombatService after both modules load.
local callbacks: {
	onDummyHit: ((dummy: Model, damage: number, moveId: string) -> ())?,
} = {}

-- ==========================================================================
-- Rig construction
-- ==========================================================================

local function makePart(
	name: string,
	size: Vector3,
	color: Color3,
	parent: Instance,
	material: Enum.Material?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CanCollide = false
	part.CanQuery = true
	part.CanTouch = false
	part.Parent = parent
	return part
end

--[[
	Builds a Motor6D joint between two parts.
]]
local function makeMotor(
	name: string,
	part0: BasePart,
	part1: BasePart,
	c0: CFrame,
	parent: Instance
): Motor6D
	local motor = Instance.new("Motor6D")
	motor.Name = name
	motor.Part0 = part0
	motor.Part1 = part1
	motor.C0 = c0
	motor.Parent = parent
	return motor
end

--[[
	Creates a poseable R15-looking rig from scratch.

	Joint hierarchy matches Roblox's R15 closely enough that the same
	procedural animation code (which walks Motor6D names) drives it.
]]
local function buildRig(name: string, position: Vector3): Model
	local model = Instance.new("Model")
	model.Name = name

	local colors = DUMMY.Colors

	-- Humanoid first so the rig is a real character.
	local humanoid = Instance.new("Humanoid")
	humanoid.Name = "Humanoid"
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.MaxHealth = 1000
	humanoid.Health = 1000
	humanoid.WalkSpeed = 0
	humanoid.JumpPower = 0
	humanoid.BreakJointsOnDeath = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.AutoRotate = false
	humanoid.Parent = model

	-- Root
	local root = makePart(
		"HumanoidRootPart",
		Vector3.new(2, 2, 1),
		colors.body,
		model,
		Enum.Material.SmoothPlastic
	)
	root.Transparency = 1
	root.CFrame = CFrame.new(position)
	root.CanCollide = false

	-- Torso / lower torso
	local upperTorso = makePart("UpperTorso", Vector3.new(2, 2.2, 1), colors.body, model)
	local lowerTorso = makePart("LowerTorso", Vector3.new(2, 1.6, 1), colors.body, model)

	makeMotor("Root", root, lowerTorso, CFrame.new(0, 0.9, 0), model)
	makeMotor("Waist", lowerTorso, upperTorso, CFrame.new(0, 1.1, 0), model)

	-- Head
	local head = makePart("Head", Vector3.new(1.6, 1.6, 1.6), colors.head, model)
	makeMotor("Neck", upperTorso, head, CFrame.new(0, 1.9, 0), model)

	-- Arms
	local rightUpperArm = makePart("RightUpperArm", Vector3.new(0.9, 1.5, 0.9), colors.limb, model)
	local rightLowerArm = makePart("RightLowerArm", Vector3.new(0.8, 1.5, 0.8), colors.limb, model)
	local rightHand = makePart("RightHand", Vector3.new(0.8, 0.7, 0.8), colors.body, model)

	local leftUpperArm = makePart("LeftUpperArm", Vector3.new(0.9, 1.5, 0.9), colors.limb, model)
	local leftLowerArm = makePart("LeftLowerArm", Vector3.new(0.8, 1.5, 0.8), colors.limb, model)
	local leftHand = makePart("LeftHand", Vector3.new(0.8, 0.7, 0.8), colors.body, model)

	makeMotor("RightShoulder", upperTorso, rightUpperArm, CFrame.new(1.45, 0.8, 0) * CFrame.Angles(0, 0, math.rad(-90)), model)
	makeMotor("RightElbow", rightUpperArm, rightLowerArm, CFrame.new(0, -1.5, 0), model)
	makeMotor("RightWrist", rightLowerArm, rightHand, CFrame.new(0, -1.5, 0), model)

	makeMotor("LeftShoulder", upperTorso, leftUpperArm, CFrame.new(-1.45, 0.8, 0) * CFrame.Angles(0, 0, math.rad(90)), model)
	makeMotor("LeftElbow", leftUpperArm, leftLowerArm, CFrame.new(0, -1.5, 0), model)
	makeMotor("LeftWrist", leftLowerArm, leftHand, CFrame.new(0, -1.5, 0), model)

	-- Legs
	local rightUpperLeg = makePart("RightUpperLeg", Vector3.new(1, 1.9, 1), colors.limb, model)
	local rightLowerLeg = makePart("RightLowerLeg", Vector3.new(0.9, 1.9, 0.9), colors.limb, model)
	local rightFoot = makePart("RightFoot", Vector3.new(0.9, 0.5, 1.4), colors.body, model)

	local leftUpperLeg = makePart("LeftUpperLeg", Vector3.new(1, 1.9, 1), colors.limb, model)
	local leftLowerLeg = makePart("LeftLowerLeg", Vector3.new(0.9, 1.9, 0.9), colors.limb, model)
	local leftFoot = makePart("LeftFoot", Vector3.new(0.9, 0.5, 1.4), colors.body, model)

	makeMotor("RightHip", lowerTorso, rightUpperLeg, CFrame.new(0.55, -0.7, 0), model)
	makeMotor("RightKnee", rightUpperLeg, rightLowerLeg, CFrame.new(0, -1.9, 0), model)
	makeMotor("RightAnkle", rightLowerLeg, rightFoot, CFrame.new(0, -1.9, 0), model)

	makeMotor("LeftHip", lowerTorso, leftUpperLeg, CFrame.new(-0.55, -0.7, 0), model)
	makeMotor("LeftKnee", leftUpperLeg, leftLowerLeg, CFrame.new(0, -1.9, 0), model)
	makeMotor("LeftAnkle", leftLowerLeg, leftFoot, CFrame.new(0, -1.9, 0), model)

	-- Name tag with live stats
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "Stats"
	billboard.Size = UDim2.fromOffset(280, 96)
	billboard.StudsOffsetWorldSpace = Vector3.new(0, DUMMY.NameTag.Height, 0)
	billboard.AlwaysOnTop = true
	billboard.MaxDistance = 200
	billboard.Parent = head

	local backing = Instance.new("Frame")
	backing.Size = UDim2.fromScale(1, 1)
	backing.BackgroundColor3 = Color3.fromRGB(12, 10, 18)
	backing.BackgroundTransparency = 0.25
	backing.BorderSizePixel = 0
	backing.Parent = billboard

	local backingCorner = Instance.new("UICorner")
	backingCorner.CornerRadius = UDim.new(0, 10)
	backingCorner.Parent = backing

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.new(1, 0, 0, 30)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.Text = DUMMY.NameTag.Text
	title.TextColor3 = Color3.fromRGB(255, 170, 60)
	title.TextSize = 20
	title.Parent = backing

	local stats = Instance.new("TextLabel")
	stats.Name = "Stats"
	stats.Position = UDim2.new(0, 0, 0, 30)
	stats.Size = UDim2.new(1, 0, 1, -30)
	stats.BackgroundTransparency = 1
	stats.Font = Enum.Font.GothamBold
	stats.Text = "watching..."
	stats.TextColor3 = Color3.fromRGB(235, 235, 245)
	stats.TextSize = 15
	stats.TextWrapped = true
	stats.Parent = backing

	model.PrimaryPart = root

	return model
end

-- ==========================================================================
-- Stats
-- ==========================================================================

local function formatStats(dummy: Dummy): string
	local hits = dummy.hits
	local damage = dummy.damage

	local elapsed = 0

	if dummy.firstHitAt and dummy.lastHitAt then
		elapsed = math.max(dummy.lastHitAt - (dummy.firstHitAt or dummy.lastHitAt), 0.01)
	end

	local dps = if elapsed > 0 then damage / elapsed else 0
	local since = if dummy.lastHitAt then os.clock() - dummy.lastHitAt else 0

	return string.format(
		"hits %d   dmg %d\nDPS %.1f   last %.1fs ago\nprev combo %d",
		hits,
		damage,
		dps,
		since,
		dummy.lastComboDamage
	)
end

local function refreshStats(dummy: Dummy)
	local statsLabel = dummy.nameTag:FindFirstChild("Stats")

	if statsLabel and statsLabel:IsA("TextLabel") then
		statsLabel.Text = formatStats(dummy)
	end
end

-- ==========================================================================
-- Hit reactions
-- ==========================================================================

--[[
	Floating damage number above the dummy.
]]
local function popDamageNumber(dummy: Dummy, damage: number)
	if not DUMMY.DamageNumbers.Enabled then
		return
	end

	local config = DUMMY.DamageNumbers

	local billboard = Instance.new("BillboardGui")
	billboard.Name = "DamagePopup"
	billboard.Size = UDim2.fromOffset(140, 60)
	billboard.StudsOffsetWorldSpace = Vector3.new(
		math.random(-8, 8) / 10,
		config.RiseStuds,
		math.random(-8, 8) / 10
	)
	billboard.AlwaysOnTop = true
	billboard.Parent = dummy.root

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBlack
	label.Text = tostring(math.floor(damage))
	label.TextSize = math.clamp(
		config.BaseSize + damage * config.SizePerDamage,
		config.BaseSize,
		config.MaxSize
	)
	-- Bigger hits read redder.
	local heat = math.clamp(damage / 40, 0, 1)
	label.TextColor3 = Color3.fromRGB(255, 255 - math.floor(heat * 180), 255 - math.floor(heat * 220))
	label.TextStrokeTransparency = 0.3
	label.TextStrokeColor3 = Color3.new(0, 0, 0)
	label.Parent = billboard

	-- Pop in then drift up and fade.
	label.TextTransparency = 0

	TweenService:Create(
		billboard,
		TweenInfo.new(config.Lifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ StudsOffsetWorldSpace = billboard.StudsOffsetWorldSpace + Vector3.new(0, config.RiseStuds, 0) }
	):Play()

	TweenService:Create(
		label,
		TweenInfo.new(config.Lifetime * 0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ TextTransparency = 1, TextStrokeTransparency = 1 }
	):Play()

	Debris:AddItem(billboard, config.Lifetime + 0.1)
end

--[[
	Visual reaction to being hit: a flash highlight and a quick squash.
]]
local function showHitReaction(dummy: Dummy, damage: number)
	if dummy.highlight then
		dummy.highlight.FillColor = Color3.fromRGB(255, 90, 90)
		dummy.highlight.FillTransparency = 0.4

		TweenService:Create(
			dummy.highlight,
			TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ FillTransparency = 0.85 }
		):Play()
	end

	-- Quick squash and recover on the upper torso.
	local upperTorso = dummy.model:FindFirstChild("UpperTorso")

	if upperTorso and upperTorso:IsA("BasePart") then
		local original = upperTorso.Size

		upperTorso.Size = original * Vector3.new(1.08, 0.92, 1.08)

		TweenService:Create(
			upperTorso,
			TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Size = original }
		):Play()
	end

	-- Topple resistance: a tiny wobble, never a fall.
	local waist = dummy.model:FindFirstChild("Waist")

	if waist and waist:IsA("Motor6D") then
		local originalC0 = waist.C0
		local wobble = CFrame.Angles(math.rad(math.random(-8, 8)), 0, math.rad(math.random(-8, 8)))

		waist.C0 = originalC0 * wobble

		task.delay(0.12, function()
			if waist.Parent then
				TweenService:Create(
					waist,
					TweenInfo.new(0.3, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out),
					{ C0 = originalC0 }
				):Play()
			end
		end)
	end
end

-- ==========================================================================
-- Spring back home
-- ==========================================================================

local function updateSpring(dummy: Dummy, dt: number)
	if DUMMY.Anchored then
		return
	end

	local current = dummy.root.Position
	local offset = Vector3.new(
		current.X - dummy.spawnPosition.X,
		0,
		current.Z - dummy.spawnPosition.Z
	)

	-- Clamp how far it can be pushed so it cannot be launched across the map.
	if offset.Magnitude > DUMMY.MaxKnockbackDistance then
		local clamped = offset.Unit * DUMMY.MaxKnockbackDistance
		dummy.root.CFrame = CFrame.new(
			dummy.spawnPosition + clamped + Vector3.new(0, current.Y - dummy.spawnPosition.Y, 0)
		)
	end

	-- Horizontal spring back toward the spawn point.
	dummy.spring.target = Vector3.zero
	dummy.spring:update(dt)

	local pull = dummy.spring.position

	if pull.Magnitude > 0.001 then
		dummy.root.AssemblyLinearVelocity = dummy.root.AssemblyLinearVelocity
			+ Vector3.new(pull.X, 0, pull.Z) * 30
	end
end

-- ==========================================================================
-- Public API
-- ==========================================================================

--[[
	Registers a hit on a dummy: stats, UI, reaction and damage number.
]]
function DummyService.registerHit(model: Model, damage: number, moveId: string)
	local dummy = dummies[model]

	if not dummy then
		return
	end

	local now = os.clock()

	if not dummy.firstHitAt then
		dummy.firstHitAt = now
	end

	-- Reset the streak if it has been idle too long.
	if dummy.lastHitAt and now - dummy.lastHitAt > DUMMY.ResetTime then
		dummy.lastComboDamage = dummy.damage
		dummy.hits = 0
		dummy.damage = 0
		dummy.firstHitAt = now
	end

	dummy.lastHitAt = now
	dummy.hits += 1
	dummy.damage += damage

	popDamageNumber(dummy, damage)
	showHitReaction(dummy, damage)
	refreshStats(dummy)

	model:SetAttribute("HitsReceived", dummy.hits)
	model:SetAttribute("DamageReceived", dummy.damage)
	model:SetAttribute("LastHitAt", now)

	if callbacks.onDummyHit then
		callbacks.onDummyHit(model, damage, moveId)
	end
end

function DummyService.setCombatCallbacks(newCallbacks: { onDummyHit: ((Model, number, string) -> ())? })
	callbacks.onDummyHit = newCallbacks.onDummyHit
end

local function getDummyContainer(): Folder
	if container and container.Parent then
		return container
	end

	local existing = Workspace:FindFirstChild("ComboDummies")

	if existing and existing:IsA("Folder") then
		container = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "ComboDummies"
	folder.Parent = Workspace

	container = folder
	return folder
end

--[[
	Spawns one dummy at a position and registers it.
]]
function DummyService.spawn(spawnPosition: Vector3, index: number?): Model
	local folder = getDummyContainer()
	local model = buildRig("ComboDummy" .. tostring(index or 1), spawnPosition)

	-- Configure the humanoid so it can never fall, ragdoll or die.
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid

	if not humanoid then
		model:Destroy()
		error("dummy rig has no Humanoid")
	end

	for _, state in ipairs({
		Enum.HumanoidStateType.FallingDown,
		Enum.HumanoidStateType.Ragdoll,
		Enum.HumanoidStateType.Physics,
		Enum.HumanoidStateType.Dead,
		Enum.HumanoidStateType.Jumping,
		Enum.HumanoidStateType.Freefall,
	}) do
		pcall(function()
			humanoid:SetStateEnabled(state, false)
		end)
	end

	humanoid:SetStateEnabled(Enum.HumanoidStateType.GettingUp, false)
	humanoid.BreakJointsOnDeath = false
	humanoid.Health = humanoid.MaxHealth

	if DUMMY.NeverDie then
		humanoid:SetAttribute("NeverDie", true)
		model:SetAttribute("NeverDie", true)

		-- Keep the health topped up no matter what tries to hurt it.
		humanoid.HealthChanged:Connect(function(health)
			if health < humanoid.MaxHealth then
				humanoid.Health = humanoid.MaxHealth
			end
		end)
	end

	model:SetAttribute("IsComboDummy", true)

	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart

	-- Keep the rig upright and stable without anchoring it.
	local align = Instance.new("AlignOrientation")
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.RigidityEnabled = true
	align.ReactionTorqueEnabled = true
	align.MaxTorque = 100000
	align.Responsiveness = 120

	local rootAttachment = Instance.new("Attachment")
	rootAttachment.Name = "DummyAlign"
	rootAttachment.Parent = root

	align.Attachment0 = rootAttachment
	align.CFrame = CFrame.identity
	align.Parent = root

	if DUMMY.Anchored then
		root.Anchored = true
	else
		-- Heavy damping stops it from sliding across the map.
		root.AssemblyLinearVelocity = Vector3.zero
	end

	-- Highlight used for the hit flash.
	local highlight = Instance.new("Highlight")
	highlight.Name = "HitFlash"
	highlight.FillColor = Color3.fromRGB(255, 90, 90)
	highlight.FillTransparency = 0.85
	highlight.OutlineColor = Color3.fromRGB(255, 200, 120)
	highlight.OutlineTransparency = 0.6
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Parent = model

	-- FindFirstChild rather than model.Head: indexing children by name works in
	-- Studio but breaks in unit tests and is easy to typo.
	local head = model:FindFirstChild("Head")
	local billboard: BillboardGui? = nil

	if head then
		local found = head:FindFirstChild("Stats")
		if found and found:IsA("BillboardGui") then
			billboard = found
		end
	end

	local spring = require(Shared:WaitForChild("Spring")).newVector3(Vector3.zero, {
		stiffness = DUMMY.ReturnStiffness,
		damping = DUMMY.ReturnDamping,
	})

	local dummy: Dummy = {
		model = model,
		humanoid = humanoid,
		root = root,
		spawnPosition = spawnPosition,
		spawnCFrame = CFrame.new(spawnPosition),
		nameTag = billboard or Instance.new("BillboardGui"),
		hits = 0,
		damage = 0,
		firstHitAt = nil,
		lastHitAt = nil,
		lastComboDamage = 0,
		highlight = highlight,
		align = align,
		spring = spring,
		connections = {},
	}

	dummies[model] = dummy

	refreshStats(dummy)

	model.Parent = folder

	-- Respawn if it is ever destroyed.
	model.AncestryChanged:Connect(function(_, parent)
		if not parent then
			dummies[model] = nil
		end
	end)

	return model
end

--[[
	Starts the dummy system: spawns the configured dummies and runs the
	per-frame spring update.
]]
function DummyService.start()
	if not DUMMY.Enabled then
		return
	end

	local folder = getDummyContainer()

	-- Clear any leftovers from a previous run in Studio.
	for _, child in ipairs(folder:GetChildren()) do
		child:Destroy()
	end

	DummyService.spawn(DUMMY.SpawnPosition, 1)

	for index, offset in ipairs(DUMMY.ExtraSpawns) do
		DummyService.spawn(DUMMY.SpawnPosition + offset, index + 1)
	end

	-- Per-frame: spring the dummies home and refresh the stats display.
	RunService.Heartbeat:Connect(function(dt)
		for _, dummy in pairs(dummies) do
			if dummy.model.Parent and dummy.root.Parent then
				updateSpring(dummy, dt)

				-- Refresh the "time since last hit" line about 5x a second.
				if math.random() < 0.12 then
					refreshStats(dummy)
				end
			end
		end
	end)

	-- If a dummy is deleted or moved far away, put it back.
	task.spawn(function()
		while true do
			task.wait(3)

			for _, dummy in pairs(dummies) do
				if dummy.model.Parent then
					local distance = (dummy.root.Position - dummy.spawnPosition).Magnitude

					if distance > DUMMY.MaxKnockbackDistance * 4 then
						dummy.root.CFrame = dummy.spawnCFrame
						dummy.root.AssemblyLinearVelocity = Vector3.zero
					end
				end
			end
		end
	end)

	print(("[Combat] Spawned %d combo dummy(s)"):format(#folder:GetChildren()))
end

--[[
	Returns the closest dummy to a position, or nil.
]]
function DummyService.getNearest(position: Vector3, maxDistance: number?): Model?
	local best: Model? = nil
	local bestDistance = maxDistance or math.huge

	for model in pairs(dummies) do
		if model.Parent then
			local root = model:FindFirstChild("HumanoidRootPart")

			if root and root:IsA("BasePart") then
				local distance = (root.Position - position).Magnitude

				if distance < bestDistance then
					best = model
					bestDistance = distance
				end
			end
		end
	end

	return best
end

return DummyService
