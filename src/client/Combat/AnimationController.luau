--!strict
--[[
	AnimationController
	====================
	The keyframe engine. Drives R15 Motor6D C0 offsets procedurally — no
	Animation assets, no AnimationTracks, no external uploads.

	HOW IT COOPERATES WITH THE DEFAULT ANIMATE SCRIPT
	--------------------------------------------------
	The default Animate script animates the same Motor6D joints, and it wins
	if we fight it frame by frame. Three things solve that:

	  1. We only ever WRITE to the joints we animate. Joints a clip does not
	     mention keep the default animation.
	  2. When a clip starts we disable the Animate script's own tracks for the
	     upper body by setting `humanoid:SetStateEnabled` off is too blunt, so
	     instead we simply stop it fighting us: we overwrite C0 every frame
	     after the animate script has run. RenderStepped fires after the
	     Animate script updates (it animates on the same step), so our values
	     are the ones that get rendered.
	  3. On release we restore the exact original C0 values, so the default
	     walk/idle animation resumes with zero popping.

	The `Transform` property is deliberately NOT used: the Animate script owns
	Transform and resets it each step, so writes to it are lost. C0 is the
	property that reliably survives and replicates visually.

	REPLICATION
	-----------
	C0 changes do NOT replicate to other clients. So:
	  • the ACTING client runs this controller and sees its own animation
	  • the server broadcasts `MoveBroadcast`, and every other client runs
	    this same controller on that character with `replicate = true`
	That is the "cleaner option": one deterministic clip played locally on
	each machine, no Animation assets, no bandwidth for keyframes.

	SAFETY
	------
	:stop() always restores the rest pose, and it is wired to death,
	respawn, character removal and stun — so an animation can never stick.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/AnimationController.lua -> ModuleScript
]]

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Maid = require(Shared:WaitForChild("Maid"))

local AnimationLibrary = require(script.Parent:WaitForChild("AnimationLibrary"))

local AnimationController = {}
AnimationController.__index = AnimationController

-- ==========================================================================
-- Easing
-- ==========================================================================

local Easing = {}

function Easing.Linear(t: number): number
	return t
end

function Easing.Quad(t: number): number
	return if t < 0.5 then 2 * t * t else 1 - ((-2 * t + 2) ^ 2) / 2
end

function Easing.Sine(t: number): number
	return -(math.cos(math.pi * t) - 1) / 2
end

function Easing.Cubic(t: number): number
	return if t < 0.5 then 4 * t * t * t else 1 - ((-2 * t + 2) ^ 3) / 2
end

function Easing.Exponential(t: number): number
	if t <= 0 then
		return 0
	elseif t >= 1 then
		return 1
	end
	return if t < 0.5 then (2 ^ (20 * t - 10)) / 2 else (2 - (2 ^ (-20 * t + 10))) / 2
end

function Easing.Back(t: number): number
	local c1 = 1.70158
	local c3 = c1 + 1
	return 1 + c3 * ((t - 1) ^ 3) + c1 * ((t - 1) ^ 2)
end

function Easing.Elastic(t: number): number
	if t <= 0 then
		return 0
	elseif t >= 1 then
		return 1
	end
	local c4 = (2 * math.pi) / 3
	return 2 ^ (-10 * t) * math.sin((t * 10 - 0.75) * c4) + 1
end

local function easeByName(name: string?): (number) -> number
	return (Easing :: any)[name or "Quad"] or Easing.Quad
end

--[[
	Blend progress, guarded against a zero duration (which would be 0/0 = NaN
	and would write NaN CFrames into the joints, freezing the character).
]]
local function blendAlpha(fromAt: number, duration: number): number
	if duration <= 0 then
		return 1
	end
	return math.clamp((os.clock() - fromAt) / duration, 0, 1)
end

-- ==========================================================================
-- Joint access
-- ==========================================================================

-- Every joint we know how to drive.
local JOINT_NAMES = {
	"Root", -- R15's real name for the HumanoidRootPart -> LowerTorso joint
	"RootJoint", -- accepted as an alias; AnimationLibrary uses this spelling
	"Waist",
	"Neck",
	"RightShoulder",
	"RightElbow",
	"RightWrist",
	"LeftShoulder",
	"LeftElbow",
	"LeftWrist",
	"RightHip",
	"RightKnee",
	"RightAnkle",
	"LeftHip",
	"LeftKnee",
	"LeftAnkle",
}

