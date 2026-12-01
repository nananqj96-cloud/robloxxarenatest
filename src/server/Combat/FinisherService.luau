--!strict
--[[
	FinisherService
	================
	The cinematic finisher, run entirely on the SERVER so every player sees
	the same thing and nobody can fake it.

	Sequence
	  1. Validate: finisher ready, cooldown, target in range and in front.
	  2. Lock both the player and the target (no movement, no interruption).
	  3. Turn the player to face the target.
	  4. Eyes flash (neon parts on the head) + camera close-up broadcast.
	  5. Crouch, then a controlled high jump toward the target's position.
	  6. Dive at the target.
	  7. Impact: damage, hit stop, crater, knockback, VFX broadcast.
	  8. Recovery: restore everything, lock the finisher again.

	ROBUSTNESS (this matters most)
	Every exit path — success, death, target destroyed, player leaving, or an
	unexpected error — runs the same cleanup exactly once. The cleanup is
	idempotent, so a double call cannot break anything.

	Rojo: ServerScriptService/Combat/FinisherService.lua -> ModuleScript
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local CombatRemotes = require(Shared:WaitForChild("CombatRemotes"))

local FIN = Config.Finisher
local TIMES = FIN.Times

local CraterService = require(script.Parent:WaitForChild("CraterService"))
local ComboService = require(script.Parent:WaitForChild("ComboService"))
local HitboxService = require(script.Parent:WaitForChild("HitboxService"))

local FinisherService = {}

-- Active sequences, so cleanup can find them.
type Sequence = {
	player: Player,
	character: Model,
	target: Model,
	targetHumanoid: Humanoid,
	impactPosition: Vector3,
	finished: boolean,
	maid: any,
	-- things created by the sequence that must always be removed
	eyeParts: { BasePart },
	heldParts: { BasePart },
	bodyVelocity: LinearVelocity?,
	align: AlignOrientation?,
	humanoidPlatformStand: boolean,
}

local activeSequences: { [Player]: Sequence } = {}
local Maid = require(Shared:WaitForChild("Maid"))

-- ==========================================================================
-- Helpers
-- ==========================================================================

local function getHumanoidAndRoot(model: Model): (Humanoid?, BasePart?)
	if not model or not model.Parent then
		return nil, nil
	end

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")

	if humanoid and humanoid.Health <= 0 then
		return nil, nil
	end

	if not root or not root:IsA("BasePart") then
		return nil, nil
	end

	return humanoid, root
end

--[[
	Freezes a humanoid in place without ragdolling or killing it.
	PlatformStand keeps the rig upright and stops the animate script fighting
	our procedural poses.
]]
local function freezeHumanoid(humanoid: Humanoid)
	humanoid.PlatformStand = true
	humanoid.AutoRotate = false
end

local function unfreezeHumanoid(humanoid: Humanoid)
	if humanoid and humanoid.Parent then
		humanoid.PlatformStand = false
		humanoid.AutoRotate = true
	end
end

--[[
	Turns a character to face a world position, smoothly.
]]
local function facePosition(rootPart: BasePart, position: Vector3, duration: number)
	local flat = Vector3.new(position.X, rootPart.Position.Y, position.Z)
	local targetCFrame = CFrame.lookAt(rootPart.Position, flat)

	TweenService:Create(
		rootPart,
		TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = targetCFrame }
	):Play()
end

-- ==========================================================================
-- Cleanup
-- ==========================================================================

--[[
	Restores every side effect of the sequence. Safe to call more than once.
]]
local function cleanup(sequence: Sequence, reason: string?)
	if sequence.finished then
		return
	end
	sequence.finished = true

	local player = sequence.player

	if Config.Debug.States then
		print(("[Finisher] cleanup for %s (%s)"):format(player.Name, reason or "done"))
	end

	-- Remove eyes.
	for _, part in ipairs(sequence.eyeParts) do
		pcall(function()
			if part.Parent then
				part:Destroy()
			end
		end)
	end
	table.clear(sequence.eyeParts)

	-- Remove any held / helper parts.
	for _, part in ipairs(sequence.heldParts) do
		pcall(function()
			if part.Parent then
				part:Destroy()
			end
		end)
	end
	table.clear(sequence.heldParts)

	-- Stop physics helpers.
	if sequence.bodyVelocity then
		pcall(function()
			sequence.bodyVelocity:Destroy()
		end)
		sequence.bodyVelocity = nil
	end

	if sequence.align then
		pcall(function()
			sequence.align:Destroy()
		end)
		sequence.align = nil
	end

	-- Restore the character.
	local character = sequence.character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")

	if humanoid and humanoid.Parent then
		pcall(function()
			unfreezeHumanoid(humanoid)
			humanoid.WalkSpeed = 16
			humanoid.JumpPower = 50
		end)
	end

	-- Restore the target.
	if sequence.targetHumanoid and sequence.targetHumanoid.Parent then
		pcall(function()
			unfreezeHumanoid(sequence.targetHumanoid)
		end)
	end

	-- Unlock the player through the state machine. This MUST happen even if
	-- everything above failed, otherwise the player is stuck in "Finisher".
	if player.Parent then
		pcall(function()
			ComboService.setFinisherLock(player, false)
			ComboService.resetPlayer(player)
		end)
	end

	activeSequences[player] = nil

	-- Tell clients to restore their cameras. Wrapped: a missing remote must not
	-- prevent the unlock above from taking effect.
	pcall(function()
		local remotes = CombatRemotes.get()
		remotes.FinisherImpact:FireAllClients({
			phase = "cleanup",
			player = player,
			impactPosition = sequence.impactPosition,
		})
	end)

	if sequence.maid then
		pcall(function()
			sequence.maid:clean()
		end)
	end
end

-- ==========================================================================
-- Eyes
-- ==========================================================================

--[[
	Builds two glowing eye planes on the character's head.
]]
local function createEyes(sequence: Sequence): { BasePart }
	local character = sequence.character
	local head = character:FindFirstChild("Head")

	if not head or not head:IsA("BasePart") then
		return {}
	end

	local parts: { BasePart } = {}
	local size = FIN.EyeSize

	for side = -1, 1, 2 do
		local eye = Instance.new("Part")
		eye.Name = "FinisherEye"
		eye.Size = size
		eye.Anchored = false
		eye.CanCollide = false
		eye.CanQuery = false
		eye.CanTouch = false
		eye.CastShadow = false
		eye.Massless = true
		eye.Material = Enum.Material.Neon
		eye.Color = FIN.EyeColor
		eye.Transparency = 0
		eye.CFrame = head.CFrame
			* CFrame.new(side * 0.19, 0.06, -0.5)
		eye.Parent = character

		-- Weld so it follows the head.
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = head
		weld.Part1 = eye
		weld.Parent = eye

		table.insert(parts, eye)
	end

	-- A point light between the eyes for the glow.
	local lightPart = Instance.new("Part")
	lightPart.Name = "FinisherEyeLight"
	lightPart.Size = Vector3.new(0.2, 0.2, 0.2)
	lightPart.Transparency = 1
	lightPart.Anchored = false
	lightPart.CanCollide = false
	lightPart.CanQuery = false
	lightPart.CanTouch = false
	lightPart.CastShadow = false
	lightPart.Massless = true
	lightPart.CFrame = head.CFrame * CFrame.new(0, 0.06, -0.6)
	lightPart.Parent = character

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = head
	weld.Part1 = lightPart
	weld.Parent = lightPart

	local light = Instance.new("PointLight")
	light.Color = FIN.EyeFlashColor
	light.Brightness = 0
	light.Range = 14
	light.Shadows = false
	light.Parent = lightPart

	table.insert(parts, lightPart)

	return parts
end

-- ==========================================================================
-- Physics helpers
-- ==========================================================================

--[[
	Launches a character along a straight line using LinearVelocity (the
	modern replacement for BodyVelocity).
]]
local function launch(rootPart: BasePart, velocity: Vector3): LinearVelocity
	local attachment = Instance.new("Attachment")
	attachment.Parent = rootPart

	local linear = Instance.new("LinearVelocity")
	linear.Attachment0 = attachment
	linear.MaxForce = math.huge
	linear.VectorVelocity = velocity
	linear.ForceLimitMode = Enum.ForceLimitMode.Magnitude
	linear.Parent = rootPart

	return linear
end

-- ==========================================================================
-- The sequence
-- ==========================================================================

local function runSequence(sequence: Sequence)
	local player = sequence.player
	local character = sequence.character
	local target = sequence.target
	local targetRoot = target:FindFirstChild("HumanoidRootPart") :: BasePart?
	local remotes = CombatRemotes.get()

	local humanoid, root = getHumanoidAndRoot(character)
	local targetHumanoid = sequence.targetHumanoid

	if not humanoid or not root or not targetRoot or not targetHumanoid then
		cleanup(sequence, "missing character")
		return
	end

	-- ---- 0. tell clients the cinematic is starting ----------------------
	remotes.FinisherBroadcast:FireAllClients({
		player = player,
		target = target,
		impactPosition = targetRoot.Position,
	})

	-- Slow the character down during the cinematic.
	humanoid.WalkSpeed = 0
	humanoid.JumpPower = 0

	-- ---- 1. turn to face the target -------------------------------------
	facePosition(root, targetRoot.Position, TIMES.TurnToTarget)
	task.wait(TIMES.TurnToTarget)

	if not character.Parent or humanoid.Health <= 0 then
		cleanup(sequence, "died during turn")
		return
	end

	-- ---- 2. eye flash ---------------------------------------------------
	sequence.eyeParts = createEyes(sequence)

	if #sequence.eyeParts > 0 then
		local light = sequence.eyeParts[#sequence.eyeParts]:FindFirstChildOfClass("PointLight")

		-- Strobe the eyes and the light.
		for pulse = 1, 4 do
			for _, part in ipairs(sequence.eyeParts) do
				if part:IsA("BasePart") and part.Material == Enum.Material.Neon then
					part.Color = if pulse % 2 == 0 then FIN.EyeFlashColor else FIN.EyeColor
				end
			end

			if light then
				light.Brightness = if pulse % 2 == 0 then 12 else 4
			end

			task.wait(TIMES.EyeFlash / 8)
		end

		if light then
			TweenService:Create(
				light,
				TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Brightness = 0 }
			):Play()
		end
	end

	-- ---- 3. crouch windup ------------------------------------------------
	if character.Parent then
		-- Pitch the root back slightly as a crouch substitute (procedural
		-- joints handle the arms; the root handles the body).
		TweenService:Create(
			root,
			TweenInfo.new(TIMES.Crouch, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ CFrame = root.CFrame * CFrame.new(0, -1.4, 0) }
		):Play()
	end

	task.wait(TIMES.Crouch)

	-- ---- 4. high jump ----------------------------------------------------
	local jumpTarget = targetRoot.Position
	local apex = jumpTarget + Vector3.new(0, FIN.JumpHeight, 0)

	-- Face the target again, we may have drifted during the crouch.
	root.CFrame = CFrame.lookAt(root.Position, Vector3.new(jumpTarget.X, root.Position.Y, jumpTarget.Z))

	-- Straight up to the apex using LinearVelocity.
	sequence.bodyVelocity = launch(root, Vector3.new(0, 210, 0))

	task.wait(TIMES.Launch)

	-- Steel the character into a dive pose while ascending: pitch forward.
	TweenService:Create(
		root,
		TweenInfo.new(TIMES.Ascend * 0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = CFrame.lookAt(apex, jumpTarget) }
	):Play()

	task.wait(TIMES.Ascend * 0.6)

	-- ---- 5. dive ---------------------------------------------------------
	if not character.Parent or humanoid.Health <= 0 then
		cleanup(sequence, "died mid-air")
		return
	end

	if sequence.bodyVelocity then
		sequence.bodyVelocity:Destroy()
		sequence.bodyVelocity = nil
	end

	-- Aim slightly above the target's root so the dive visibly connects.
	local diveAim = targetRoot.Position + Vector3.new(0, 2, 0)
	local diveDirection = (diveAim - root.Position)
	local diveDistance = diveDirection.Magnitude

	if diveDistance < 1 then
		diveDistance = 1
	end

	diveDirection = diveDirection.Unit

	-- Speed needed to cover the distance in TIMES.Dive.
	local diveSpeed = math.clamp(diveDistance / TIMES.Dive, 60, 900)

	sequence.bodyVelocity = launch(root, diveDirection * diveSpeed)

	-- Pitch the body head-first into the dive.
	TweenService:Create(
		root,
		TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = CFrame.lookAt(root.Position, root.Position + diveDirection) }
	):Play()

	task.wait(TIMES.Dive)

	-- ---- 6. impact -------------------------------------------------------
	local impactPosition = targetRoot.Position

	if sequence.bodyVelocity then
		sequence.bodyVelocity:Destroy()
		sequence.bodyVelocity = nil
	end

	-- Stop the character dead at the impact point.
	if character.Parent then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.CFrame = CFrame.lookAt(impactPosition + Vector3.new(0, 2.5, 0), impactPosition)
	end

	-- Damage the target (the dummy refuses to die, see DummyService).
	local targetPlayer = Players:GetPlayerFromCharacter(target)

	if targetHumanoid and targetHumanoid.Parent and targetHumanoid.Health > 0 then
		local neverDies = targetHumanoid:GetAttribute("NeverDie") == true

		if neverDies then
			-- Show the reaction without killing it.
			targetHumanoid.Health = targetHumanoid.MaxHealth
			target:SetAttribute("FinisherHitAt", os.clock())
		else
			targetHumanoid:TakeDamage(math.min(FIN.Damage, math.max(targetHumanoid.Health - 1, 1)))

			-- Knock the target away.
			local knockDirection = (impactPosition - root.Position)
			knockDirection = Vector3.new(knockDirection.X, 0, knockDirection.Z)

			if knockDirection.Magnitude > 0.01 then
				knockDirection = knockDirection.Unit
			else
				knockDirection = Vector3.new(0, 0, -1)
			end

			local targetRootPart = target:FindFirstChild("HumanoidRootPart") :: BasePart?

			if targetRootPart then
				targetRootPart.AssemblyLinearVelocity = knockDirection * FIN.Knockback + Vector3.new(0, 24, 0)
			end
		end
	end

	-- Tell every client to play the impact VFX + camera reaction.
	remotes.FinisherImpact:FireAllClients({
		phase = "impact",
		player = player,
		target = target,
		impactPosition = impactPosition,
	})

	-- Crater on the server so everyone sees it.
	local groundPosition = Vector3.new(impactPosition.X, impactPosition.Y - 2.5, impactPosition.Z)

	-- The crater is purely cosmetic: if it fails the cinematic must still
	-- complete. Warn so the failure is visible instead of silent.
	local craterOk, craterErr = pcall(CraterService.create, groundPosition)

	if not craterOk then
		warn(("[Finisher] crater failed: %s"):format(tostring(craterErr)))
	end

	if targetPlayer then
		-- Another player got finished; give them the normal hit reaction.
		ComboService.resetPlayer(targetPlayer)
	end

	-- Hit stop: hold everything still.
	task.wait(FIN.HitStop)

	-- ---- 7. recovery -----------------------------------------------------
	if character.Parent then
		-- Land the character on the ground beside the target.
		local landPosition = Vector3.new(impactPosition.X, impactPosition.Y, impactPosition.Z)
		root.CFrame = CFrame.lookAt(landPosition + Vector3.new(0, 3, 0), landPosition)
	end

	task.wait(TIMES.Recovery)

	cleanup(sequence, "completed")
