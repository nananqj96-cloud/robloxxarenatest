--!strict
--[[
	AnimationLibrary
	=================
	Every move's animation, written as data — no uploaded Animation assets.

	A keyframe is:
		{ t = 0.0, pose = { RightShoulder = CFrame.Angles(...), ... }, ease = "Quad" }

	The pose table is a map of Motor6D name -> CFrame *offset* from the joint's
	rest C0. Offsets compose on top of the real R15 rest pose, so the character
	keeps its proportions and the animation still looks correct if you swap
	bodies.

	Supported joints (all real R15 Motor6D names):
		RootJoint (R15 "Root"), Waist, Neck,
		RightShoulder, RightElbow, RightWrist,
		LeftShoulder,  LeftElbow,  LeftWrist,
		RightHip, RightKnee, RightAnkle,
		LeftHip,  LeftKnee,  LeftAnkle

	Easing names: Quad, Back, Elastic, Exponential, Sine, Linear.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/AnimationLibrary.lua -> ModuleScript
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local AnimationLibrary = {}

-- Shortcut constructors. Angles in degrees for readability.
local ANG = CFrame.Angles
local rad = math.rad
local new = CFrame.new

--[[
	Builds a pose from readable arguments.
	All arguments are optional degrees / studs.
]]
local function pose(parts: { [string]: CFrame }): { [string]: CFrame }
	return parts
end

-- ==========================================================================
-- Shared poses
-- ==========================================================================

-- Neutral, resting stance. Used as the first and last keyframe everywhere so
-- blends always land back on the default animate script's idle.
local IDLE = pose({
	RootJoint = new(0, 0, 0),
	Waist = ANG(0, 0, 0),
	Neck = ANG(0, 0, 0),
	RightShoulder = ANG(0, 0, rad(-6)),
	RightElbow = ANG(0, 0, rad(-8)),
	RightWrist = ANG(0, 0, 0),
	LeftShoulder = ANG(0, 0, rad(6)),
	LeftElbow = ANG(0, 0, rad(-8)),
	LeftWrist = ANG(0, 0, 0),
	RightHip = ANG(0, 0, 0),
	RightKnee = ANG(0, 0, 0),
	RightAnkle = ANG(0, 0, 0),
	LeftHip = ANG(0, 0, 0),
	LeftKnee = ANG(0, 0, 0),
	LeftAnkle = ANG(0, 0, 0),
})

-- Both fists up in a boxing guard. Used as the anticipation for most moves.
local GUARD = pose({
	RootJoint = new(0, 0, 0),
	Waist = ANG(0, rad(-14), 0),
	Neck = ANG(0, 0, 0),
	RightShoulder = ANG(rad(30), rad(-10), rad(-62)),
	RightElbow = ANG(0, rad(-24), rad(-104)),
	RightWrist = ANG(0, rad(-10), 0),
	LeftShoulder = ANG(rad(24), rad(10), rad(58)),
	LeftElbow = ANG(0, rad(24), rad(-96)),
	LeftWrist = ANG(0, rad(10), 0),
	RightHip = ANG(rad(-12), 0, 0),
	RightKnee = ANG(rad(16), 0, 0),
	RightAnkle = ANG(rad(-4), 0, 0),
	LeftHip = ANG(rad(10), 0, 0),
	LeftKnee = ANG(rad(14), 0, 0),
	LeftAnkle = ANG(rad(-4), 0, 0),
})

-- ==========================================================================
-- 1. M1 PUNCH COMBO (4 hits)
-- ==========================================================================

-- Hit 1: right straight. Anticipation pulls the right shoulder back, then
-- it fires forward with a torso twist and a short lunge.
AnimationLibrary.Punch1 = {
	name = "Punch1",
	hitFrame = 0.14,
	duration = 0.40,
	keyframes = {
		{
			t = 0,
			ease = "Quad",
			pose = IDLE,
		},
		{
			t = 0.05,
			ease = "Back", -- anticipation: shoulder pulled back
			pose = pose({
				RootJoint = new(0, 0, 0.15),
				Waist = ANG(0, rad(18), 0),
				Neck = ANG(0, rad(-6), 0),
				RightShoulder = ANG(rad(14), rad(-18), rad(-40)),
				RightElbow = ANG(0, 0, rad(-118)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(18), rad(14), rad(40)),
				LeftElbow = ANG(0, 0, rad(-92)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-10), 0, 0),
				RightKnee = ANG(rad(14), 0, 0),
				RightAnkle = ANG(rad(-4), 0, 0),
				LeftHip = ANG(rad(8), 0, 0),
				LeftKnee = ANG(rad(12), 0, 0),
				LeftAnkle = ANG(rad(-2), 0, 0),
			}),
		},
		{
			t = 0.14,
			ease = "Exponential", -- strike: full extension, body twists in
			pose = pose({
				RootJoint = new(0, 0, -0.45),
				Waist = ANG(0, rad(-34), 0),
				Neck = ANG(0, rad(6), 0),
				RightShoulder = ANG(rad(84), rad(6), rad(-6)),
				RightElbow = ANG(0, 0, rad(-4)),
				RightWrist = ANG(0, 0, rad(6)),
				LeftShoulder = ANG(rad(10), rad(16), rad(64)),
				LeftElbow = ANG(0, 0, rad(-120)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(6), 0, 0),
				RightKnee = ANG(rad(6), 0, 0),
				RightAnkle = ANG(rad(0), 0, 0),
				LeftHip = ANG(rad(-14), 0, 0),
				LeftKnee = ANG(rad(20), 0, 0),
				LeftAnkle = ANG(rad(-6), 0, 0),
			}),
		},
		{
			t = 0.20,
			ease = "Sine", -- follow through
			pose = pose({
				RootJoint = new(0, 0, -0.2),
				Waist = ANG(0, rad(-20), 0),
				Neck = ANG(0, rad(4), 0),
				RightShoulder = ANG(rad(60), rad(4), rad(-22)),
				RightElbow = ANG(0, 0, rad(-30)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(14), rad(14), rad(56)),
				LeftElbow = ANG(0, 0, rad(-108)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(2), 0, 0),
				RightKnee = ANG(rad(8), 0, 0),
				RightAnkle = ANG(0, 0, 0),
				LeftHip = ANG(rad(-8), 0, 0),
				LeftKnee = ANG(rad(14), 0, 0),
				LeftAnkle = ANG(rad(-4), 0, 0),
			}),
		},
		{
			t = 0.40,
			ease = "Sine",
			pose = IDLE,
		},
	},
}

-- Hit 2: left hook. Body rotates the other way; elbow stays bent (hook shape).
AnimationLibrary.Punch2 = {
	name = "Punch2",
	hitFrame = 0.15,
	duration = 0.42,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.06,
			ease = "Back",
			pose = pose({
				RootJoint = new(0, 0, 0.12),
				Waist = ANG(0, rad(-22), 0),
				Neck = ANG(0, rad(4), 0),
				RightShoulder = ANG(rad(20), rad(-12), rad(-56)),
				RightElbow = ANG(0, 0, rad(-104)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(16), rad(24), rad(34)),
				LeftElbow = ANG(0, 0, rad(-112)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-8), 0, 0),
				RightKnee = ANG(rad(12), 0, 0),
				RightAnkle = ANG(rad(-2), 0, 0),
				LeftHip = ANG(rad(10), 0, 0),
				LeftKnee = ANG(rad(14), 0, 0),
				LeftAnkle = ANG(rad(-4), 0, 0),
			}),
		},
		{
			t = 0.15,
			ease = "Exponential", -- hook: elbow stays at ~90, shoulder swings across
			pose = pose({
				RootJoint = new(0, 0, -0.38),
				Waist = ANG(0, rad(38), 0),
				Neck = ANG(0, rad(-8), 0),
				RightShoulder = ANG(rad(16), rad(-16), rad(-72)),
				RightElbow = ANG(0, 0, rad(-116)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(88), rad(-26), rad(30)),
				LeftElbow = ANG(0, 0, rad(-76)),
				LeftWrist = ANG(0, rad(-14), rad(-10)),
				RightHip = ANG(rad(-3), 0, 0),
				RightKnee = ANG(rad(8), 0, 0),
				RightAnkle = ANG(0, 0, 0),
				LeftHip = ANG(rad(-4), 0, 0),
				LeftKnee = ANG(rad(10), 0, 0),
				LeftAnkle = ANG(rad(-2), 0, 0),
			}),
		},
		{
			t = 0.22,
			ease = "Sine",
			pose = pose({
				RootJoint = new(0, 0, -0.16),
				Waist = ANG(0, rad(22), 0),
				Neck = ANG(0, rad(-4), 0),
				RightShoulder = ANG(rad(18), rad(-14), rad(-64)),
				RightElbow = ANG(0, 0, rad(-108)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(54), rad(-12), rad(48)),
				LeftElbow = ANG(0, 0, rad(-92)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-4), 0, 0),
				RightKnee = ANG(rad(10), 0, 0),
				RightAnkle = ANG(0, 0, 0),
				LeftHip = ANG(rad(0), 0, 0),
				LeftKnee = ANG(rad(8), 0, 0),
				LeftAnkle = ANG(0, 0, 0),
			}),
		},
		{ t = 0.42, ease = "Sine", pose = IDLE },
	},
}

