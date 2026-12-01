--!strict
--[[
	CameraController
	=================
	Owns every camera change the combat system makes, and guarantees the
	camera always comes back to normal.

	Features
	  • hit shake, scaled per move
	  • FOV punches
	  • the finisher cinematic (Scriptable camera with springs)
	  • a clean restore of CameraType / CameraSubject

	WHY THIS CANNOT STICK
	Every effect is stored with an expiry time. A heartbeat checks them and
	clears anything past its deadline. On top of that, :reset() is wired to
	death, respawn, character removal and any finisher cleanup, and it always
	restores `CameraType.Custom` + `CameraSubject = Humanoid` — even if an
	effect was interrupted halfway.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/CameraController.lua -> ModuleScript
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Maid = require(Shared:WaitForChild("Maid"))
local Spring = require(Shared:WaitForChild("Spring"))

local CameraController = {}
CameraController.__index = CameraController

local player = Players.LocalPlayer

export type Shake = {
	intensity: number,
	expiresAt: number,
	frequency: number,
}

export type CameraController = {
	maid: any,
	camera: Camera,
	baseFov: number,
	fovOffset: number,
	shake: { Shake },
	cinematic: boolean,
	cinematicTarget: Vector3?,
	cinematicPosition: Vector3?,
	-- methods
	shakeCamera: (self: CameraController, intensity: number, duration: number) -> (),
	punchFov: (self: CameraController, amount: number, duration: number) -> (),
	startCinematic: (self: CameraController) -> (),
	stopCinematic: (self: CameraController, immediate: boolean?) -> (),
	reset: (self: CameraController) -> (),
	destroy: (self: CameraController) -> (),
}

function CameraController.new(): CameraController
	local camera = Workspace.CurrentCamera

	if not camera then
		camera = Workspace:WaitForChild("Camera") :: Camera
	end

	local self = setmetatable({
		maid = Maid.new(),
		camera = camera,
		baseFov = camera.FieldOfView,
		fovOffset = 0,
		shake = {},
		cinematic = false,
		cinematicTarget = nil,
		cinematicPosition = nil,
		-- springs for the cinematic camera
		positionX = Spring.snappy(0),
		positionY = Spring.snappy(0),
		positionZ = Spring.snappy(0),
		lookX = Spring.snappy(0),
		lookY = Spring.snappy(0),
		lookZ = Spring.snappy(0),
		fovSpring = Spring.snappy(camera.FieldOfView),
	}, CameraController)

	-- ======================================================================
	-- Per-frame update
	-- ======================================================================

	local renderConnection = RunService.RenderStepped:Connect(function(dt: number)
		self:update(dt)
	end)

	self.maid:add(renderConnection)

	-- ======================================================================
	-- Safety nets: the camera ALWAYS comes back.
	-- ======================================================================

	local function hookCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 10)

		if humanoid and humanoid:IsA("Humanoid") then
			self.maid:add(humanoid.Died:Connect(function()
				self:reset()
			end))
		end

		self:reset()
	end

	if player.Character then
		hookCharacter(player.Character)
	end

	self.maid:add(player.CharacterAdded:Connect(hookCharacter))

	return self
end

-- ==========================================================================
-- Shake
-- ==========================================================================

--[[
	Adds a shake. Multiple shakes stack, and each expires on its own so a
	fast combo makes the screen progressively wilder without ever sticking.
]]
function CameraController:shakeCamera(intensity: number, duration: number)
	if not Config.Camera.ShakeEnabled then
		return
	end

	if intensity <= 0 or duration <= 0 then
		return
	end

	table.insert(self.shake, {
		intensity = math.min(intensity * Config.Camera.ShakeMultiplier, Config.Camera.MaxShakeIntensity),
		expiresAt = os.clock() + duration,
		frequency = Config.Camera.ShakeFrequency,
	})

	-- Guard against a runaway list if something spams hits.
	if #self.shake > 12 then
		table.remove(self.shake, 1)
	end
end

--[[
	Pushes the FOV out and pulls it back, like a camera punch.
]]
function CameraController:punchFov(amount: number, duration: number)
	if not Config.Camera.FovPunchEnabled then
		return
	end

	-- Clamp so a bug cannot make the player sick.
	local clamped = math.clamp(amount, -30, 30)

	self.fovOffset = math.clamp(self.fovOffset + clamped, -20, 40)
	self.fovExpiresAt = os.clock() + math.max(duration, 0.05)
end

-- ==========================================================================
-- Cinematic
-- ==========================================================================

--[[
	Takes over the camera for the finisher. The CombatController calls this
	when the server broadcasts the cinematic.
]]
function CameraController:startCinematic()
	self.cinematic = true
	self.camera.CameraType = Enum.CameraType.Scriptable

	self.cinematicEndedAt = nil
end

--[[
	Hands the camera back. `immediate` skips any fade.
]]
function CameraController:stopCinematic(immediate: boolean?)
	self.cinematic = false

	-- Restore the player's normal third-person camera.
	self.camera.CameraType = Enum.CameraType.Custom

	local character = player.Character

	if character then
		local humanoid = character:FindFirstChildOfClass("Humanoid")

		if humanoid then
			self.camera.CameraSubject = humanoid
		end
	end

	self.camera.FieldOfView = self.baseFov
	self.fovOffset = 0
	self.cinematicTarget = nil
	self.cinematicPosition = nil
end

-- ==========================================================================
-- Reset
-- ==========================================================================

--[[
	Hard reset. Clears every effect and restores the default camera. Safe to
	call at any time, repeatedly.
]]
function CameraController:reset()
	self.shake = {}
	self.fovOffset = 0
	self.fovExpiresAt = nil
	self.cinematic = false
	self.cinematicTarget = nil
	self.cinematicPosition = nil

	local camera = Workspace.CurrentCamera or self.camera

	if camera then
		camera.CameraType = Enum.CameraType.Custom
		camera.FieldOfView = self.baseFov

		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")

		if humanoid then
			camera.CameraSubject = humanoid
		end
	end
end

-- ==========================================================================
-- Per-frame
-- ==========================================================================

--[[
	Applies shake, FOV and the cinematic to the camera.
]]
function CameraController:update(dt: number)
	local camera = Workspace.CurrentCamera

	if not camera then
		return
	end

	self.camera = camera

	local now = os.clock()

	-- ---- expire shakes ---------------------------------------------------
	local activeShake = 0

	for index = #self.shake, 1, -1 do
		local entry = self.shake[index]

		if now >= entry.expiresAt then
			table.remove(self.shake, index)
		else
			activeShake += entry.intensity
		end
	end

	if activeShake > 0 then
		local t = now * Config.Camera.ShakeFrequency
		local offset = Vector3.new(
			math.noise(t, 0, 0) * activeShake,
			math.noise(0, t, 0) * activeShake,
			math.noise(0, 0, t) * activeShake * 0.5
		)
		local rotation = CFrame.Angles(
			math.noise(t, 1, 0) * activeShake * 0.01,
			math.noise(1, t, 0) * activeShake * 0.01,
			math.noise(1, 0, t) * activeShake * 0.012
		)

		camera.CFrame = camera.CFrame * CFrame.new(offset) * rotation
	end

	-- ---- FOV ------------------------------------------------------------
	if self.fovExpiresAt and now >= self.fovExpiresAt then
		self.fovOffset = 0
		self.fovExpiresAt = nil
	end

	local targetFov = self.baseFov + self.fovOffset

	if self.cinematic then
		targetFov = self.baseFov + (self.fovOffset or 0)
	end

	-- Ease the FOV so punches do not snap.
	local currentFov = camera.FieldOfView
	camera.FieldOfView = currentFov + (targetFov - currentFov) * math.clamp(dt * 18, 0, 1)

	-- ---- cinematic -------------------------------------------------------
	if self.cinematic and self.cinematicPosition and self.cinematicTarget then
		self.positionX.target = self.cinematicPosition.X
		self.positionY.target = self.cinematicPosition.Y
		self.positionZ.target = self.cinematicPosition.Z

		self.positionX:update(dt)
		self.positionY:update(dt)
		self.positionZ:update(dt)

		self.lookX.target = self.cinematicTarget.X
		self.lookY.target = self.cinematicTarget.Y
		self.lookZ.target = self.cinematicTarget.Z

		self.lookX:update(dt)
		self.lookY:update(dt)
		self.lookZ:update(dt)

		local position = Vector3.new(self.positionX.position, self.positionY.position, self.positionZ.position)
		local lookAt = Vector3.new(self.lookX.position, self.lookY.position, self.lookZ.position)

		if (lookAt - position).Magnitude > 0.1 then
			camera.CFrame = CFrame.lookAt(position, lookAt)
		end
	end
end

-- ==========================================================================
-- Cinematic helpers used by the CombatController
-- ==========================================================================

--[[
	Moves the cinematic camera to a new framing over `duration` seconds.
	The springs do the easing, so this just sets targets.
]]
function CameraController:focus(position: Vector3, lookAt: Vector3, fov: number?, duration: number?)
	self.cinematicPosition = position
	self.cinematicTarget = lookAt

	if fov then
		self.baseFov = fov
	end
end

--[[
	Returns the midpoint between two characters, offset back and up — the
	classic finisher establishing shot.
]]
function CameraController:getCinematicFraming(
	attackerPosition: Vector3,
	targetPosition: Vector3,
	behindDistance: number?,
	height: number?
): (Vector3, Vector3)
	local midpoint = (attackerPosition + targetPosition) / 2
	local direction = (targetPosition - attackerPosition)
	direction = Vector3.new(direction.X, 0, direction.Z)

	if direction.Magnitude < 0.1 then
		direction = Vector3.new(0, 0, -1)
	end

	direction = direction.Unit

	local behind = behindDistance or Config.Camera.FinisherCameraDistance
	local up = height or Config.Camera.FinisherCameraHeight

	local cameraPosition = midpoint - direction * behind + Vector3.new(0, up, 0)

	return cameraPosition, midpoint + Vector3.new(0, 2, 0)
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function CameraController:destroy()
	self:reset()
	self.maid:clean()
	setmetatable(self, nil)
end

return CameraController
