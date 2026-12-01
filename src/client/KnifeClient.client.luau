--!strict
--[[
	KnifeClient
	============
	First-person blue-jelly knife: input, viewmodel, effects and the client
	half of combat.

	Responsibilities
	  • build/destroy the viewmodel when the character spawns and dies
	  • run one RenderStepped loop that drives the viewmodel and camera shake
	  • own the attack combo + cooldown locally (for responsiveness)
	  • tell the server about swings; the server decides what was hit
	  • show hit feedback when the server confirms a hit

	The client NEVER applies damage. It only animates and asks.

	Rojo: StarterPlayer/StarterPlayerScripts/KnifeClient.client.lua
	      -> LocalScript "KnifeClient"
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local KnifeClientScript = script
local Viewmodel = require(KnifeClientScript.Parent:WaitForChild("Viewmodel"))
local Effects = require(KnifeClientScript.Parent:WaitForChild("Effects"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local AttackRequest = Remotes:WaitForChild("AttackRequest") :: RemoteEvent

local player = Players.LocalPlayer
local ANIM = Config.Animations
local GAMEPLAY = Config.Gameplay

-- ==========================================================================
-- State
-- ==========================================================================

type State = {
	character: Model?,
	humanoid: Humanoid?,
	rootPart: BasePart?,
	viewmodel: any,
	connections: { RBXScriptConnection },
	cameraConnection: RBXScriptConnection?,

	lastAttackTime: number,
	comboIndex: number,
	comboExpiresAt: number,
	attacking: boolean,

	viewmodelEnabled: boolean,
	idleSquishAt: number,
	nextInspectAllowed: number,
}

local state: State = {
	character = nil,
	humanoid = nil,
	rootPart = nil,
	viewmodel = nil,
	connections = {},
	cameraConnection = nil,

	lastAttackTime = 0,
	comboIndex = 1,
	comboExpiresAt = 0,
	attacking = false,

	viewmodelEnabled = true,
	idleSquishAt = 0,
	nextInspectAllowed = 0,
}

local function disconnectAll()
	for _, connection in ipairs(state.connections) do
		connection:Disconnect()
	end
	table.clear(state.connections)
end

-- ==========================================================================
-- First person detection
-- ==========================================================================

--[[
	True when the camera is inside the character's head, i.e. first person.
]]
local function isFirstPerson(): boolean
	local camera = Workspace.CurrentCamera
	local character = state.character

	if not camera or not character then
		return false
	end

	local head = character:FindFirstChild("Head") :: BasePart?
	if not head then
		return false
	end

	local distance = (camera.CFrame.Position - head.Position).Magnitude
	return distance < Config.Viewmodel.FirstPersonHideDistance
end

--[[
	Should the knife be visible right now?
]]
local function shouldShowViewmodel(): boolean
	if not state.viewmodelEnabled then
		return false
	end

	if not state.humanoid or state.humanoid.Health <= 0 then
		return false
	end

	return isFirstPerson()
end

-- ==========================================================================
-- Camera / character lifecycle
-- ==========================================================================

local function teardownViewmodel()
	Effects.destroy()

	if state.viewmodel then
		state.viewmodel:destroy()
		state.viewmodel = nil
	end

	if state.cameraConnection then
		state.cameraConnection:Disconnect()
		state.cameraConnection = nil
	end
end

local function setupCamera()
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end

	-- Never rebuild while a live viewmodel already exists: this function is
	-- reachable from boot, from health changes and from camera swaps.
	if state.viewmodel and state.cameraConnection then
		return
	end

	if state.viewmodel then
		state.viewmodel:destroy()
		state.viewmodel = nil
	end

	state.viewmodel = Viewmodel.new(camera)
	state.viewmodel:playEquip()
	Effects.equip()

	-- One RenderStepped loop, owned by this script.
	if state.cameraConnection then
		state.cameraConnection:Disconnect()
	end

	state.cameraConnection = RunService.RenderStepped:Connect(function(dt)
		local currentCamera = Workspace.CurrentCamera
		local viewmodel = state.viewmodel

		if not currentCamera or not viewmodel then
			return
		end

		if not shouldShowViewmodel() then
			viewmodel:hide()
			return
		end

		viewmodel:show()

		-- Movement input in local space.
		local moveDir = Vector2.zero
		local speed = 0

		local humanoid = state.humanoid
		local rootPart = state.rootPart

		if humanoid and rootPart then
			local move = humanoid.MoveDirection
			if move.Magnitude > 0.05 then
				-- Convert world movement into camera-relative axes so a strafe
				-- really reads as sideways motion.
				local cameraLook = currentCamera.CFrame.LookVector
				local flatLook = Vector3.new(cameraLook.X, 0, cameraLook.Z)

				if flatLook.Magnitude > 0.001 then
					flatLook = flatLook.Unit
					local flatRight = Vector3.new(flatLook.Z, 0, -flatLook.X)

					moveDir = Vector2.new(move:Dot(flatRight), move:Dot(flatLook))
					-- 16 studs/s is Roblox's default walk speed, so this maps
					-- walking to ~1.0 and sprinting above it.
					speed = math.clamp(humanoid.WalkSpeed / 16, 0, 1.4)
				end
			end
		end

		viewmodel:setStrafe(moveDir.X)

		viewmodel:step(dt, currentCamera, moveDir, speed)

		-- Apply camera shake in the same place, after the viewmodel.
		local shake = Effects.getShakeOffset()
		if shake.Magnitude > 0 then
			currentCamera.CFrame = currentCamera.CFrame * CFrame.new(shake)
		end

		-- Periodic idle squish.
		if os.clock() >= state.idleSquishAt then
			state.idleSquishAt = os.clock() + Config.Sound.IdleSquishInterval
			Effects.idleSquish()
		end
	end)
end

local function onCharacterAdded(character: Model)
	-- Clean any previous run first.
	disconnectAll()
	teardownViewmodel()

	state.character = character
	state.comboIndex = 1
	state.attacking = false

	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	state.humanoid = humanoid

	state.rootPart = character:WaitForChild("HumanoidRootPart") :: BasePart

	-- Died: hide the knife and clean effects.
	table.insert(state.connections, humanoid.Died:Connect(function()
		teardownViewmodel()
		state.attacking = false
	end))

	-- Character respawned / reloaded.
	table.insert(state.connections, humanoid:GetPropertyChangedSignal("Health"):Connect(function()
		if humanoid.Health > 0 and not state.viewmodel then
			setupCamera()
		end
	end))

	-- Camera may be recreated by Roblox (e.g. on respawn).
	local function onCameraChanged()
		task.defer(setupCamera)
	end

	table.insert(state.connections, Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(onCameraChanged))

	setupCamera()
end

-- ==========================================================================
-- Combat
-- ==========================================================================

local function inComboWindow(): boolean
	return os.clock() <= state.comboExpiresAt
end

local function nextComboIndex(): number
	if inComboWindow() then
		return (state.comboIndex % #ANIM.Attacks) + 1
	end
	return 1
end

--[[
	Requests an attack. The client animates immediately for responsiveness;
	the server validates and decides what (if anything) was hit.
]]
local function requestAttack()
	local now = os.clock()

	if not state.viewmodel or not state.humanoid then
		return
	end

	if state.humanoid.Health <= 0 then
		return
	end

	-- Local cooldown gate.
	if now - state.lastAttackTime < ANIM.Cooldown then
		return
	end

	if state.attacking then
		return
	end

	state.lastAttackTime = now
	state.attacking = true

	local index = nextComboIndex()
	state.comboIndex = index
	state.comboExpiresAt = now + ANIM.ComboWindow

	local played = state.viewmodel:playAttack()
	if not played then
		state.attacking = false
		return
	end

	-- Visual/audio feedback for the swing itself.
	local viewmodel = state.viewmodel
	local bladeCFrame = viewmodel.Blade:GetPivot()
	Effects.swing(bladeCFrame, Workspace.CurrentCamera)

	-- Ask the server to resolve the hit. Fire-and-forget: the server answers
	-- with HitConfirmed if it lands.
	local attackData = ANIM.Attacks[index]
	local cameraForAim = Workspace.CurrentCamera
	local aim = if cameraForAim then cameraForAim.CFrame.LookVector else Vector3.new(0, 0, -1)

	AttackRequest:FireServer({
		combo = index,
		clientTime = now,
		direction = aim,
	})

	-- Release the local attack lock when the swing finishes.
	local total = attackData.Anticipation + attackData.Strike + attackData.Recovery
	task.delay(total, function()
		state.attacking = false
	end)
end

-- ==========================================================================
-- Server hit confirmation
-- ==========================================================================

-- The server owns creating this remote; wait for it rather than creating a
-- duplicate that could end up detached from the server's instance.
local HitConfirmed = Remotes:WaitForChild("HitConfirmed") :: RemoteEvent

HitConfirmed.OnClientEvent:Connect(function(position: Vector3, normal: Vector3?)
	if typeof(position) ~= "Vector3" then
		return
	end

	local cframe = CFrame.lookAt(position, position + (normal or Vector3.new(0, 0, 1)))
	Effects.hit(cframe)
end)

-- ==========================================================================
-- Input
-- ==========================================================================

local function onInputBegan(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.UserInputType == Config.Input.AttackButton then
		requestAttack()
		return
	end

	if input.KeyCode == Config.Input.AttackButton then
		requestAttack()
		return
	end

	if input.KeyCode == Config.Input.ToggleViewmodel then
		state.viewmodelEnabled = not state.viewmodelEnabled
		if state.viewmodel then
			if state.viewmodelEnabled then
				state.viewmodel:show()
			else
				state.viewmodel:hide()
			end
		end
		return
	end

	if input.KeyCode == ANIM.Inspect.Key then
		if os.clock() >= state.nextInspectAllowed and state.viewmodel then
			state.nextInspectAllowed = os.clock() + 1
			state.viewmodel:playInspect()
		end
	end
end

UserInputService.InputBegan:Connect(onInputBegan)

-- ==========================================================================
-- Boot
-- ==========================================================================

if player.Character then
	task.spawn(onCharacterAdded, player.Character)
end

player.CharacterAdded:Connect(onCharacterAdded)
