--!strict
--[[
	KnifeServer
	============
	Server-authoritative hit resolution for the blue-jelly knife.

	The client only *says* "I swung". Everything that matters happens here:

	  • rate limiting        - a player cannot swing faster than Config allows
	  • distance validation  - the attacker must really be near the target
	  • self-hit prevention  - you can never damage your own humanoid
	  • friendly fire check  - teammates are skipped unless Config allows it
	  • hitbox sweep         - the server raycasts, the client is not trusted
	  • damage               - applied once per swing per victim

	The server then tells the attacker's client where it hit so the client
	can spawn the splat and shake.

	Rojo: ServerScriptService/KnifeServer.server.lua -> Script "KnifeServer"
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local GAMEPLAY = Config.Gameplay
local ANIM = Config.Animations

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local AttackRequest = Remotes:WaitForChild("AttackRequest") :: RemoteEvent

-- HitConfirmed is what the client listens to for splat + shake.
local hitConfirmed: RemoteEvent
local existing = Remotes:FindFirstChild("HitConfirmed")

if existing and existing:IsA("RemoteEvent") then
	hitConfirmed = existing
else
	local remote = Instance.new("RemoteEvent")
	remote.Name = "HitConfirmed"
	remote.Parent = Remotes
	hitConfirmed = remote
end

-- ==========================================================================
-- Rate limiting
-- ==========================================================================

-- Last accepted swing per player, in os.clock() time.
local lastSwingAt: { [Player]: number } = {}
-- Simple violation counter used to log (and could throttle) spammers.
local violations: { [Player]: number } = {}

local function playerCharacter(player: Player): (Model?, Humanoid?, BasePart?)
	local character = player.Character
	if not character then
		return nil, nil, nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?

	if not humanoid or not root then
		return character, nil, nil
	end

	return character, humanoid, root
end

-- ==========================================================================
-- Team check
-- ==========================================================================

local function sameTeam(a: Player, b: Player): boolean
	if a.Team == nil or b.Team == nil then
		return false
	end
	return a.Team == b.Team
end

-- ==========================================================================
-- Hitbox
-- ==========================================================================

--[[
	Sweeps a sphere along the swing direction from the attacker's chest and
	returns the first valid humanoid that is not the attacker.

	We raycast a fan of directions to approximate a slash arc, which is both
	cheap and resistant to the client lying about its position.
]]
local function findTarget(
	attacker: Player,
	character: Model,
	origin: Vector3,
	direction: Vector3
): (Humanoid?, Vector3?, Vector3?)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.IgnoreWater = true

	-- Flatten the aim and fan it out a little for a slashing arc.
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude < 0.01 then
		flat = Vector3.new(0, 0, -1)
	end
	flat = flat.Unit

	local bestHumanoid: Humanoid? = nil
	local bestPosition: Vector3? = nil
	local bestNormal: Vector3? = nil
	local bestDistance = math.huge

	local spreadAngles = { 0, -12, 12, -24, 24 }

	for _, angle in ipairs(spreadAngles) do
		local dir = (CFrame.Angles(0, math.rad(angle), 0) * flat).Unit
		local result = Workspace:Raycast(origin, dir * GAMEPLAY.Reach, params)

		if result then
			local hitPart = result.Instance
			local model = hitPart:FindFirstAncestorOfClass("Model")

			if model then
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				local hitRoot = model:FindFirstChild("HumanoidRootPart") :: BasePart?

				if humanoid and humanoid.Health > 0 and hitRoot and model ~= character then
					local hitPlayer = Players:GetPlayerFromCharacter(model)

					local isSelf = hitPlayer == attacker
					local isFriendly = hitPlayer ~= nil and not GAMEPLAY.FriendlyFire and sameTeam(attacker, hitPlayer)

					if not isSelf and not isFriendly then
						local distance = (hitRoot.Position - origin).Magnitude

						-- Validate the target is genuinely in reach, not just
						-- visually overlapping on the client.
						if distance <= GAMEPLAY.Reach + GAMEPLAY.HitRadius and distance < bestDistance then
							bestHumanoid = humanoid
							bestPosition = result.Position
							bestNormal = result.Normal
							bestDistance = distance
						end
					end
				end
			end
		end
	end

	return bestHumanoid, bestPosition, bestNormal
end

-- ==========================================================================
-- Attack handling
-- ==========================================================================

local function onAttackRequest(player: Player, payload: any)
	-- ---- basic payload validation ---------------------------------------
	if type(payload) ~= "table" then
		return
	end

	local combo = tonumber(payload.combo)
	if not combo or combo < 1 or combo > #ANIM.Attacks then
		combo = 1
	end

	-- ---- rate limit ------------------------------------------------------
	local now = os.clock()
	local last = lastSwingAt[player]

	-- `last == nil` means this player has never swung; treat that as allowed.
	-- Using `or 0` here would swallow the first swing on a freshly started
	-- server, where os.clock() is still close to zero.
	if last ~= nil and now - last < GAMEPLAY.MinAttackInterval then
		violations[player] = (violations[player] or 0) + 1
		return
	end

	lastSwingAt[player] = now

	-- ---- character validation -------------------------------------------
	local character, humanoid, root = playerCharacter(player)

	if not character or not humanoid or not root then
		return
	end

	if humanoid.Health <= 0 then
		return
	end

	-- ---- where is the player aiming? ------------------------------------
	local aim: Vector3

	local rawDirection = payload.direction

	if typeof(rawDirection) == "Vector3" then
		local vector = rawDirection :: Vector3

		-- Validate BEFORE normalising: an exploiter can send NaN or gigantic
		-- components, and .Unit on those produces NaN that propagates silently
		-- through the raycast. Check each component is finite and sane.
		local components = { vector.X, vector.Y, vector.Z }
		local valid = true

		for _, component in ipairs(components) do
			if component ~= component or component == math.huge or component == -math.huge then
				valid = false
			end
		end

		local magnitude = vector.Magnitude

		if valid and magnitude > 0.01 and magnitude < 1000 then
			aim = vector.Unit
		else
			aim = root.CFrame.LookVector
		end
	else
		-- Fall back to the character's facing if the client sent nonsense.
		aim = root.CFrame.LookVector
	end

	-- ---- hitbox ----------------------------------------------------------
	local origin = (root :: BasePart).Position + Vector3.new(0, 1.5, 0)
	local target, hitPosition, hitNormal = findTarget(player, character, origin, aim)

	if not target or not hitPosition then
		return
	end

	-- ---- damage ----------------------------------------------------------
	local attackData = ANIM.Attacks[combo]
	local damage = attackData.Damage * GAMEPLAY.DamageMultiplier

	-- If the target has a ForceField (spawn protection) skip the hit.
	local targetCharacter = target.Parent :: Model?
	local forceField = targetCharacter and targetCharacter:FindFirstChildOfClass("ForceField")

	if forceField then
		return
	end

	target:TakeDamage(damage)

	-- ---- tell the attacker so it can play the splat ----------------------
	hitConfirmed:FireClient(player, hitPosition, hitNormal)
end

AttackRequest.OnServerEvent:Connect(onAttackRequest)

-- ==========================================================================
-- Cleanup on leave
-- ==========================================================================

Players.PlayerRemoving:Connect(function(player)
	lastSwingAt[player] = nil
	violations[player] = nil
end)

-- ==========================================================================
-- Optional: a starter knife so it works the moment you press Play
-- ==========================================================================

--[[
	Hands every player a Tool on spawn. The Tool is only a marker: the actual
	knife is a viewmodel, so the Tool stays transparent and uncollidable.
	Set Config.Gameplay.GiveStarterKnife = false if you want to grant it
	manually from your own inventory system.
]]
local function giveStarterKnife(player: Player, character: Model)
	if not GAMEPLAY.GiveStarterKnife then
		return
	end

	local backpack = player:FindFirstChildOfClass("Backpack")
	if not backpack then
		return
	end

	-- Don't stack duplicates on respawn.
	if backpack:FindFirstChild("JellyKnife") then
		return
	end

	local tool = Instance.new("Tool")
	tool.Name = "JellyKnife"
	tool.RequiresHandle = false
	tool.CanBeDropped = false
	tool.ToolTip = "Blue Jelly Knife"
	tool.Parent = backpack

	-- Auto-equip once so the knife is immediately visible.
	task.defer(function()
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid:EquipTool(tool)
		end
	end)
end

Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function(character)
		task.wait(0.2)
		giveStarterKnife(player, character)
	end)
end)

for _, player in ipairs(Players:GetPlayers()) do
	if player.Character then
		task.spawn(function()
			task.wait(0.2)
			giveStarterKnife(player, player.Character :: Model)
		end)
	end
end