--[[
	Finds the Motor6D joints for a character. Works for R15 and for the
	hand-built dummy rigs (same joint names).
]]
local function collectJoints(character: Model): { [string]: Motor6D }
	local joints: { [string]: Motor6D } = {}

	for _, descendant in ipairs(character:GetDescendants()) do
		if descendant:IsA("Motor6D") and table.find(JOINT_NAMES, descendant.Name) then
			joints[descendant.Name] = descendant
		end
	end

	return joints
end

-- ==========================================================================
-- Controller
-- ==========================================================================

export type AnimationController = {
	character: Model,
	humanoid: Humanoid,
	joints: { [string]: Motor6D },
	restC0: { [string]: CFrame },
	maid: any,
	current: any,
	startedAt: number,
	lungeOffset: number,
	heldPose: { [string]: CFrame }?,
	connections: { RBXScriptConnection },
	currentPose: { [string]: CFrame }?,
	blendFrom: { [string]: CFrame }?,
	blendFromAt: number,
	blendDuration: number,
	returningToRest: boolean,
	holdReached: boolean,
	hideScheduled: boolean,
	-- methods
	play: (self: AnimationController, animation: any, fadeIn: number?) -> (),
	stop: (self: AnimationController, fadeOut: number?) -> (),
	update: (self: AnimationController, dt: number) -> (),
	destroy: (self: AnimationController) -> (),
}

local Controllers: { [Model]: AnimationController } = {}

local function new(character: Model): AnimationController
	local humanoid = character:FindFirstChildOfClass("Humanoid")

	if not humanoid then
		error("AnimationController: character has no Humanoid")
	end

	local joints = collectJoints(character)

	-- R15 calls the hip joint "Root"; the animation data says "RootJoint".
	-- Alias one to the other so a single clip works on both rigs.
	if joints.Root and not joints.RootJoint then
		joints.RootJoint = joints.Root
	elseif joints.RootJoint and not joints.Root then
		joints.Root = joints.RootJoint
	end

	local restC0: { [string]: CFrame } = {}

	for name, joint in pairs(joints) do
		restC0[name] = joint.C0
	end

	local self = setmetatable({
		character = character,
		humanoid = humanoid,
		joints = joints,
		restC0 = restC0,
		maid = Maid.new(),
		current = nil,
		startedAt = 0,
		lungeOffset = 0,
		heldPose = nil,
		connections = {},
		currentPose = nil,
		blendFrom = nil,
		blendFromAt = 0,
		blendDuration = 0,
		returningToRest = false,
		holdReached = false,
		hideScheduled = false,
	}, AnimationController)

	-- The RenderStepped heartbeat that actually writes the joints.
	local connection = RunService.RenderStepped:Connect(function(dt)
		self:update(dt)
	end)

	table.insert(self.connections, connection)
	self.maid:add(connection)

	-- Never leave a character mid-pose.
	self.maid:add(humanoid.Died:Connect(function()
		self:stop(0.1)
	end))

	self.maid:add(character.AncestryChanged:Connect(function(_, parent)
		if not parent then
			self:destroy()
		end
	end))

	return self
end

--[[
	Returns (and caches) the controller for a character. The acting client
	calls this for its own character; other clients call it for remote ones.
]]
function AnimationController.get(character: Model): AnimationController
	local existing = Controllers[character]

	if existing then
		return existing
	end

	-- The rig may not have finished building its joints yet (dummy spawn).
	local created = new(character)
	Controllers[character] = created

	return created
end

-- ==========================================================================
-- Blending
-- ==========================================================================

