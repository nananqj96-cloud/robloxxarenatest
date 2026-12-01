--!strict
--[[
	Sounds
	======
	Every SoundId in the game, in one place.

	>>> ALL IDS BELOW ARE PLACEHOLDERS <<<
	They are stock/legacy Roblox asset ids so the system makes noise out of
	the box. Replace each one with your own upload. Anything you leave blank
	("") is skipped silently, so you can mute a sound by emptying it.

	Each entry has:
		id       rbxassetid string ("" to disable)
		volume   0-1, scaled by distance for 3D sounds
		pitch    base PlaybackSpeed
		jitter   random +- applied to pitch each play (keeps it fresh)

	Rojo: ReplicatedStorage/Shared/Sounds.lua -> ModuleScript "Sounds"
]]

local Sounds = {}

-- ==========================================================================
-- WHOOSH / SWING SOUNDS  (played at the attacker's hand)
-- ==========================================================================

Sounds.Swing = {
	punch = { id = "rbxassetid://12221967", volume = 0.45, pitch = 1.15, jitter = 0.12 }, -- REPLACE ME
	heavy = { id = "rbxassetid://12221967", volume = 0.65, pitch = 0.8, jitter = 0.08 }, -- REPLACE ME
	uppercut = { id = "rbxassetid://12221967", volume = 0.55, pitch = 1.35, jitter = 0.1 }, -- REPLACE ME
	dash = { id = "rbxassetid://12221967", volume = 0.4, pitch = 1.6, jitter = 0.15 }, -- REPLACE ME
}

-- ==========================================================================
-- IMPACT SOUNDS  (played at the point of contact)
-- ==========================================================================

Sounds.Impact = {
	punch = { id = "rbxassetid://12221971", volume = 0.55, pitch = 1.1, jitter = 0.12 }, -- REPLACE ME
	punchHeavy = { id = "rbxassetid://12221971", volume = 0.7, pitch = 0.9, jitter = 0.1 }, -- REPLACE ME
	heavy = { id = "rbxassetid://12221971", volume = 0.9, pitch = 0.65, jitter = 0.08 }, -- REPLACE ME
	uppercut = { id = "rbxassetid://12221971", volume = 0.7, pitch = 1.35, jitter = 0.1 }, -- REPLACE ME
	finisher = { id = "rbxassetid://12221971", volume = 1, pitch = 0.5, jitter = 0.05 }, -- REPLACE ME
	block = { id = "rbxassetid://9125402735", volume = 0.6, pitch = 1.4, jitter = 0.1 }, -- REPLACE ME
}

-- ==========================================================================
-- UI / FEEDBACK SOUNDS
-- ==========================================================================

Sounds.Gui = {
	-- Unlock burst when the finisher becomes available.
	finisherUnlock = { id = "rbxassetid://12221967", volume = 0.7, pitch = 1.8, jitter = 0.04 }, -- REPLACE ME
	-- Combo counter tick.
	comboTick = { id = "rbxassetid://12221967", volume = 0.3, pitch = 2.0, jitter = 0.2 }, -- REPLACE ME
	-- Slot press.
	slotPress = { id = "rbxassetid://12221967", volume = 0.25, pitch = 1.5, jitter = 0.15 }, -- REPLACE ME
	-- Error / not ready.
	denied = { id = "rbxassetid://12221971", volume = 0.35, pitch = 0.8, jitter = 0.05 }, -- REPLACE ME
}

-- ==========================================================================
-- FINISHER CINEMATIC SOUNDS
-- ==========================================================================

Sounds.Finisher = {
	-- Rising charge while crouching.
	charge = { id = "rbxassetid://12221967", volume = 0.6, pitch = 0.7, jitter = 0 }, -- REPLACE ME
	-- High-pitched ring during the eye flash.
	eyeRing = { id = "rbxassetid://12221967", volume = 0.5, pitch = 2.2, jitter = 0 }, -- REPLACE ME
	-- Whoosh on the launch.
	launch = { id = "rbxassetid://12221967", volume = 0.8, pitch = 1.4, jitter = 0.05 }, -- REPLACE ME
	-- Wind rushing during the dive.
	dive = { id = "rbxassetid://12221967", volume = 0.9, pitch = 0.9, jitter = 0 }, -- REPLACE ME
	-- The impact boom.
	boom = { id = "rbxassetid://12221971", volume = 1, pitch = 0.45, jitter = 0.03 }, -- REPLACE ME
	-- Rumble while the crater settles.
	rumble = { id = "rbxassetid://12221971", volume = 0.5, pitch = 0.6, jitter = 0.05 }, -- REPLACE ME
}

-- ==========================================================================
-- Helpers
-- ==========================================================================

--[[
	Pulls one entry by group and key, e.g. Sounds.resolve(Sounds.Impact, "heavy").
	Returns nil when the id is empty so callers can skip playing.
]]
function Sounds.resolve(
	group: { [string]: { id: string, volume: number, pitch: number, jitter: number } },
	key: string
): { id: string, volume: number, pitch: number, jitter: number }?
	local entry = group[key]

	if not entry or entry.id == "" then
		return nil
	end

	return entry
end

return Sounds