-- Hit 3: right body punch with a forward step. Deep crouch, torso dips,
-- the whole root drops and pushes forward — bigger lunge than hits 1 and 2.
AnimationLibrary.Punch3 = {
	name = "Punch3",
	hitFrame = 0.18,
	duration = 0.50,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.07,
			ease = "Back",
			pose = pose({
				RootJoint = new(0, -0.35, 0.1),
				Waist = ANG(0, rad(20), rad(-10)),
				Neck = ANG(rad(14), rad(-8), 0),
				RightShoulder = ANG(rad(40), rad(-10), rad(-46)),
				RightElbow = ANG(0, 0, rad(-124)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(24), rad(16), rad(46)),
				LeftElbow = ANG(0, 0, rad(-88)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-24), 0, rad(4)),
				RightKnee = ANG(rad(36), 0, 0),
				RightAnkle = ANG(rad(-12), 0, 0),
				LeftHip = ANG(rad(16), 0, rad(-4)),
				LeftKnee = ANG(rad(28), 0, 0),
				LeftAnkle = ANG(rad(-8), 0, 0),
			}),
		},
		{
			t = 0.18,
			ease = "Exponential", -- body blow, driven by the legs
			pose = pose({
				RootJoint = new(0, -0.7, -0.7),
				Waist = ANG(rad(-6), rad(-40), rad(12)),
				Neck = ANG(rad(-18), rad(10), 0),
				RightShoulder = ANG(rad(58), rad(-2), rad(-16)),
				RightElbow = ANG(0, 0, rad(-26)),
				RightWrist = ANG(0, 0, rad(8)),
				LeftShoulder = ANG(rad(18), rad(20), rad(72)),
				LeftElbow = ANG(0, 0, rad(-124)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(24), 0, 0),
				RightKnee = ANG(rad(34), 0, 0),
				RightAnkle = ANG(rad(-10), 0, 0),
				LeftHip = ANG(rad(-34), 0, 0),
				LeftKnee = ANG(rad(48), 0, 0),
				LeftAnkle = ANG(rad(-16), 0, 0),
			}),
		},
		{
			t = 0.27,
			ease = "Sine",
			pose = pose({
				RootJoint = new(0, -0.4, -0.3),
				Waist = ANG(rad(-2), rad(-24), rad(6)),
				Neck = ANG(rad(-8), rad(6), 0),
				RightShoulder = ANG(rad(46), rad(-4), rad(-34)),
				RightElbow = ANG(0, 0, rad(-56)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(16), rad(16), rad(66)),
				LeftElbow = ANG(0, 0, rad(-112)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(12), 0, 0),
				RightKnee = ANG(rad(24), 0, 0),
				RightAnkle = ANG(rad(-8), 0, 0),
				LeftHip = ANG(rad(-16), 0, 0),
				LeftKnee = ANG(rad(28), 0, 0),
				LeftAnkle = ANG(rad(-10), 0, 0),
			}),
		},
		{ t = 0.50, ease = "Sine", pose = IDLE },
	},
}

