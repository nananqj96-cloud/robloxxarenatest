--!strict
--[[
	CombatService
	==============
	The server brain. One script starts everything:

	  • creates the remotes (via CombatRemotes)
	  • owns the player combat records (via ComboService)
	  • validates every attack request and runs the hitbox (HitboxService)
	  • applies damage + knockback, respecting block/dummy rules
	  • tracks combos and the finisher unlock (server-side only)
	  • drives the finisher (FinisherService)
	  • broadcasts VFX / sound / camera events to clients

	SECURITY MODEL
	The client is only allowed to say "I pressed button for move X". Everything
	that matters — cooldown, range, line of sight, combo counting, finisher
	unlock, damage — is computed here. Every remote handler validates argument
	types before touching them.

	Rojo: ServerScriptService/Combat/CombatService.server.lua -> Script
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local CombatRemotes = require(Shared:WaitForChild("CombatRemotes"))

local Remotes = CombatRemotes.get()

local HitboxService = require(script.Parent:WaitForChild("HitboxService"))
local ComboService = require(script.Parent:WaitForChild("ComboService"))
local FinisherService = require(script.Parent:WaitForChild("FinisherService"))
local CraterService = require(script.Parent:WaitForChild("CraterService"))
local DummyService = require(script.Parent:WaitForChild("DummyService"))

-- ==========================================================================
-- Services that can refer back to each other
-- ==========================================================================

-- CombatService and DummyService form a cycle (CombatService tells the dummy
-- about hits; the dummy needs to report hits back). We break it by injecting
-- callbacks after both are loaded, instead of requiring each other.
DummyService.setCombatCallbacks({
	applyHit = function(target: Model, damage: number, moveId: string, position: Vector3)
		-- Handled below in applyDamageToTarget.
	end,
})

-- ==========================================================================
-- Small helpers
-- ==========================================================================

local function getCharacterParts(character: Model?): (Humanoid?, BasePart?)
	if not character then
		return nil, nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")

	if not humanoid or humanoid.Health <= 0 then
		return nil, nil
	end

	local root = character:FindFirstChild("HumanoidRootPart")

	if not root or not root:IsA("BasePart") then
		return nil, nil
	end

	return humanoid, root
end

--[[
	True if the given model is one of our combo dummies.
]]
local function isDummy(model: Model): boolean
	return model:GetAttribute("IsComboDummy") == true
end

--[[
	True while the model is blocking (attribute set by the client's Block
	request and validated here).
]]
local function isBlocking(model: Model): boolean
	return model:GetAttribute("Blocking") == true
end

-- ==========================================================================
-- Damage
-- ==========================================================================

--[[
	Applies one hit to one target.

	Handles three target kinds:
	  • the combo dummy  -> never dies, shows a reaction, tracks stats
	  • another player   -> normal damage, respects block
	  • any other NPC    -> normal damage

	@return true if damage was applied
]]
local function applyDamageToTarget(
	attacker: Player,
	attackerCharacter: Model,
	target: Model,
	targetHumanoid: Humanoid,
	targetRoot: BasePart,
	moveId: string,
	damage: number,
	knockback: number,
	impactPosition: Vector3,
	normal: Vector3,
	extra: { launchVelocity: number?, comboIndex: number? }?
): boolean
	if targetHumanoid.Health <= 0 then
		return false
	end

	-- ---- blocking ---------------------------------------------------------
	local blocked = isBlocking(target)

	if blocked then
		damage = damage * Config.Moves.Block.DamageMultiplier
		knockback = knockback * Config.Moves.Block.KnockbackMultiplier
	end

	-- ---- dummy special case ----------------------------------------------
	if isDummy(target) then
		-- The dummy never dies and never ragdolls; it only reacts.
		DummyService.registerHit(target, damage, moveId)
		targetHumanoid.Health = targetHumanoid.MaxHealth

		if not Config.Dummy.Anchored then
			local direction = targetRoot.Position - impactPosition
			direction = Vector3.new(direction.X, 0, direction.Z)

			if direction.Magnitude > 0.01 then
				direction = direction.Unit
			else
				direction = Vector3.new(0, 0, -1)
			end

			if extra and extra.launchVelocity then
				targetRoot.AssemblyLinearVelocity = direction * knockback * 0.4
					+ Vector3.new(0, extra.launchVelocity, 0)
			else
				targetRoot.AssemblyLinearVelocity = direction * knockback
			end
		end
	else
		-- ---- normal damage -------------------------------------------------
		local finalDamage = math.min(damage, targetHumanoid.Health)
		targetHumanoid:TakeDamage(finalDamage)

		if targetRoot and targetHumanoid.Health > 0 then
			local direction = targetRoot.Position - impactPosition
			direction = Vector3.new(direction.X, 0, direction.Z)

			if direction.Magnitude > 0.01 then
				direction = direction.Unit
			else
				direction = Vector3.new(0, 0, -1)
			end

			local launch = if extra and extra.launchVelocity then extra.launchVelocity else 0
			targetRoot.AssemblyLinearVelocity = direction * knockback + Vector3.new(0, launch, 0)
		end
	end

	-- ---- notify every client ---------------------------------------------
	local comboComplete = false

	if Config.Moves[moveId] and (Config.Moves[moveId] :: any).IsComboMove then
		local _, completed = ComboService.registerComboHit(attacker)
		comboComplete = completed
	end

	if Config.Debug.Hits then
		print(("[Combat] %s hit %s with %s for %d (blocked=%s)"):format(
			attacker.Name,
			target.Name,
			moveId,
			damage,
			tostring(blocked)
		))
	end

	Remotes.HitBroadcast:FireAllClients({
		position = impactPosition,
		normal = normal,
		move = moveId,
		damage = damage,
		blocked = blocked,
		comboComplete = comboComplete,
		comboIndex = extra and extra.comboIndex or 1,
		attacker = attacker,
		target = target,
	})

	return true
end

-- ==========================================================================
-- Move execution
-- ==========================================================================

--[[
	Looks up the move config by id, guarding against bad client input.
]]
local function getMoveConfig(moveId: string): any
	local move = (Config.Moves :: any)[moveId]

	-- The finisher is handled separately.
	if moveId == "Finisher" then
		return nil
	end

	if type(move) ~= "table" then
		return nil
	end

	return move
end

--[[
	Runs an attack move: validate, hitbox, damage, state.
]]
local function performMove(player: Player, moveId: string, comboIndexHint: number?)
	local character = player.Character
	local humanoid, root = getCharacterParts(character)

	if not humanoid or not root or not character then
		return
	end

	if not ComboService.canAct(player) then
		return
	end

	local move = getMoveConfig(moveId)

	if not move then
		return
	end

	-- Per-move cooldown.
	if not ComboService.consumeCooldown(player, move.Cooldown) then
		return
	end

	-- ---- aim assist: turn toward the nearest enemy ----------------------
	if Config.Combat.AimAssist.Enabled and move.HitboxSize ~= Vector3.zero then
		local aimTarget = HitboxService.findAimTarget(
			character,
			Config.Combat.AimAssist.Range,
			Config.Combat.AimAssist.ConeDegrees
		)

		if aimTarget then
			local aimRoot = aimTarget:FindFirstChild("HumanoidRootPart")

			if aimRoot and aimRoot:IsA("BasePart") then
				local flat = Vector3.new(aimRoot.Position.X, root.Position.Y, aimRoot.Position.Z)
				root.CFrame = CFrame.lookAt(root.Position, flat)
			end
		end
	end

	-- ---- pick the damage for this combo step -----------------------------
	local comboIndex = comboIndexHint or 1

	if move.IsComboMove then
		local record = ComboService.get(player)
		-- Continue the chain if we are still inside the window.
		if os.clock() - record.lastHitAt > Config.Combat.ComboWindow then
			comboIndex = 1
		else
			comboIndex = math.clamp(record.comboIndex + 1, 1, #move.Damage)
		end
	else
		comboIndex = 1
	end

	-- Punch stores a per-step table; the other moves store a single number.
	local damage: number
	local knockback: number

	if type(move.Damage) == "table" then
		damage = (move.Damage :: { number })[comboIndex] or 1
	else
		damage = move.Damage :: number
	end

	if type(move.Knockback) == "table" then
		knockback = (move.Knockback :: { number })[comboIndex] or 0
	else
		knockback = (move.Knockback :: number) or 0
	end

	-- ---- broadcast the animation so everyone sees it ---------------------
	Remotes.MoveBroadcast:FireAllClients({
		character = character,
		move = moveId,
		comboIndex = comboIndex,
	})

	-- ---- state -----------------------------------------------------------
	local totalTime = 0.45

	if moveId == "Heavy" then
		totalTime = 0.75
	elseif moveId == "Uppercut" then
		totalTime = 0.6
	elseif moveId == "Dash" then
		totalTime = move.Duration or 0.2
	end

	ComboService.enterTimedState(player, "Attacking", totalTime)

	-- ---- lunge -----------------------------------------------------------
	if Config.Combat.Lunge.Enabled and move.HitboxSize ~= Vector3.zero then
		root.AssemblyLinearVelocity = root.CFrame.LookVector * Config.Combat.Lunge.Speed
	end

	-- ---- self hop for the uppercut --------------------------------------
	if moveId == "Uppercut" and move.SelfHopVelocity then
		root.AssemblyLinearVelocity = root.AssemblyLinearVelocity
			+ Vector3.new(0, move.SelfHopVelocity, 0)
	end

	-- ---- dash ------------------------------------------------------------
	if moveId == "Dash" then
		local direction = humanoid.MoveDirection

		if direction.Magnitude < 0.1 then
			direction = root.CFrame.LookVector
		end

		root.AssemblyLinearVelocity = direction.Unit * (move.Speed or 70)

		-- Afterimages are a client visual; tell them to spawn them.
		Remotes.MoveBroadcast:FireAllClients({
			character = character,
			move = "DashAfterimage",
			comboIndex = 1,
		})

		return
	end

	-- ---- hitbox (after the windup, so the hit lands on the strike) -------
	local windup = 0.12

	if move.ChargeTime then
		windup = move.ChargeTime
	elseif moveId == "Uppercut" then
		windup = 0.18
	end

	task.delay(windup, function()
		-- Re-validate: the player may have died or left during the windup.
		local liveCharacter = player.Character

		if not liveCharacter or liveCharacter ~= character then
			return
		end

		local liveHumanoid, liveRoot = getCharacterParts(liveCharacter)

		if not liveHumanoid or not liveRoot then
			return
		end

		if not ComboService.canAct(player) then
			return
		end

		local hits = HitboxService.query(liveCharacter, {
			size = move.HitboxSize,
			forwardOffset = Config.Combat.HitboxForwardOffset,
			range = move.Range,
			allowPlayers = Config.Finisher.AllowPlayerTargets,
			friendlyFire = false,
		})

		-- One target per swing keeps combos readable and prevents double hits.
		local hit = hits[1]

		if not hit then
			return
		end

		applyDamageToTarget(
			player,
			liveCharacter,
			hit.target,
			hit.humanoid,
			hit.rootPart,
			moveId,
			damage,
			knockback,
			hit.position,
			hit.normal,
			{
				launchVelocity = move.LaunchVelocity,
				comboIndex = comboIndex,
			}
		)
	end)
end

-- ==========================================================================
-- Remote handlers
-- ==========================================================================

Remotes.AttackRequest.OnServerEvent:Connect(function(player: Player, payload: any)
	-- ---- validate the payload shape --------------------------------------
	if type(payload) ~= "table" then
		return
	end

	local moveId = payload.move

	if type(moveId) ~= "string" then
		return
	end

	-- ---- rate limit ------------------------------------------------------
	if not ComboService.allowRequest(player) then
		return
	end

	-- ---- finisher is its own path ----------------------------------------
	if moveId == "Finisher" then
		if not Config.Finisher.AllowPlayerTargets then
			return
		end

		local started = FinisherService.tryPerform(player)

		if not started then
			Remotes.Notice:FireClient(player, "No target in range")
		end

		return
	end

	-- ---- ordinary moves --------------------------------------------------
	if moveId == "Block" then
		return -- handled by BlockRequest
	end

	performMove(player, moveId, tonumber(payload.comboIndex))
end)

Remotes.BlockRequest.OnServerEvent:Connect(function(player: Player, isBlocking: any)
	if type(isBlocking) ~= "boolean" then
		return
	end

	local character = player.Character

	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")

	if not humanoid or humanoid.Health <= 0 then
		return
	end

	-- Cannot block mid-attack.
	local record = ComboService.get(player)

	if isBlocking and record.state == "Attacking" then
		return
	end

	character:SetAttribute("Blocking", isBlocking)

	if isBlocking then
		ComboService.enterTimedState(player, "Blocking", 0.25)
	end
end)

-- ==========================================================================
-- Player lifecycle
-- ==========================================================================

local function onPlayerAdded(player: Player)
	ComboService.setupPlayer(player)

	player.CharacterAdded:Connect(function(character: Model)
		-- A fresh character must never inherit leftover combat state.
		local humanoid = character:WaitForChild("Humanoid", 10)

		if humanoid and humanoid:IsA("Humanoid") then
			humanoid.Died:Connect(function()
				character:SetAttribute("Blocking", false)
			end)
		end
	end)
end

local function onPlayerRemoving(player: Player)
	ComboService.removePlayer(player)
	FinisherService.abort(player, "player left")
end

for _, player in ipairs(Players:GetPlayers()) do
	onPlayerAdded(player)
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)

-- ==========================================================================
-- Toolbox for other server modules
-- ==========================================================================

-- Shared through _G so DummyService can call back without a circular require.
_G.CombatService = {
	getCharacterParts = getCharacterParts,
	isDummy = isDummy,
	applyDamageToTarget = applyDamageToTarget,
	Remotes = Remotes,
	ComboService = ComboService,
}

-- ==========================================================================
-- Boot the sub-services
-- ==========================================================================

FinisherService.start()

if Config.Dummy.Enabled then
	DummyService.start()
end

print("[Combat] Server combat system online")
