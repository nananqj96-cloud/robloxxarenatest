--!strict
--[[
	CombatController
	=================
	The client entry point. Creates every controller, wires them together, and
	shuts them all down on teardown.

	Responsibilities
	  • read input (InputController)
	  • client-side prediction: play the animation + swing VFX immediately so
	    the game feels responsive, THEN tell the server
	  • fire validated remotes to the server
	  • react to server broadcasts (hits, moves from other players, the
	    finisher) by spawning VFX, sounds and camera reactions
	  • keep the GUI in sync with server-owned state (combo, finisher unlock)
	  • restore everything on death / respawn / leave

	WHAT IS PREDICTED VS AUTHORITATIVE
	  Predicted locally: animation, swing sound, swing VFX, camera lean.
	  Authoritative (server only): damage, knockback, combo count, finisher
	  unlock, hit validation. The client never applies damage itself.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/CombatController.lua -> LocalScript
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local CombatRemotes = require(Shared:WaitForChild("CombatRemotes"))
local Maid = require(Shared:WaitForChild("Maid"))

local AnimationController = require(script.Parent:WaitForChild("AnimationController"))
local InputController = require(script.Parent:WaitForChild("InputController"))
local CameraController = require(script.Parent:WaitForChild("CameraController"))
local SoundController = require(script.Parent:WaitForChild("SoundController"))
local VFXController = require(script.Parent:WaitForChild("VFXController"))

local HotbarGui = require(script.Parent.Gui:WaitForChild("HotbarGui"))
local ComboGui = require(script.Parent.Gui:WaitForChild("ComboGui"))

local player = Players.LocalPlayer

-- ==========================================================================
-- Startup
-- ==========================================================================

local maid = Maid.new()

local remotes = CombatRemotes.get()

-- ---- GUI (created once, survives respawn) --------------------------------
local hotbar: any = nil
local comboGui: any = nil

if Config.Gui.Enabled then
	hotbar = HotbarGui.new()
	comboGui = ComboGui.new()

	maid:add(function()
		if hotbar then
			hotbar:destroy()
		end
		if comboGui then
			comboGui:destroy()
		end
	end)
end

-- ---- controllers ---------------------------------------------------------
local input = InputController.new()
local camera = CameraController.new()
local sounds = SoundController.new()
local vfx = VFXController.new()

maid:add(function()
	input:destroy()
end)

maid:add(function()
	camera:destroy()
end)

maid:add(function()
	sounds:destroy()
end)

maid:add(function()
	vfx:destroy()
end)

-- ---- disable the default backpack ---------------------------------------
if Config.Gui.DisableDefaultBackpack then
	task.spawn(function()
		local attempts = 0

		-- SetCoreGuiEnabled can fail if the CoreGui is not ready yet, so retry.
		while attempts < 20 do
			attempts += 1

			local ok, err = pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, true)
			end)

			if ok then
				break
			end

			task.wait(0.25)
		end
	end)
end

-- ==========================================================================
-- Local move prediction
-- ==========================================================================

-- Which Config.Moves entry a move id maps to.
local function moveConfig(moveId: string): any
	if moveId == "Punch" then
		return Config.Moves.Punch
	end

	return (Config.Moves :: any)[moveId]
end

--[[
	Things that must happen instantly, on the client, for a move.
]]
local function predictMove(moveId: string)
	if not Config.Combat.ClientPrediction then
		return
	end

	local character = player.Character

	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")

	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then
		return
	end

	local animator = AnimationController.get(character)
	local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("RightLowerArm")

	-- Animation.
	if moveId == "Punch" then
		-- The server tells us which combo step; predict step 1 and correct on
		-- the broadcast if the chain advanced.
		animator:play(require(script.Parent:WaitForChild("AnimationLibrary")).Punch1)
	elseif moveId == "Finisher" then
		animator:play(require(script.Parent:WaitForChild("AnimationLibrary")).FinisherCrouch)
	elseif moveId ~= "Block" then
		animator:playMove(moveId, 1)
	end

	-- Swing sound + VFX.
	local move = moveConfig(moveId)

	if move and move.HitboxSize ~= Vector3.zero then
		-- Swing whoosh from the hand.
		if hand and hand:IsA("BasePart") then
			sounds:playSwing(moveId, hand)
		end

		-- Arc trail in front of the character.
		local color = (Config.VFX.Colors :: any)[moveId] or Config.VFX.Colors.Punch
		local origin = root.CFrame * CFrame.new(0, 0.4, -1.2)
		vfx:moveArc(origin, color)
		vfx:airWedges(origin, color)

		-- Small camera lean into the swing.
		camera:punchFov(Config.Camera.FovPunch * 0.4, 0.2)
	end
end