-- Hit 4: spinning back-fist. The big one. A full 360 spin around the Y axis,
-- arm extended, finishing in a wide stance with maximum torso rotation.
AnimationLibrary.Punch4 = {
	name = "Punch4",
	hitFrame = 0.34,
	duration = 0.85,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.10,
			ease = "Back", -- coil: wind the whole body up
			pose = pose({
				RootJoint = new(0, -0.3, 0.2),
				Waist = ANG(0, rad(56), rad(-8)),
				Neck = ANG(0, rad(8), rad(10)),
				RightShoulder = ANG(rad(30), rad(-30), rad(-34)),
				RightElbow = ANG(0, 0, rad(-112)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(34), rad(24), rad(52)),
				LeftElbow = ANG(0, 0, rad(-126)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-20), 0, rad(6)),
				RightKnee = ANG(rad(34), 0, 0),
				RightAnkle = ANG(rad(-12), 0, 0),
				LeftHip = ANG(rad(18), 0, rad(-6)),
				LeftKnee = ANG(rad(30), 0, 0),
				LeftAnkle = ANG(rad(-10), 0, 0),
			}),
		},
		{
			t = 0.22,
			ease = "Sine", -- mid-spin: back to the camera
			pose = pose({
				RootJoint = ANG(0, rad(190), 0),
				Waist = ANG(0, rad(-10), 0),
				Neck = ANG(0, rad(30), 0),
				RightShoulder = ANG(rad(70), rad(0), rad(-14)),
				RightElbow = ANG(0, 0, rad(-30)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(20), rad(20), rad(60)),
				LeftElbow = ANG(0, 0, rad(-100)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-8), 0, 0),
				RightKnee = ANG(rad(18), 0, 0),
				RightAnkle = ANG(rad(-6), 0, 0),
				LeftHip = ANG(rad(8), 0, 0),
				LeftKnee = ANG(rad(16), 0, 0),
				LeftAnkle = ANG(rad(-6), 0, 0),
			}),
		},
		{
			t = 0.34,
			ease = "Exponential", -- the back-fist connects at full extension
			pose = pose({
				RootJoint = ANG(0, rad(360), 0) * new(0, 0, -0.6),
				Waist = ANG(0, rad(-52), rad(10)),
				Neck = ANG(rad(-6), rad(28), 0),
				RightShoulder = ANG(rad(92), rad(-8), rad(4)),
				RightElbow = ANG(0, 0, rad(-2)),
				RightWrist = ANG(0, 0, rad(-8)),
				LeftShoulder = ANG(rad(14), rad(22), rad(78)),
				LeftElbow = ANG(0, 0, rad(-132)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(14), 0, rad(-8)),
				RightKnee = ANG(rad(26), 0, 0),
				RightAnkle = ANG(rad(-8), 0, 0),
				LeftHip = ANG(rad(-22), 0, rad(8)),
				LeftKnee = ANG(rad(32), 0, 0),
				LeftAnkle = ANG(rad(-10), 0, 0),
			}),
		},
		{
			t = 0.44,
			ease = "Sine", -- follow through, still spinning
			pose = pose({
				RootJoint = ANG(0, rad(392), 0) * new(0, 0, -0.3),
				Waist = ANG(0, rad(-30), rad(6)),
				Neck = ANG(0, rad(16), 0),
				RightShoulder = ANG(rad(66), rad(-6), rad(-18)),
				RightElbow = ANG(0, 0, rad(-34)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(16), rad(20), rad(70)),
				LeftElbow = ANG(0, 0, rad(-122)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(6), 0, 0),
				RightKnee = ANG(rad(16), 0, 0),
				RightAnkle = ANG(rad(-4), 0, 0),
				LeftHip = ANG(rad(-10), 0, 0),
				LeftKnee = ANG(rad(20), 0, 0),
				LeftAnkle = ANG(rad(-6), 0, 0),
			}),
		},
		{ t = 0.85, ease = "Sine", pose = IDLE },
	},
}

