--!strict
--[[
	HitboxService
	==============
	Server-side hit detection. The client NEVER decides what was hit.

	It runs a box overlap (workspace:GetPartBoundsInBox) in front of the
	attacker's HumanoidRootPart, then filters and validates every candidate:

	  • must be a character model with a live Humanoid
	  • must not be the attacker
	  • must not be on the same team (unless FriendlyFire is enabled)
	  • must not be behind a wall (raycast line of sight)
	  • must be within the move's Range
	  • each target is only hit once per swing (see the `hit` set)

	Optionally draws debug boxes when Config.Debug.Hitboxes is true.

	Rojo: ServerScriptService/Combat/HitboxService.lua -> ModuleScript
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local HitboxService = {}

-- ==========================================================================
-- Types
-- ==========================================================================

export type HitInfo = {
	target: Model,
	humanoid: Humanoid,
	rootPart: BasePart,
	position: Vector3,
	normal: Vector3,
	distance: number,
}

export type HitboxOptions = {
	-- Size of the box in studs.
	size: Vector3,
	-- How far the box's centre sits in front of the attacker.
	forwardOffset: number,
	-- Maximum distance from the attacker to accept a target.
	range: number,
	-- Allow hitting players (false for pure NPC testing).
	allowPlayers: boolean?,
	-- Allow friendly fire on the same team.
	friendlyFire: boolean?,
	-- Extra models to always ignore (e.g. the dummy if you want to isolate).
	ignoreList: { Instance }?,
}

-- ==========================================================================
-- Helpers
-- ==========================================================================

--[[
	Returns the model's Humanoid and HumanoidRootPart, or nil.
]]
local function getCharacterParts(model: Instance): (Humanoid?, BasePart?)
	if not model:IsA("Model") then
		return nil, nil
	end

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil, nil
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return nil, nil
	end

	return humanoid, root
end

--[[
	Walks up from a part to the character model that owns it.
]]
local function modelFromPart(part: BasePart): Model?
	local current: Instance? = part

	while current do
		if current:IsA("Model") then
			local humanoid = current:FindFirstChildOfClass("Humanoid")
			if humanoid then
				return current
			end
		end

		current = current.Parent
	end

	return nil
end

--[[
	True if there is a clear line from a to b (no wall in between).
]]
local function hasLineOfSight(ignore: { Instance }, from: Vector3, to: Vector3): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true

	local direction = to - from
	local result = Workspace:Raycast(from, direction, params)

	-- Nothing in the way, or the first thing we hit is close to the target.
	if not result then
		return true
	end

	return result.Distance >= direction.Magnitude - 1.5
end

--[[
	Draws a translucent red box so you can see exactly where a hitbox is.
]]
local function drawDebugBox(cframe: CFrame, size: Vector3)
	local part = Instance.new("Part")
	part.Name = "DebugHitbox"
	part.Size = size
	part.CFrame = cframe
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = Color3.fromRGB(255, 60, 60)
	part.Transparency = 0.75
	part.Parent = Workspace

	task.delay(0.35, function()
		if part.Parent then
			part:Destroy()
		end
	end)
end

-- ==========================================================================
-- Main query
-- ==========================================================================

--[[
	Finds every valid character inside the move's hitbox.

	@param attacker  the character performing the move
	@param options   the hitbox description from Config.Moves[id]
	@return          a list of HitInfo, nearest first
]]
function HitboxService.query(attacker: Model, options: HitboxOptions): { HitInfo }
	local attackerHumanoid, attackerRoot = getCharacterParts(attacker)

	if not attackerHumanoid or not attackerRoot then
		return {}
	end

	local rootCFrame = attackerRoot.CFrame
	local lookDirection = rootCFrame.LookVector

	-- Centre the box in front of the chest.
	local boxCFrame = CFrame.lookAt(
		attackerRoot.Position + lookDirection * options.forwardOffset + Vector3.new(0, 0.6, 0),
		attackerRoot.Position + lookDirection * (options.forwardOffset + 1) + Vector3.new(0, 0.6, 0)
	)

	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	overlapParams.FilterDescendantsInstances = { attacker }
	overlapParams.MaxParts = 60

	if Config.Debug.Hitboxes then
		drawDebugBox(boxCFrame, options.size)
	end

	local parts = Workspace:GetPartBoundsInBox(boxCFrame, options.size, overlapParams)

	local seen: { [Model]: boolean } = {}
	local hits: { HitInfo } = {}

	-- Everything we should not raycast through: both characters.
	local ignore: { Instance } = { attacker }

	if options.ignoreList then
		for _, instance in ipairs(options.ignoreList) do
			table.insert(ignore, instance)
		end
	end

	for _, part in ipairs(parts) do
		if part:IsA("BasePart") and part.CanCollide ~= false then
			local model = modelFromPart(part)

			if model and model ~= attacker and not seen[model] then
				local humanoid, targetRoot = getCharacterParts(model)

				if humanoid and targetRoot then
					local isPlayer = game:GetService("Players"):GetPlayerFromCharacter(model) ~= nil

					local allowPlayers = if options.allowPlayers == nil then true else options.allowPlayers
					local friendlyFire = if options.friendlyFire == nil then false else options.friendlyFire

					local blocked = false

					if isPlayer and not allowPlayers then
						blocked = true
					end

					-- Team check only applies between two players.
					if not blocked and isPlayer and not friendlyFire then
						local attackerPlayer = game:GetService("Players"):GetPlayerFromCharacter(attacker)
						local targetPlayer = game:GetService("Players"):GetPlayerFromCharacter(model)

						if attackerPlayer and targetPlayer then
							if attackerPlayer.Team ~= nil and attackerPlayer.Team == targetPlayer.Team then
								blocked = true
							end
						end
					end

					if not blocked then
						local distance = (targetRoot.Position - attackerRoot.Position).Magnitude

						if distance <= options.range then
							-- Line of sight: ignore both characters so we test the world.
							local lineOfSight = hasLineOfSight(
								{ attacker, model },
								attackerRoot.Position + Vector3.new(0, 0.6, 0),
								targetRoot.Position
							)

							if lineOfSight then
								seen[model] = true

								table.insert(hits, {
									target = model,
									humanoid = humanoid,
									rootPart = targetRoot,
									position = targetRoot.Position,
									normal = lookDirection,
									distance = distance,
								})
							end
						end
					end
				end
			end
		end
	end

	-- Nearest first, which is what combat wants.
	table.sort(hits, function(a, b)
		return a.distance < b.distance
	end)

	return hits
end

--[[
	Returns the single best target for a move, or nil.
]]
function HitboxService.queryOne(attacker: Model, options: HitboxOptions): HitInfo?
	local hits = HitboxService.query(attacker, options)

	return hits[1]
end

-- ==========================================================================
-- Aim assist helper (used by the server to turn the attacker)
-- ==========================================================================

--[[
	Collects every character model under Workspace, at any depth.

	This matters: the combo dummies live in Workspace/ComboDummies, so a plain
	Workspace:GetChildren() would never find them (and the finisher could never
	target the practice dummy).
]]
function HitboxService.getAllCharacters(): { Model }
	local characters: { Model } = {}

	local function scan(container: Instance)
		for _, child in ipairs(container:GetChildren()) do
			if child:IsA("Model") and child:FindFirstChildOfClass("Humanoid") then
				table.insert(characters, child)
			elseif child:IsA("Folder") or child:IsA("Model") then
				-- Recurse into folders (ComboDummies, CombatCraters, ...) and
				-- models purely as containers, so nested rigs are found.
				scan(child)
			end
		end
	end

	scan(Workspace)

	return characters
end

--[[
	Finds the nearest valid enemy within a cone in front of the attacker.

	@param attacker  the attacker's character
	@param range     how far to search
	@param coneDeg   half-angle of the cone
]]
function HitboxService.findAimTarget(attacker: Model, range: number, coneDeg: number): Model?
	local attackerHumanoid, attackerRoot = getCharacterParts(attacker)

	if not attackerHumanoid or not attackerRoot then
		return nil
	end

	local origin = attackerRoot.Position
	local forward = attackerRoot.CFrame.LookVector
	local best: Model? = nil
	local bestDistance = math.huge

	for _, model in ipairs(HitboxService.getAllCharacters()) do
		if model ~= attacker then
			local humanoid, root = getCharacterParts(model)

			if humanoid and root then
				local offset = root.Position - origin
				local flatOffset = Vector3.new(offset.X, 0, offset.Z)
				local distance = flatOffset.Magnitude

				if distance > 0.1 and distance <= range then
					local flatForward = Vector3.new(forward.X, 0, forward.Z).Unit
					local unitOffset = flatOffset.Unit

					local angle = math.deg(math.acos(math.clamp(flatForward:Dot(unitOffset), -1, 1)))

					if angle <= coneDeg and distance < bestDistance then
						best = model
						bestDistance = distance
					end
				end
			end
		end
	end

	return best
end

return HitboxService