end

-- ==========================================================================
-- Public API
-- ==========================================================================

--[[
	Attempts to run the finisher for a player.

	@return true if the cinematic started
]]
function FinisherService.tryPerform(player: Player): boolean
	-- One sequence per player at a time.
	if activeSequences[player] then
		return false
	end

	local character = player.Character

	if not character then
		return false
	end

	local humanoid, root = getHumanoidAndRoot(character)

	if not humanoid or not root then
		return false
	end

	if not ComboService.isFinisherReady(player) then
		return false
	end

	-- Find a target in front of the player, within range.
	local target = HitboxService.findAimTarget(character, FIN.Range, FIN.ConeDegrees)

	if not target then
		return false
	end

	local targetHumanoid = target:FindFirstChildOfClass("Humanoid")

	if not targetHumanoid then
		return false
	end

	-- Belt and braces: confirm the target is a live character we can use.
	local targetRoot = target:FindFirstChild("HumanoidRootPart")
	if not targetRoot or not targetRoot:IsA("BasePart") then
		return false
	end

	if targetHumanoid.Health <= 0 then
		return false
	end

	-- Consume the unlock only now that every precondition has passed.
	if not ComboService.consumeFinisher(player) then
		return false
	end

	-- Lock the player and the target into the cinematic.
	ComboService.setFinisherLock(player, true)
	freezeHumanoid(humanoid)
	freezeHumanoid(targetHumanoid)

	local sequence: Sequence = {
		player = player,
		character = character,
		target = target,
		targetHumanoid = targetHumanoid,
		impactPosition = root.Position,
		finished = false,
		maid = Maid.new(),
		eyeParts = {},
		heldParts = {},
		bodyVelocity = nil,
		align = nil,
		humanoidPlatformStand = false,
	}

	activeSequences[player] = sequence

	-- Wire the abort paths. Each one routes into the same idempotent cleanup.
	sequence.maid:add(humanoid.Died:Connect(function()
		cleanup(sequence, "player died")
	end))

	sequence.maid:add(player.CharacterRemoving:Connect(function()
		cleanup(sequence, "character removed")
	end))

	-- Run the cinematic in its own thread so it never blocks the event handler.
	task.spawn(function()
		local ok, err = pcall(runSequence, sequence)

		if not ok then
			warn(("[Finisher] sequence error: %s"):format(tostring(err)))
			cleanup(sequence, "error")
		end
	end)

	return true
end

--[[
	True if this player is currently in a finisher cinematic.
]]
function FinisherService.isActive(player: Player): boolean
	return activeSequences[player] ~= nil
end

--[[
	Forces cleanup of a player's sequence, e.g. on leave.
]]
function FinisherService.abort(player: Player, reason: string?)
	local sequence = activeSequences[player]

	if sequence then
		cleanup(sequence, reason or "aborted")
	end

	ComboService.setFinisherLock(player, false)
end

--[[
	Wires up leaving-player safety.
]]
function FinisherService.start()
	Players.PlayerRemoving:Connect(function(player)
		FinisherService.abort(player, "player left")
	end)
end

return FinisherService