--[[
	Asks the server to perform a move.
]]
local function requestMove(moveId: string)
	-- Local guard so we do not spam the server with impossible requests.
	local character = player.Character

	if not character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")

	if not humanoid or humanoid.Health <= 0 then
		return
	end

	-- Cooldown prediction: matches the server's numbers, purely for feel.
	local move = moveConfig(moveId)

	predictMove(moveId)

	remotes.AttackRequest:FireServer({
		move = moveId,
		comboIndex = 1,
	})
end

-- ==========================================================================
-- Input wiring
-- ==========================================================================

maid:add(input.pressed:connect(function(moveId: string)
	-- The GUI plays its press sound; keyboard has no visual feedback.
	if hotbar then
		hotbar:flashSlot(moveId)
	end

	requestMove(moveId)
end))

maid:add(input.blockChanged:connect(function(blocking: boolean)
	local character = player.Character

	if not character then
		return
	end

	local animator = AnimationController.get(character)
	local library = require(script.Parent:WaitForChild("AnimationLibrary"))

	if blocking then
		animator:play(library.Block, 0.08)
	else
		animator:stop(0.12)
	end

	-- Play a guard shimmer at the fists.
	if blocking then
		local root = character:FindFirstChild("HumanoidRootPart")

		if root and root:IsA("BasePart") then
			vfx:shockwave(root.Position, Color3.fromRGB(140, 200, 255), 0.35)
		end
	end

	remotes.BlockRequest:FireServer(blocking)
end))

-- GUI slots press moves too (touch support).
if hotbar then
	maid:add(hotbar.slotPressed:connect(function(moveId: string)
		sounds:playGui("slotPress")
		requestMove(moveId)
	end))
end

-- ==========================================================================
-- Server → client: move broadcasts (animations on other characters)
-- ==========================================================================

maid:add(remotes.MoveBroadcast.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end

	local character = payload.character

	if not character or not character:IsA("Model") then
		return
	end

	local moveId = payload.move

	if type(moveId) ~= "string" then
		return
	end

	local animator = AnimationController.get(character)
	local root = character:FindFirstChild("HumanoidRootPart")

	-- ---- afterimages -----------------------------------------------------
	if moveId == "DashAfterimage" then
		vfx:afterimages(character, Config.Moves.Dash.AfterimageCount)
		return
	end

	-- For our own character the animation was already predicted; we skip the
	-- duplicate play but still honour corrections for the combo step.
	local isLocal = character == player.Character

	if not isLocal then
		animator:playMove(moveId, payload.comboIndex)

		-- Other players' swings need their own sound + arc.
		if root and root:IsA("BasePart") then
			local hand = character:FindFirstChild("RightHand") or character:FindFirstChild("RightLowerArm")

			if hand and hand:IsA("BasePart") then
				sounds:playSwing(moveId, hand)
			end

			local color = (Config.VFX.Colors :: any)[moveId] or Config.VFX.Colors.Punch
			local origin = root.CFrame * CFrame.new(0, 0.4, -1.2)
			vfx:moveArc(origin, color)
			vfx:airWedges(origin, color)
		end
	end

	-- ---- dash afterimages for ourselves ----------------------------------
	if moveId == "Dash" then
		vfx:afterimages(character, Config.Moves.Dash.AfterimageCount)
	end
end))

-- ==========================================================================
-- Server → client: hits
-- ==========================================================================

maid:add(remotes.HitBroadcast.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end

	local position = payload.position

	if typeof(position) ~= "Vector3" then
		return
	end

	local moveId = if type(payload.move) == "string" then payload.move else "Punch"
	local blocked = payload.blocked == true

	-- ---- VFX + sound -----------------------------------------------------
	vfx:impact(position, payload.normal or Vector3.new(0, 0, -1), moveId, blocked)
	sounds:playImpact(moveId, position, blocked)

	-- ---- camera reaction -------------------------------------------------
	local strength = 1

	if moveId == "Punch" then
		-- The punch chain has a per-step shake that grows on the 4th hit.
		local shakeTable = Config.Moves.Punch.ShakeIntensity
		local index = math.clamp(tonumber(payload.comboIndex) or 1, 1, #shakeTable)
		strength = shakeTable[index]
	elseif moveId == "Heavy" then
		strength = Config.Moves.Heavy.ShakeIntensity
	elseif moveId == "Uppercut" then
		strength = Config.Moves.Uppercut.ShakeIntensity
	elseif moveId == "Finisher" then
		strength = Config.Finisher.ShakeIntensity
	end

	camera:shakeCamera(strength, 0.25)

	-- ---- our own combo counter -------------------------------------------
	local attacker = payload.attacker

	if attacker == player then
		local hits = player:GetAttribute("ComboHits")

		if comboGui and type(hits) == "number" then
			comboGui:bumpCombo(hits)
		end

		camera:punchFov(Config.Camera.FovPunch * strength, Config.Camera.FovReturnTime)

		-- Big hits flash the screen.
		if strength >= 1.2 then
			vfx:screenFlash(Config.VFX.Screen.FlashBrightness, Config.VFX.Screen.FlashDuration)
		end
	end

	-- ---- finisher unlock celebration -------------------------------------
	if payload.comboComplete == true and attacker == player then
		if hotbar then
			hotbar:setLocked(false)
		end

		sounds:playGui("finisherUnlock")
	end
end))