-- ==========================================================================
-- 2. HEAVY PUNCH
-- ==========================================================================

-- Slow, over-the-shoulder windup with a held charge pose, then a huge
-- straight right. The charge pose is held between t=0.32 and the config's
-- ChargeTime so the glow has time to read.
AnimationLibrary.Heavy = {
	name = "Heavy",
	hitFrame = 0.52,
	duration = 1.05,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.14,
			ease = "Sine",
			pose = pose({
				RootJoint = new(0, -0.15, 0.3),
				Waist = ANG(0, rad(34), rad(-6)),
				Neck = ANG(0, rad(6), rad(-14)),
				RightShoulder = ANG(rad(20), rad(-34), rad(-28)),
				RightElbow = ANG(0, 0, rad(-128)),
				RightWrist = ANG(0, rad(-16), 0),
				LeftShoulder = ANG(rad(28), rad(22), rad(44)),
				LeftElbow = ANG(0, 0, rad(-96)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-18), 0, 0),
				RightKnee = ANG(rad(28), 0, 0),
				RightAnkle = ANG(rad(-10), 0, 0),
				LeftHip = ANG(rad(14), 0, 0),
				LeftKnee = ANG(rad(24), 0, 0),
				LeftAnkle = ANG(rad(-8), 0, 0),
			}),
		},
		{
			t = 0.42,
			ease = "Sine", -- held charge: fist cocked far back, subtle tremble
			pose = pose({
				RootJoint = new(0, -0.6, 0.55),
				Waist = ANG(0, rad(52), rad(-10)),
				Neck = ANG(rad(10), rad(-20), 0),
				RightShoulder = ANG(rad(10), rad(-46), rad(-18)),
				RightElbow = ANG(0, 0, rad(-140)),
				RightWrist = ANG(0, rad(-24), 0),
				LeftShoulder = ANG(rad(36), rad(26), rad(40)),
				LeftElbow = ANG(0, 0, rad(-110)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-30), 0, 0),
				RightKnee = ANG(rad(44), 0, 0),
				RightAnkle = ANG(rad(-16), 0, 0),
				LeftHip = ANG(rad(24), 0, 0),
				LeftKnee = ANG(rad(36), 0, 0),
				LeftAnkle = ANG(rad(-12), 0, 0),
			}),
		},
		{
			t = 0.52,
			ease = "Exponential", -- release: maximum reach + full hip drive
			pose = pose({
				RootJoint = new(0, -0.3, -1.1),
				Waist = ANG(0, rad(-56), rad(14)),
				Neck = ANG(rad(-10), rad(18), 0),
				RightShoulder = ANG(rad(96), rad(2), rad(6)),
				RightElbow = ANG(0, 0, rad(0)),
				RightWrist = ANG(0, 0, rad(10)),
				LeftShoulder = ANG(rad(8), rad(26), rad(84)),
				LeftElbow = ANG(0, 0, rad(-140)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(26), 0, 0),
				RightKnee = ANG(rad(14), 0, 0),
				RightAnkle = ANG(rad(-4), 0, 0),
				LeftHip = ANG(rad(-30), 0, 0),
				LeftKnee = ANG(rad(40), 0, 0),
				LeftAnkle = ANG(rad(-14), 0, 0),
			}),
		},
		{
			t = 0.66,
			ease = "Sine",
			pose = pose({
				RootJoint = new(0, -0.15, -0.6),
				Waist = ANG(0, rad(-32), rad(8)),
				Neck = ANG(rad(-4), rad(10), 0),
				RightShoulder = ANG(rad(66), rad(0), rad(-16)),
				RightElbow = ANG(0, 0, rad(-30)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(14), rad(22), rad(72)),
				LeftElbow = ANG(0, 0, rad(-124)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(14), 0, 0),
				RightKnee = ANG(rad(18), 0, 0),
				RightAnkle = ANG(rad(-6), 0, 0),
				LeftHip = ANG(rad(-16), 0, 0),
				LeftKnee = ANG(rad(24), 0, 0),
				LeftAnkle = ANG(rad(-8), 0, 0),
			}),
		},
		{ t = 1.05, ease = "Sine", pose = IDLE },
	},
}

