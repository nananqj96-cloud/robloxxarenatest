--!strict
--[[
	Types
	=====
	Shared Luau type definitions. Import with:

		local Types = require(ReplicatedStorage.Shared.Types)
		local state: Types.CombatState = "Idle"

	Types are erased at runtime, so this file costs nothing.
]]

local Types = {}

-- --------------------------------------------------------------------------
-- Combat state machine
-- --------------------------------------------------------------------------

-- The single authoritative state a character can be in.
export type CombatState =
	"Idle"
	| "Attacking"
	| "Blocking"
	| "Stunned"
	| "Finisher"
	| "Dead"

-- --------------------------------------------------------------------------
-- Moves
-- --------------------------------------------------------------------------

export type MoveId =
	"Punch"
	| "Heavy"
	| "Uppercut"
	| "Dash"
	| "Block"
	| "Finisher"

-- One keyframe of a procedural animation.
export type JointPose = {
	-- Rotation in degrees applied to the Motor6D's C0.
	rx: number?,
	ry: number?,
	rz: number?,
	-- Optional positional offset in studs.
	x: number?,
	y: number?,
	z: number?,
}

export type Pose = { [string]: JointPose }

export type Keyframe = {
	time: number,
	pose: Pose,
	-- Easing used to reach THIS keyframe from the previous one.
	easing: Enum.EasingStyle?,
	direction: Enum.EasingDirection?,
}

export type MoveAnimation = {
	-- Total length of the move in seconds.
	length: number,
	keyframes: { Keyframe },
	-- Joint names to animate (everything else is left alone).
	joints: { string }?,
}

-- --------------------------------------------------------------------------
-- Networking payloads
-- --------------------------------------------------------------------------

-- Client -> server: "I want to perform this move".
export type AttackRequest = {
	move: MoveId,
	comboIndex: number?,
	-- Where the client thinks the target is (server re-validates).
	direction: Vector3?,
}

-- Server -> client: play this move's animation on this character.
export type MoveBroadcast = {
	character: Model,
	move: MoveId,
	comboIndex: number?,
}

-- Server -> client: a hit landed.
export type HitBroadcast = {
	position: Vector3,
	normal: Vector3,
	move: MoveId,
	damage: number,
	-- True when this hit completed the combo (finisher unlock moment).
	comboComplete: boolean?,
}

-- Server -> client: run the finisher cinematic.
export type FinisherBroadcast = {
	player: Player,
	target: Model,
	impactPosition: Vector3,
}

-- --------------------------------------------------------------------------
-- Misc
-- --------------------------------------------------------------------------

-- Per-player server-side combat record.
export type PlayerRecord = {
	state: CombatState,
	-- -math.huge means "never" (0 is a valid os.clock() right after boot)
	lastAttackAt: number,
	comboIndex: number,
	comboConnected: number,
	finisherReady: boolean,
	lastFinisherAt: number,
	requestTimestamps: { number },
}

export type DummyStats = {
	hits: number,
	damage: number,
	firstHitAt: number?,
	lastHitAt: number?,
}

return Types