-- ==========================================================================
-- Server → client: combo / state sync
-- ==========================================================================

maid:add(remotes.ComboUpdated.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end

	local hits = tonumber(payload.hits) or 0
	local ready = payload.finisherReady == true

	if comboGui then
		comboGui:setCombo(hits)
		comboGui:setFinisherReady(ready)
	end

	if hotbar then
		hotbar:setLocked(not ready)
	end
end))

maid:add(remotes.Notice.OnClientEvent:Connect(function(message: any)
	if type(message) ~= "string" then
		return
	end

	sounds:playGui("denied")

	-- Reuse the combo GUI for a small toast by showing the notice briefly.
	if comboGui and comboGui.comboHitsLabel then
		local label = comboGui.comboHitsLabel
		local originalText = label.Text

		label.Text = string.upper(message)
		label.TextTransparency = 0

		task.delay(1.4, function()
			if label.Parent then
				label.Text = originalText
			end
		end)
	end
end))

-- ==========================================================================
-- The finisher cinematic
-- ==========================================================================

local finisherActive = false
local finisherMaid: any = nil

--[[
	Ends the cinematic and restores the camera. Idempotent.
]]
local function endFinisher(reason: string?)
	if not finisherActive then
		return
	end

	finisherActive = false

	camera:stopCinematic()
	camera:reset()

	if finisherMaid then
		finisherMaid:clean()
		finisherMaid = nil
	end

	if Config.Debug.States then
		print("[Combat] finisher cinematic ended: " .. tostring(reason))
	end
end

maid:add(remotes.FinisherBroadcast.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end

	local attackerPlayer = payload.player

	if not attackerPlayer then
		return
	end

	local attackerCharacter = attackerPlayer.Character
	local targetCharacter = payload.target

	local isLocalAttacker = attackerPlayer == player

	finisherActive = true

	-- Replace any previous cinematic's maid (a re-trigger must not stack).
	if finisherMaid then
		finisherMaid:clean()
	end

	finisherMaid = Maid.new()
	local thisMaid = finisherMaid

	maid:add(function()
		thisMaid:clean()
	end)

	-- ---- animation: crouch on everyone's screen --------------------------
	if attackerCharacter then
		local animator = AnimationController.get(attackerCharacter)
		animator:playMove("FinisherCrouch", 1)
	end

	-- ---- camera ----------------------------------------------------------
	if isLocalAttacker and attackerCharacter and targetCharacter then
		local attackerRoot = attackerCharacter:FindFirstChild("HumanoidRootPart")
		local targetRoot = targetCharacter:FindFirstChild("HumanoidRootPart")

		if attackerRoot and targetRoot and attackerRoot:IsA("BasePart") and targetRoot:IsA("BasePart") then
			camera:startCinematic()

			local position, lookAt = camera:getCinematicFraming(
				attackerRoot.Position,
				targetRoot.Position,
				Config.Camera.FinisherCloseUpDistance,
				6
			)

			camera:focus(position, lookAt)

			-- Push in for the eye flash, then pull back for the jump.
			thisMaid:add(task.delay(Config.Finisher.Times.EyeFlash * 0.5, function()
				local widePosition, wideLookAt = camera:getCinematicFraming(
					attackerRoot.Position,
					targetRoot.Position,
					Config.Camera.FinisherWideDistance,
					Config.Camera.FinisherWideHeight
				)

				camera:focus(widePosition, wideLookAt, Config.Camera.CinematicFov)
			end))

			-- FOV ramps up as the dive starts.
			thisMaid:add(task.delay(
				Config.Finisher.Times.TurnToTarget + Config.Finisher.Times.EyeFlash + Config.Finisher.Times.Crouch + 0.4,
				function()
					camera:punchFov(Config.Finisher.FovPunch, 0.6)
				end
			))
		end
	end

	-- ---- audio -----------------------------------------------------------
	if attackerCharacter then
		local root = attackerCharacter:FindFirstChild("HumanoidRootPart")

		if root and root:IsA("BasePart") then
			sounds:playFinisher("charge", root.Position)
		end
	end

	-- ---- auto-cleanup safety net ----------------------------------------
	-- The server broadcasts "impact" and "cleanup"; if either never arrives
	-- (player died, lag), this guarantees the camera comes back.
	local timeout = Config.Finisher.Times.TurnToTarget
		+ Config.Finisher.Times.EyeFlash
		+ Config.Finisher.Times.Crouch
		+ Config.Finisher.Times.Launch
		+ Config.Finisher.Times.Ascend
		+ Config.Finisher.Times.Dive
		+ Config.Finisher.Times.ImpactHold
		+ Config.Finisher.Times.Recovery
		+ 6

	thisMaid:add(task.delay(timeout, function()
		endFinisher("timeout safety net")
	end))
end))