-- ==========================================================================
-- 3. UPPERCUT
-- ==========================================================================

-- Deep crouch, then explode upward. The root rises so the character visibly
-- hops, and the punching arm traces a rising arc.
AnimationLibrary.Uppercut = {
	name = "Uppercut",
	hitFrame = 0.30,
	duration = 0.75,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.12,
			ease = "Back", -- deep crouch, fist dropped low
			pose = pose({
				RootJoint = new(0, -1.0, 0.15),
				Waist = ANG(rad(18), rad(20), rad(-14)),
				Neck = ANG(rad(-14), rad(-8), 0),
				RightShoulder = ANG(rad(-46), rad(-16), rad(-30)),
				RightElbow = ANG(0, 0, rad(-44)),
				RightWrist = ANG(0, 0, rad(-16)),
				LeftShoulder = ANG(rad(26), rad(20), rad(48)),
				LeftElbow = ANG(0, 0, rad(-96)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-50), 0, rad(6)),
				RightKnee = ANG(rad(76), 0, 0),
				RightAnkle = ANG(rad(-28), 0, 0),
				LeftHip = ANG(rad(-44), 0, rad(-6)),
				LeftKnee = ANG(rad(70), 0, 0),
				LeftAnkle = ANG(rad(-26), 0, 0),
			}),
		},
		{
			t = 0.30,
			ease = "Exponential", -- rising punch, body fully extended upward
			pose = pose({
				RootJoint = new(0, 0.45, -0.35),
				Waist = ANG(rad(-16), rad(-30), rad(10)),
				Neck = ANG(rad(20), rad(14), 0),
				RightShoulder = ANG(rad(-128), rad(0), rad(6)),
				RightElbow = ANG(0, 0, rad(-6)),
				RightWrist = ANG(0, 0, rad(4)),
				LeftShoulder = ANG(rad(4), rad(24), rad(88)),
				LeftElbow = ANG(0, 0, rad(-132)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-10), 0, 0),
				RightKnee = ANG(rad(6), 0, 0),
				RightAnkle = ANG(rad(16), 0, 0),
				LeftHip = ANG(rad(8), 0, 0),
				LeftKnee = ANG(rad(10), 0, 0),
				LeftAnkle = ANG(rad(12), 0, 0),
			}),
		},
		{
			t = 0.42,
			ease = "Sine", -- apex, arm overhead
			pose = pose({
				RootJoint = new(0, 0.3, -0.2),
				Waist = ANG(rad(-10), rad(-18), rad(6)),
				Neck = ANG(rad(14), rad(8), 0),
				RightShoulder = ANG(rad(-150), rad(0), rad(0)),
				RightElbow = ANG(0, 0, rad(-18)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(8), rad(22), rad(80)),
				LeftElbow = ANG(0, 0, rad(-120)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-6), 0, 0),
				RightKnee = ANG(rad(12), 0, 0),
				RightAnkle = ANG(rad(10), 0, 0),
				LeftHip = ANG(rad(4), 0, 0),
				LeftKnee = ANG(rad(14), 0, 0),
				LeftAnkle = ANG(rad(8), 0, 0),
			}),
		},
		{ t = 0.75, ease = "Sine", pose = IDLE },
	},
}

