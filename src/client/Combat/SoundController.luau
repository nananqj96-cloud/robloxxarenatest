--!strict
--[[
	SoundController
	================
	Plays every combat sound. 3D sounds come from a real part in the world so
	they attenuate and pan correctly; UI sounds are 2D.

	All ids live in Shared/Sounds.lua and are marked REPLACE ME. Empty ids
	are skipped, which means you can silence a category without editing code.

	Every Sound instance is created, played and destroyed — nothing is left
	parented to the character or workspace.

	Rojo: StarterPlayer/StarterPlayerScripts/Combat/SoundController.lua -> ModuleScript
]]

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Maid = require(Shared:WaitForChild("Maid"))
local Sounds = require(Shared:WaitForChild("Sounds"))

local SoundController = {}
SoundController.__index = SoundController

-- ==========================================================================
-- Internals
-- ==========================================================================

--[[
	Applies a random pitch/volume jitter so repeated hits do not sound
	robotic.
]]
local function withJitter(entry: { id: string, volume: number, pitch: number, jitter: number })
	return {
		id = entry.id,
		volume = math.clamp(entry.volume * (1 + (math.random() - 0.5) * 0.15), 0, 1),
		pitch = math.max(0.2, entry.pitch * (1 + (math.random() - 0.5) * 2 * entry.jitter)),
	}
end

export type SoundController = {
	maid: any,
	volume: number,
	-- methods
	playAt: (self: SoundController, group: any, key: string, position: Vector3, parent: Instance?) -> Sound?,
	playOn: (self: SoundController, group: any, key: string, part: BasePart) -> Sound?,
	play2d: (self: SoundController, group: any, key: string) -> Sound?,
	playImpact: (self: SoundController, moveId: string, position: Vector3, blocked: boolean) -> Sound?,
	playSwing: (self: SoundController, moveId: string, part: BasePart) -> Sound?,
	playGui: (self: SoundController, key: string) -> Sound?,
	playFinisher: (self: SoundController, key: string, position: Vector3?) -> Sound?,
	destroy: (self: SoundController) -> (),
}

function SoundController.new(): SoundController
	local self = setmetatable({
		maid = Maid.new(),
		volume = 1,
	}, SoundController)

	return self
end

-- ==========================================================================
-- Core play helpers
-- ==========================================================================

--[[
	Creates a Sound, plays it, and cleans it up when it finishes (or after a
	timeout, in case Ended never fires for a placeholder id).
]]
local function playSound(
	parent: Instance,
	entry: { id: string, volume: number, pitch: number },
	globalVolume: number
): Sound?
	if entry.id == "" then
		return nil
	end

	local sound = Instance.new("Sound")
	sound.Name = "CombatSound"
	sound.SoundId = entry.id
	sound.Volume = entry.volume * globalVolume
	sound.PlaybackSpeed = entry.pitch
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMinDistance = 8
	sound.RollOffMaxDistance = 140
	sound.Parent = parent

	sound:Play()

	-- Placeholder ids may not fire Ended; Debris guarantees cleanup.
	Debris:AddItem(sound, 8)

	return sound
end

--[[
	Plays a sound at a world position using a temporary anchored part.
]]
function SoundController:playAt(group: any, key: string, position: Vector3, parent: Instance?): Sound?
	local resolved = Sounds.resolve(group, key)

	if not resolved then
		return nil
	end

	local holder = Instance.new("Part")
	holder.Name = "SoundOrigin"
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CastShadow = false
	holder.Position = position
	holder.Parent = parent or Workspace

	local sound = playSound(holder, withJitter(resolved), self.volume)

	-- Free the holder shortly after playback starts.
	Debris:AddItem(holder, 6)

	return sound
end

--[[
	Plays a sound from an existing part (the attacker's hand), so it moves with
	the character and attenuates naturally.
]]
function SoundController:playOn(group: any, key: string, part: BasePart): Sound?
	local resolved = Sounds.resolve(group, key)

	if not resolved then
		return nil
	end

	if not part or not part.Parent then
		return nil
	end

	return playSound(part, withJitter(resolved), self.volume)
end

--[[
	Plays a 2D sound (UI feedback).
]]
function SoundController:play2d(group: any, key: string): Sound?
	local resolved = Sounds.resolve(group, key)

	if not resolved then
		return nil
	end

	return playSound(SoundService, withJitter(resolved), self.volume)
end

-- ==========================================================================
-- Semantic helpers (the ones the rest of the client calls)
-- ==========================================================================

--[[
	Plays the correct impact sound for a move.
]]
function SoundController:playImpact(moveId: string, position: Vector3, blocked: boolean): Sound?
	if blocked then
		return self:playAt(Sounds.Impact, "block", position)
	end

	local key = "punch"

	if moveId == "Heavy" then
		key = "heavy"
	elseif moveId == "Uppercut" then
		key = "uppercut"
	elseif moveId == "Finisher" then
		key = "finisher"
	elseif moveId == "Punch4" then
		key = "punchHeavy"
	end

	return self:playAt(Sounds.Impact, key, position)
end

--[[
	Plays the correct swing/whoosh for a move, from the attacker's hand.
]]
function SoundController:playSwing(moveId: string, part: BasePart): Sound?
	local key = "punch"

	if moveId == "Heavy" then
		key = "heavy"
	elseif moveId == "Uppercut" then
		key = "uppercut"
	elseif moveId == "Dash" then
		key = "dash"
	end

	return self:playOn(Sounds.Swing, key, part)
end

--[[
	Plays a GUI sound by key (finisherUnlock, comboTick, slotPress, denied).
]]
function SoundController:playGui(key: string): Sound?
	return self:play2d(Sounds.Gui, key)
end

--[[
	Plays a finisher sound by key, optionally 3D at a position.
]]
function SoundController:playFinisher(key: string, position: Vector3?): Sound?
	if position then
		return self:playAt(Sounds.Finisher, key, position)
	end

	return self:play2d(Sounds.Finisher, key)
end

-- ==========================================================================
-- Teardown
-- ==========================================================================

function SoundController:destroy()
	-- Kill any sound this controller made that is still playing.
	for _, child in ipairs(SoundService:GetChildren()) do
		if child:IsA("Sound") and child.Name == "CombatSound" then
			child:Destroy()
		end
	end

	self.maid:clean()
	setmetatable(self, nil)
end

return SoundController