--[[
	Samples a clip at time `t`. Returns a pose table (joint name -> CFrame).
]]
local function samplePose(animation: any, t: number): { [string]: CFrame }
	local keyframes = animation.keyframes
	local result: { [string]: CFrame } = {}

	if not keyframes or #keyframes == 0 then
		return result
	end

	-- Before the first keyframe: use it.
	if t <= keyframes[1].t then
		for name, offset in pairs(keyframes[1].pose) do
			result[name] = offset
		end
		return result
	end

	-- After the last keyframe: use it.
	local last = keyframes[#keyframes]

	if t >= last.t then
		for name, offset in pairs(last.pose) do
			result[name] = offset
		end
		return result
	end

	-- Find the surrounding pair and interpolate.
	for index = 1, #keyframes - 1 do
		local from = keyframes[index]
		local to = keyframes[index + 1]

		if t >= from.t and t < to.t then
			local span = to.t - from.t
			local alpha = if span > 0 then (t - from.t) / span else 1
			alpha = easeByName(to.ease)(alpha)

			-- Union of both poses; missing joints fall back to rest.
			local names: { [string]: boolean } = {}

			for name in pairs(from.pose) do
				names[name] = true
			end

			for name in pairs(to.pose) do
				names[name] = true
			end

			for name in pairs(names) do
				local a = from.pose[name]
				local b = to.pose[name]

				-- A joint absent from one side blends from the identity.
				local identity = CFrame.identity
				local startCF = a or identity
				local endCF = b or identity

				-- Interpolate position and rotation separately so spins read.
				local startPos, startRot = startCF.Position, startCF.Rotation
				local endPos, endRot = endCF.Position, endCF.Rotation

				local position = startPos:Lerp(endPos, alpha)
				local rotation = startRot:Lerp(endRot, alpha)

				result[name] = CFrame.new(position) * rotation
			end

			return result
		end
	end

	return result
end

-- ==========================================================================
-- Playback
-- ==========================================================================

--[[
	Starts a clip.

	@param animation  an entry from AnimationLibrary
	@param fadeIn     seconds to blend from the current pose (default 0.08)
]]
function AnimationController:play(animation: any, fadeIn: number?)
	if not animation then
		return
	end

	-- Capture where we are right now so the new clip blends smoothly.
	local fromPose: { [string]: CFrame } = {}

	for name in pairs(self.joints) do
		if self.current then
			fromPose[name] = self.currentPose and self.currentPose[name] or CFrame.identity
		else
			fromPose[name] = CFrame.identity
		end
	end

	self.blendFrom = fromPose
	self.blendFromAt = os.clock()
	self.blendDuration = fadeIn or 0.08

	self.current = animation
	self.startedAt = os.clock()
	self.heldPose = animation.holdPose

	-- Reset every blend flag. Forgetting these is what makes animations
	-- stick after a block or a death.
	self.currentPose = nil
	self.holdReached = false
	self.returningToRest = false
	self.hideScheduled = false
end

--[[
	Stops the clip and restores the rest pose.
]]
function AnimationController:stop(fadeOut: number?)
	local duration = fadeOut or 0.12

	-- A zero (or negative) fade must snap, not divide by zero. A NaN alpha
	-- would write NaN CFrames into the joints and freeze the character.
	if duration <= 0 then
		self.current = nil
		self.heldPose = nil
		self.currentPose = nil
		self.blendFrom = nil
		self.hideScheduled = false
		self:restoreRest()
		return
	end

	if not self.current and not self.heldPose then
		-- Nothing playing; make sure the rest pose is intact anyway.
		self:restoreRest()
		return
	end

	-- Blend out by playing a tiny idle clip from wherever we are.
	self.blendFrom = self.currentPose or {}
	self.blendFromAt = os.clock()
	self.blendDuration = duration
	self.current = nil
	self.heldPose = nil
	self.returningToRest = true
end

--[[
	Instantly restores every joint's original C0.
]]
function AnimationController:restoreRest()
	for name, joint in pairs(self.joints) do
		if joint.Parent then
			local rest = self.restC0[name]

			if rest then
				joint.C0 = rest
			end
		end
	end

	self.returningToRest = false
	self.blendFrom = nil
end

-- ==========================================================================
-- Per-frame update
-- ==========================================================================

--[[
	Called every RenderStepped. Computes the pose and writes the joints.
]]
function AnimationController:update(dt: number)
	-- Dead characters keep the rest pose.
	if self.humanoid.Health <= 0 then
		if self.current or self.returningToRest then
			self:restoreRest()
			self.current = nil
		end
		return
	end

	-- Held pose (block): cross-fade in once, then hold forever.
	if self.heldPose then
		local target = self.heldPose

		if not self.holdReached then
			local alpha = Easing.Back(blendAlpha(self.blendFromAt, self.blendDuration))

			local blended: { [string]: CFrame } = {}

			for name in pairs(self.joints) do
				local from = (self.blendFrom and self.blendFrom[name]) or CFrame.identity
				local to = target[name] or CFrame.identity
				blended[name] = CFrame.new(from.Position:Lerp(to.Position, alpha))
					* from.Rotation:Lerp(to.Rotation, alpha)
			end

			if alpha >= 1 then
				-- Snap to the exact target so the pose stops drifting.
				self.holdReached = true
				self.currentPose = target
			else
				self.currentPose = blended
			end
		else
			self.currentPose = target
		end

		self:writePose(self.currentPose)
		return
	end

	if not self.current then
		-- Blending back to rest.
		if self.returningToRest then
			local alpha = Easing.Quad(blendAlpha(self.blendFromAt, self.blendDuration))

			if alpha >= 1 then
				self:restoreRest()
				return
			end

			for name, joint in pairs(self.joints) do
				if joint.Parent then
					local rest = self.restC0[name]
					local from = (self.blendFrom and self.blendFrom[name]) or CFrame.identity

					if rest then
						joint.C0 = rest * CFrame.new(from.Position:Lerp(Vector3.zero, alpha))
							* from.Rotation:Lerp(CFrame.identity.Rotation, alpha)
					end
				end
			end
		end

		return
	end

	-- Normal playback.
	local elapsed = os.clock() - self.startedAt
	local animation = self.current
	local duration = animation.duration or 1

	-- Hold the last frame (FinisherDive etc.) until something stops us.
	if elapsed > duration and animation.holdLast then
		elapsed = duration
	end

	local targetPose = samplePose(animation, elapsed)

	-- Cross-fade in from the previous pose.
	local fadeAlpha = 1

	if self.blendDuration > 0 then
		fadeAlpha = Easing.Sine(blendAlpha(self.blendFromAt, self.blendDuration))
	end

	local finalPose: { [string]: CFrame } = {}

	for name in pairs(self.joints) do
		local to = targetPose[name] or CFrame.identity

		if fadeAlpha < 1 then
			local from = (self.blendFrom and self.blendFrom[name]) or CFrame.identity
			local position = from.Position:Lerp(to.Position, fadeAlpha)
			local rotation = from.Rotation:Lerp(to.Rotation, fadeAlpha)
			finalPose[name] = CFrame.new(position) * rotation
		else
			finalPose[name] = to
		end
	end

	self.currentPose = finalPose
	self:writePose(finalPose)

	-- Natural end: blend back to rest.
	if elapsed >= duration and not animation.holdLast then
		self:hideAfter(duration)
	end
end

--[[
	Queues the blend back to the rest pose at the end of a clip.
]]
function AnimationController:hideAfter(duration: number)
	if self.hideScheduled then
		return
	end
	self.hideScheduled = true

	local clip = self.current

	task.delay(math.max(duration - (os.clock() - self.startedAt), 0) + 0.001, function()
		self.hideScheduled = false

		-- Only stop if no new clip replaced this one.
		if self.current == clip then
			self:stop(0.14)
		end
	end)
end

--[[
	Writes a pose to the actual joints.
]]
function AnimationController:writePose(pose: { [string]: CFrame })
	for name, joint in pairs(self.joints) do
		if joint.Parent then
			local rest = self.restC0[name]
			local offset = pose[name]

			if rest and offset then
				local composed = rest * offset

				-- Never write a NaN CFrame: it corrupts the rig permanently.
				local position = composed.Position

				if position.X == position.X and position.Y == position.Y and position.Z == position.Z then
					joint.C0 = composed
				end
			end
		end
	end
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function AnimationController:destroy()
	Controllers[self.character] = nil
	self:restoreRest()
	self.maid:clean()
	setmetatable(self, nil)
end

--[[
	Cleans up a character's controller (call when it is removed).
]]
function AnimationController.release(character: Model)
	local existing = Controllers[character]

	if existing then
		existing:destroy()
	end
end

-- ==========================================================================
-- Convenience: pick a clip by move id
-- ==========================================================================

--[[
	Plays the correct clip for a broadcast move id.
]]
function AnimationController:playMove(moveId: string, comboIndex: number?)
	local animation: any = nil

	if moveId == "Punch" then
		animation = AnimationLibrary.getPunch(comboIndex or 1)
	elseif moveId == "Punch1" or moveId == "Punch2" or moveId == "Punch3" or moveId == "Punch4" then
		animation = AnimationLibrary.get(moveId)
	elseif moveId == "Heavy" then
		animation = AnimationLibrary.Heavy
	elseif moveId == "Uppercut" then
		animation = AnimationLibrary.Uppercut
	elseif moveId == "Dash" then
		animation = AnimationLibrary.Dash
	elseif moveId == "Block" then
		animation = AnimationLibrary.Block
	elseif moveId == "FinisherCrouch" then
		animation = AnimationLibrary.FinisherCrouch
	elseif moveId == "FinisherDive" then
		animation = AnimationLibrary.FinisherDive
	elseif moveId == "FinisherRecovery" then
		animation = AnimationLibrary.FinisherRecovery
	end

	if animation then
		self:play(animation)
	end
end

return AnimationController