-- ==========================================================================
-- 4. DASH / SIDESTEP
-- ==========================================================================

-- A low, fast SIDESTEP to the left of the character. The C0 offsets in this
-- animation are relative to the root, so the lean reads as a lateral shift.
AnimationLibrary.Dash = {
	name = "Dash",
	hitFrame = 0.05,
	duration = 0.32,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.05,
			ease = "Exponential",
			pose = pose({
				RootJoint = new(-0.5, -0.5, 0),
				Waist = ANG(0, 0, rad(22)),
				Neck = ANG(0, 0, rad(-10)),
				RightShoulder = ANG(rad(40), rad(-10), rad(-70)),
				RightElbow = ANG(0, 0, rad(-100)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(20), rad(10), rad(70)),
				LeftElbow = ANG(0, 0, rad(-90)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-20), 0, rad(10)),
				RightKnee = ANG(rad(30), 0, 0),
				RightAnkle = ANG(rad(-10), 0, 0),
				LeftHip = ANG(rad(16), 0, rad(-10)),
				LeftKnee = ANG(rad(26), 0, 0),
				LeftAnkle = ANG(rad(-8), 0, 0),
			}),
		},
		{
			t = 0.18,
			ease = "Sine",
			pose = pose({
				RootJoint = new(-0.2, -0.25, 0),
				Waist = ANG(0, 0, rad(10)),
				Neck = ANG(0, 0, rad(-4)),
				RightShoulder = ANG(rad(30), rad(-8), rad(-54)),
				RightElbow = ANG(0, 0, rad(-84)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(16), rad(8), rad(56)),
				LeftElbow = ANG(0, 0, rad(-76)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-10), 0, rad(4)),
				RightKnee = ANG(rad(16), 0, 0),
				RightAnkle = ANG(rad(-6), 0, 0),
				LeftHip = ANG(rad(8), 0, rad(-4)),
				LeftKnee = ANG(rad(14), 0, 0),
				LeftAnkle = ANG(rad(-4), 0, 0),
			}),
		},
		{ t = 0.32, ease = "Sine", pose = IDLE },
	},
}

-- ==========================================================================
-- 5. BLOCK (held)
-- ==========================================================================