maid:add(remotes.FinisherImpact.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end

	local phase = payload.phase

	if phase == "cleanup" then
		endFinisher("server cleanup")
		return
	end

	if phase ~= "impact" then
		return
	end

	local impactPosition = payload.impactPosition

	if typeof(impactPosition) ~= "Vector3" then
		return
	end

	-- ---- dive → impact animation switch ----------------------------------
	local target = payload.target

	if target and target:IsA("Model") then
		local animator = AnimationController.get(target)

		-- Dummy hit reaction: a hard squash is handled server-side; here we add
		-- the flying debris that clients own.
		vfx:impact(impactPosition, Vector3.new(0, 1, 0), "Finisher", false)
	end

	-- ---- the big hit package ---------------------------------------------
	local attackerPlayer = payload.player
	local attackerCharacter = attackerPlayer and attackerPlayer.Character

	if attackerCharacter then
		local animator = AnimationController.get(attackerCharacter)
		animator:playMove("FinisherRecovery", 1)

		local root = attackerCharacter:FindFirstChild("HumanoidRootPart")

		if root and root:IsA("BasePart") then
			vfx:afterimages(attackerCharacter, 6)
			sounds:playFinisher("boom", impactPosition)
		end
	end

	-- ---- heavy client-side effect stack ----------------------------------
	vfx:shockwave(impactPosition, Config.VFX.Colors.Finisher, 3)
	vfx:shockwave(impactPosition, Color3.new(1, 1, 1), 2)
	vfx:screenFlash(1, 0.4)
	vfx:blurPulse(Config.VFX.Screen.BlurSize, 0.5)

	camera:shakeCamera(Config.Finisher.ShakeIntensity, 0.6)
	camera:punchFov(Config.Finisher.FovPunch, 0.5)

	-- Micro slow-motion: briefly drop the local FOV and time feel.
	if attackerPlayer == player then
		task.delay(Config.Finisher.HitStop, function()
			sounds:playFinisher("rumble", impactPosition)
		end)
	end

	-- The cinematic always ends here, even if the server also sends cleanup.
	endFinisher("impact")
end))

-- ==========================================================================
-- Character lifecycle
-- ==========================================================================

local function onCharacterAdded(character: Model)
	camera:reset()
	endFinisher("character added")

	local humanoid = character:WaitForChild("Humanoid", 10)

	if not humanoid or not humanoid:IsA("Humanoid") then
		return
	end

	maid:add(humanoid.Died:Connect(function()
		-- Guarantee nothing sticks across death.
		if player.Character == character then
			local animator = AnimationController.get(character)
			animator:stop(0)
		end

		camera:reset()
		endFinisher("died")

		local characterNow = player.Character

		if characterNow and not characterNow:GetAttribute("Blocking") then
			remotes.BlockRequest:FireServer(false)
		end

		if comboGui then
			comboGui:setCombo(0)
			comboGui:setFinisherReady(false)
		end

		if hotbar then
			hotbar:setLocked(true)
		end
	end))

	-- Sync GUI with whatever the server says our state is.
	local ready = player:GetAttribute("FinisherReady") == true

	if comboGui then
		comboGui:setFinisherReady(ready)
		comboGui:setCombo(tonumber(player:GetAttribute("ComboHits")) or 0)
	end

	if hotbar then
		hotbar:setLocked(not ready)
	end
end

-- React to the server's attributes (the GUI listens to these).
maid:add(player.AttributeChanged:Connect(function(attribute: string)
	if attribute == "FinisherReady" then
		local ready = player:GetAttribute("FinisherReady") == true

		if comboGui then
			comboGui:setFinisherReady(ready)
		end

		if hotbar then
			hotbar:setLocked(not ready)
		end
	end
end))

if player.Character then
	onCharacterAdded(player.Character)
end

maid:add(player.CharacterAdded:Connect(onCharacterAdded))

-- ==========================================================================
-- Leave
-- ==========================================================================

maid:add(function()
	endFinisher("script teardown")

	local character = player.Character

	if character then
		AnimationController.release(character)
	end
end)

print("[Combat] Client combat system online")

-- The LocalScript must not return before its connections are set up, which
-- they now are. Keep the maid alive for the lifetime of the player.
