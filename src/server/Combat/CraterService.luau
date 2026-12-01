--!strict
--[[
	CraterService
	==============
	Creates the finisher's crater on the SERVER so every player sees it.

	Design rules (from the brief):
	  • lasts Config.Crater.Lifetime seconds (40 by default)
	  • purely visual: nothing CanCollide, so it can never trap a player
	  • rocks fly out and land, cracks spread, glow fades
	  • capped at Config.Crater.MaxCraters; oldest is removed first
	  • every instance is destroyed on a timer (no leaks)

	All parts are Anchored and CanCollide=false.

	Rojo: ServerScriptService/Combat/CraterService.lua -> ModuleScript
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local CRATER = Config.Crater

local CraterService = {}

-- Live craters, oldest first.
local craters: { { root: Folder, createdAt: number } } = {}

-- Where all craters live, so they are easy to find and clean up.
local function getContainer(): Folder
	local existing = Workspace:FindFirstChild("CombatCraters")

	if existing and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "CombatCraters"
	folder.Parent = Workspace

	return folder
end

-- ==========================================================================
-- Part helpers
-- ==========================================================================

local function makePart(props: { [string]: any }): Part
	local part = Instance.new("Part")

	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = true

	local parent = props.Parent

	-- Shape before Size: changing Shape can reset Size.
	if props.Shape then
		part.Shape = props.Shape
	end

	for key, value in pairs(props) do
		if key ~= "Parent" and key ~= "Shape" then
			(part :: any)[key] = value
		end
	end

	if parent then
		part.Parent = parent
	end

	return part
end

-- ==========================================================================
-- Removal
-- ==========================================================================

--[[
	Fades a crater out and destroys it.
]]
local function removeCrater(entry: { root: Folder, createdAt: number }, immediate: boolean?)
	-- Drop it from the list first so concurrent removals cannot double-handle.
	for index, candidate in ipairs(craters) do
		if candidate == entry then
			table.remove(craters, index)
			break
		end
	end

	local root = entry.root

	if not root or not root.Parent then
		return
	end

	if immediate then
		root:Destroy()
		return
	end

	local fadeTime = CRATER.FadeTime

	-- Sink and fade every part, then destroy the folder.
	for _, descendant in ipairs(root:GetDescendants()) do
		if descendant:IsA("BasePart") then
			TweenService:Create(
				descendant,
				TweenInfo.new(fadeTime, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Transparency = 1, CFrame = descendant.CFrame * CFrame.new(0, -2.5, 0) }
			):Play()
		elseif descendant:IsA("PointLight") then
			TweenService:Create(
				descendant,
				TweenInfo.new(fadeTime, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Brightness = 0 }
			):Play()
		end
	end

	task.delay(fadeTime + 0.1, function()
		if root.Parent then
			root:Destroy()
		end
	end)
end

-- ==========================================================================
-- Creation
-- ==========================================================================

--[[
	Builds a crater centred at `position` (usually the impact point on the
	ground). Returns the crater folder.

	@param position  world position of the impact
	@param origin    the character that caused it (ignored, for future use)
]]
function CraterService.create(position: Vector3, seed: number?): Folder?
	if not CRATER.Enabled then
		return nil
	end

	local container = getContainer()
	local root = Instance.new("Folder")
	root.Name = "Crater"
	root.Parent = container

	local rng = Random.new(seed or os.clock() * 1000)

	local radius = CRATER.Radius
	local colors = CRATER.Colors

	-- ---- dark depression ------------------------------------------------
	local depression = makePart({
		Name = "Depression",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(CRATER.Depth, radius * 2, radius * 2),
		CFrame = CFrame.new(position - Vector3.new(0, CRATER.Depth * 0.4, 0))
			* CFrame.Angles(0, 0, math.rad(90)),
		Color = colors.depression,
		Material = Enum.Material.Slate,
		Transparency = 0.15,
		Parent = root,
	})

	-- Rim ring so the edge reads as broken ground.
	makePart({
		Name = "Rim",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.4, radius * 2.1, radius * 2.1),
		CFrame = CFrame.new(position - Vector3.new(0, 0.2, 0))
			* CFrame.Angles(0, 0, math.rad(90)),
		Color = colors.rock,
		Material = Enum.Material.Rock,
		Transparency = 0.05,
		Parent = root,
	})

	-- ---- rocks around the rim -------------------------------------------
	for index = 1, CRATER.RockCount do
		local angle = (index / CRATER.RockCount) * math.pi * 2 + rng:NextNumber(-0.12, 0.12)
		local distance = radius * rng:NextNumber(0.65, 1.15)
		local height = rng:NextNumber(0.4, 2.4)

		local size = Vector3.new(
			rng:NextNumber(1.2, 3.4),
			rng:NextNumber(0.8, 2.2),
			rng:NextNumber(1.2, 3.4)
		)

		local finalPosition = position + Vector3.new(
			math.cos(angle) * distance,
			height * 0.4 - 0.3,
			math.sin(angle) * distance
		)

		-- Start high and flung outwards, then land.
		local startPosition = finalPosition
			+ Vector3.new(math.cos(angle) * rng:NextNumber(3, 9), rng:NextNumber(8, 20), math.sin(angle) * rng:NextNumber(3, 9))

		local rock = makePart({
			Name = "Rock" .. index,
			Size = size,
			CFrame = CFrame.new(startPosition)
				* CFrame.Angles(rng:NextNumber(0, 6.28), rng:NextNumber(0, 6.28), rng:NextNumber(0, 6.28)),
			Color = if rng:NextNumber() > 0.5 then colors.rock else colors.rockDark,
			Material = Enum.Material.Rock,
			Transparency = 0,
			Parent = root,
		})

		TweenService:Create(
			rock,
			TweenInfo.new(
				rng:NextNumber(0.35, 0.6),
				Enum.EasingStyle.Quad,
				Enum.EasingDirection.In
			),
			{ CFrame = CFrame.new(finalPosition) * CFrame.Angles(rng:NextNumber(0, 6.28), rng:NextNumber(0, 6.28), 0) }
		):Play()

		-- A small bounce as it settles.
		task.delay(0.55, function()
			if rock.Parent then
				local settled = rock.CFrame
				TweenService:Create(
					rock,
					TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
					{ CFrame = settled * CFrame.new(0, 0.18, 0) }
				):Play()
			end
		end)
	end

	-- ---- cracks radiating outward ---------------------------------------
	for index = 1, CRATER.CrackCount do
		local angle = (index / CRATER.CrackCount) * math.pi * 2 + rng:NextNumber(-0.1, 0.1)
		local length = radius * rng:NextNumber(0.9, 1.8)

		local crack = makePart({
			Name = "Crack" .. index,
			Size = Vector3.new(0.5, 0.1, 0.4),
			CFrame = CFrame.new(position + Vector3.new(0, 0.05, 0))
				* CFrame.Angles(0, angle, 0),
			Color = colors.crack,
			Material = Enum.Material.Slate,
			Transparency = 0.25,
			Parent = root,
		})

		-- Grow the crack outward.
		TweenService:Create(
			crack,
			TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Size = Vector3.new(length, 0.1, 0.4) }
		):Play()
	end

	-- ---- fading glow in the centre --------------------------------------
	local glowPoint = makePart({
		Name = "Glow",
		Size = Vector3.new(0.6, 0.6, 0.6),
		CFrame = CFrame.new(position - Vector3.new(0, 0.1, 0)),
		Transparency = 1,
		Parent = root,
	})

	local light = Instance.new("PointLight")
	light.Color = colors.glow
	light.Brightness = 8
	light.Range = radius * 1.6
	light.Shadows = false
	light.Parent = glowPoint

	TweenService:Create(
		light,
		TweenInfo.new(2.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Brightness = 0 }
	):Play()

	-- ---- bookkeeping ----------------------------------------------------
	local entry = { root = root, createdAt = os.clock() }
	table.insert(craters, entry)

	-- Enforce the cap by removing the oldest.
	while #craters > CRATER.MaxCraters do
		local oldest = table.remove(craters, 1)
		if oldest then
			removeCrater(oldest, true)
		end
	end

	-- Auto-expire after the configured lifetime.
	task.delay(CRATER.Lifetime, function()
		removeCrater(entry, false)
	end)

	return root
end

--[[
	Destroys every crater immediately (used on server shutdown / testing).
]]
function CraterService.clearAll()
	for _, entry in ipairs(table.clone(craters)) do
		removeCrater(entry, true)
	end
	table.clear(craters)
end

--[[
	How many craters currently exist.
]]
function CraterService.count(): number
	return #craters
end

return CraterService