-- The block has no duration: the controller cross-fades into GUARD and holds
-- it until block is released. It is a single frame with a long duration.
AnimationLibrary.Block = {
	name = "Block",
	hitFrame = 0,
	duration = 0.001,
	holdPose = pose({
		RootJoint = new(0, -0.3, 0.1),
		Waist = ANG(rad(6), rad(-26), 0),
		Neck = ANG(rad(-8), rad(12), 0),
		RightShoulder = ANG(rad(64), rad(-18), rad(-44)),
		RightElbow = ANG(0, 0, rad(-104)),
		RightWrist = ANG(0, 0, rad(-6)),
		LeftShoulder = ANG(rad(58), rad(16), rad(42)),
		LeftElbow = ANG(0, 0, rad(-100)),
		LeftWrist = ANG(0, 0, rad(6)),
		RightHip = ANG(rad(-24), 0, 0),
		RightKnee = ANG(rad(34), 0, 0),
		RightAnkle = ANG(rad(-12), 0, 0),
		LeftHip = ANG(rad(16), 0, 0),
		LeftKnee = ANG(rad(28), 0, 0),
		LeftAnkle = ANG(rad(-10), 0, 0),
	}),
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.12,
			ease = "Back",
			pose = pose({
				RootJoint = new(0, -0.3, 0.1),
				Waist = ANG(rad(6), rad(-26), 0),
				Neck = ANG(rad(-8), rad(12), 0),
				RightShoulder = ANG(rad(64), rad(-18), rad(-44)),
				RightElbow = ANG(0, 0, rad(-104)),
				RightWrist = ANG(0, 0, rad(-6)),
				LeftShoulder = ANG(rad(58), rad(16), rad(42)),
				LeftElbow = ANG(0, 0, rad(-100)),
				LeftWrist = ANG(0, 0, rad(6)),
				RightHip = ANG(rad(-24), 0, 0),
				RightKnee = ANG(rad(34), 0, 0),
				RightAnkle = ANG(rad(-12), 0, 0),
				LeftHip = ANG(rad(16), 0, 0),
				LeftKnee = ANG(rad(28), 0, 0),
				LeftAnkle = ANG(rad(-10), 0, 0),
			}),
		},
	},
}

-- ==========================================================================
-- 6. FINISHER POSES
-- ==========================================================================

-- Each phase of the finisher uses its own short clip; the server drives the
-- timing, the client just plays the matching clip.

AnimationLibrary.FinisherCrouch = {
	name = "FinisherCrouch",
	hitFrame = 0,
	duration = 0.55,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.3,
			ease = "Back",
			pose = pose({
				RootJoint = new(0, -1.3, 0.2),
				Waist = ANG(rad(24), rad(-20), 0),
				Neck = ANG(rad(-24), rad(16), 0),
				RightShoulder = ANG(rad(50), rad(-20), rad(-30)),
				RightElbow = ANG(0, 0, rad(-130)),
				RightWrist = ANG(0, 0, rad(-10)),
				LeftShoulder = ANG(rad(50), rad(20), rad(30)),
				LeftElbow = ANG(0, 0, rad(-130)),
				LeftWrist = ANG(0, 0, rad(10)),
				RightHip = ANG(rad(-60), 0, 0),
				RightKnee = ANG(rad(88), 0, 0),
				RightAnkle = ANG(rad(-32), 0, 0),
				LeftHip = ANG(rad(-60), 0, 0),
				LeftKnee = ANG(rad(88), 0, 0),
				LeftAnkle = ANG(rad(-32), 0, 0),
			}),
		},
		{ t = 0.55, ease = "Sine", pose = pose({
			RootJoint = new(0, -1.3, 0.2),
			Waist = ANG(rad(24), rad(-20), 0),
			Neck = ANG(rad(-24), rad(16), 0),
			RightShoulder = ANG(rad(50), rad(-20), rad(-30)),
			RightElbow = ANG(0, 0, rad(-130)),
			RightWrist = ANG(0, 0, rad(-10)),
			LeftShoulder = ANG(rad(50), rad(20), rad(30)),
			LeftElbow = ANG(0, 0, rad(-130)),
			LeftWrist = ANG(0, 0, rad(10)),
			RightHip = ANG(rad(-60), 0, 0),
			RightKnee = ANG(rad(88), 0, 0),
			RightAnkle = ANG(rad(-32), 0, 0),
			LeftHip = ANG(rad(-60), 0, 0),
			LeftKnee = ANG(rad(88), 0, 0),
			LeftAnkle = ANG(rad(-32), 0, 0),
		}) },
	},
}

AnimationLibrary.FinisherDive = {
	name = "FinisherDive",
	hitFrame = 0,
	duration = 0.6,
	keyframes = {
		{ t = 0, ease = "Quad", pose = IDLE },
		{
			t = 0.2,
			ease = "Exponential", -- fist-first, pitched forward, legs trailing
			pose = pose({
				RootJoint = ANG(rad(-72), 0, 0),
				Waist = ANG(rad(16), 0, 0),
				Neck = ANG(rad(28), 0, 0),
				RightShoulder = ANG(rad(150), 0, rad(-4)),
				RightElbow = ANG(0, 0, rad(-6)),
				RightWrist = ANG(0, 0, rad(4)),
				LeftShoulder = ANG(rad(30), rad(-30), rad(-20)),
				LeftElbow = ANG(0, 0, rad(-60)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(24), 0, rad(6)),
				RightKnee = ANG(rad(30), 0, 0),
				RightAnkle = ANG(rad(24), 0, 0),
				LeftHip = ANG(rad(18), 0, rad(-6)),
				LeftKnee = ANG(rad(24), 0, 0),
				LeftAnkle = ANG(rad(22), 0, 0),
			}),
		},
		{ t = 0.6, ease = "Sine", pose = pose({
			RootJoint = ANG(rad(-78), 0, 0),
			Waist = ANG(rad(14), 0, 0),
			Neck = ANG(rad(30), 0, 0),
			RightShoulder = ANG(rad(156), 0, rad(-4)),
			RightElbow = ANG(0, 0, rad(-4)),
			RightWrist = ANG(0, 0, rad(4)),
			LeftShoulder = ANG(rad(26), rad(-28), rad(-18)),
			LeftElbow = ANG(0, 0, rad(-56)),
			LeftWrist = ANG(0, 0, 0),
			RightHip = ANG(rad(22), 0, rad(6)),
			RightKnee = ANG(rad(26), 0, 0),
			RightAnkle = ANG(rad(22), 0, 0),
			LeftHip = ANG(rad(16), 0, rad(-6)),
			LeftKnee = ANG(rad(20), 0, 0),
			LeftAnkle = ANG(rad(20), 0, 0),
		}) },
	},
}

AnimationLibrary.FinisherRecovery = {
	name = "FinisherRecovery",
	hitFrame = 0,
	duration = 0.9,
	keyframes = {
		{
			t = 0,
			ease = "Quad",
			pose = pose({
				RootJoint = ANG(rad(-20), 0, 0) * new(0, -0.9, 0),
				Waist = ANG(rad(24), 0, 0),
				Neck = ANG(rad(20), 0, 0),
				RightShoulder = ANG(rad(76), rad(-6), rad(-40)),
				RightElbow = ANG(0, 0, rad(-30)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(40), rad(24), rad(54)),
				LeftElbow = ANG(0, 0, rad(-96)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-52), 0, 0),
				RightKnee = ANG(rad(78), 0, 0),
				RightAnkle = ANG(rad(-28), 0, 0),
				LeftHip = ANG(rad(10), 0, 0),
				LeftKnee = ANG(rad(30), 0, 0),
				LeftAnkle = ANG(rad(-12), 0, 0),
			}),
		},
		{
			t = 0.5,
			ease = "Back",
			pose = pose({
				RootJoint = new(0, -0.2, 0),
				Waist = ANG(rad(4), rad(-10), 0),
				Neck = ANG(rad(-4), rad(6), 0),
				RightShoulder = ANG(rad(26), rad(-8), rad(-32)),
				RightElbow = ANG(0, 0, rad(-40)),
				RightWrist = ANG(0, 0, 0),
				LeftShoulder = ANG(rad(24), rad(10), rad(34)),
				LeftElbow = ANG(0, 0, rad(-44)),
				LeftWrist = ANG(0, 0, 0),
				RightHip = ANG(rad(-8), 0, 0),
				RightKnee = ANG(rad(14), 0, 0),
				RightAnkle = ANG(rad(-4), 0, 0),
				LeftHip = ANG(rad(6), 0, 0),
				LeftKnee = ANG(rad(12), 0, 0),
				LeftAnkle = ANG(rad(-4), 0, 0),
			}),
		},
		{ t = 0.9, ease = "Sine", pose = IDLE },
	},
}

-- ==========================================================================
-- Lookup helpers
-- ==========================================================================

--[[
	Returns the animation for a move id, or nil.
]]
function AnimationLibrary.get(moveId: string): any
	return (AnimationLibrary :: any)[moveId]
end

--[[
	Maps an M1 combo step (1-4) to its animation id.
]]
function AnimationLibrary.getPunch(step: number): any
	local clamped = math.clamp(step, 1, 4)
	return (AnimationLibrary :: any)["Punch" .. clamped]
end

--[[
	The neutral pose other animations blend from.
]]
AnimationLibrary.IDLE = IDLE
AnimationLibrary.GUARD = GUARD

return AnimationLibrary
