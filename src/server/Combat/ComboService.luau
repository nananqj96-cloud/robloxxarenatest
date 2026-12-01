--!strict
--[[
	ComboService
	=============
	Server-authoritative combo tracking and the combat state machine.

	This is where "cheating" is stopped: the client may only *ask* to attack.
	Whether a combo connected, how many hits landed, and whether the finisher
	is unlocked are all decided here and stored on the server.

	States
		Idle        can start any move
		Attacking   mid-move, cannot start another
		Blocking    holding guard
		Stunned     hit reaction / hit stop, cannot act
		Finisher    locked into the cinematic
		Dead        character is dead

	States are mirrored to the client through the ComboUpdated remote and to
	the player as attributes (FinisherReady, CombatState, ComboHits) so the
	GUI can react without extra remotes.

	Rojo: ServerScriptService/Combat/ComboService.lua -> ModuleScript
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))

local ComboService = {}

-- ==========================================================================
-- Per-player records
-- ==========================================================================

export type Record = {
	state: string,
	stateUntil: number,
	lastAttackAt: number,
	comboIndex: number,
	comboConnected: number,
	finisherReady: boolean,
	finisherUnlockedOnce: boolean,
	lastFinisherAt: number,
	lastHitAt: number,
	requestTimestamps: { number },
	-- Set while the finisher cinematic owns this player.
	finisherLock: boolean,
}

local records: { [Player]: Record } = {}

-- Callbacks other services hook into.
local onStateChanged: ((player: Player, state: string) -> ())? = nil
local onComboChanged: ((player: Player, hits: number, ready: boolean) -> ())? = nil

local function now(): number
	return os.clock()
end

local function newRecord(): Record
	return {
		state = "Idle",
		stateUntil = 0,
		-- Timestamps use -math.huge as "never". Using 0 would break on a
		-- freshly started server where os.clock() is still near zero.
		lastAttackAt = -math.huge,
		comboIndex = 0,
		comboConnected = 0,
		finisherReady = false,
		finisherUnlockedOnce = false,
		lastFinisherAt = -math.huge,
		lastHitAt = -math.huge,
		requestTimestamps = {},
		finisherLock = false,
	}
end

-- ==========================================================================
-- Setup
-- ==========================================================================

function ComboService.setCallbacks(callbacks: {
	onStateChanged: ((player: Player, state: string) -> ())?,
	onComboChanged: ((player: Player, hits: number, ready: boolean) -> ())?,
})
	onStateChanged = callbacks.onStateChanged
	onComboChanged = callbacks.onComboChanged
end

local function pushAttributes(player: Player, record: Record)
	player:SetAttribute("CombatState", record.state)
	player:SetAttribute("ComboHits", record.comboConnected)
	player:SetAttribute("FinisherReady", record.finisherReady)
end

local function notifyState(player: Player, record: Record, state: string)
	record.state = state
	pushAttributes(player, record)

	if Config.Debug.States then
		print(("[Combat] %s -> %s"):format(player.Name, state))
	end

	if onStateChanged then
		onStateChanged(player, state)
	end
end

local function notifyCombo(player: Player, record: Record)
	pushAttributes(player, record)

	if onComboChanged then
		onComboChanged(player, record.comboConnected, record.finisherReady)
	end
end

-- ==========================================================================
-- Record access
-- ==========================================================================

function ComboService.get(player: Player): Record
	local record = records[player]

	if not record then
		record = newRecord()
		records[player] = record
		pushAttributes(player, record)
	end

	return record
end

function ComboService.setupPlayer(player: Player)
	records[player] = newRecord()
	pushAttributes(player, records[player])

	player.CharacterAdded:Connect(function(character: Model)
		local record = ComboService.get(player)

		-- A fresh character always starts clean: no combo, no armed finisher.
		record.comboIndex = 0
		record.comboConnected = 0
		record.finisherReady = false
		record.finisherLock = false
		record.requestTimestamps = {}
		notifyState(player, record, "Idle")
		notifyCombo(player, record)

		local humanoid = character:WaitForChild("Humanoid", 10)

		if humanoid and humanoid:IsA("Humanoid") then
			humanoid.Died:Connect(function()
				local current = ComboService.get(player)
				current.comboIndex = 0
				current.comboConnected = 0
				current.finisherReady = false
				current.finisherLock = false
				notifyState(player, current, "Dead")
				notifyCombo(player, current)
			end)
		end
	end)
end

function ComboService.removePlayer(player: Player)
	records[player] = nil
end

-- ==========================================================================
-- State machine
-- ==========================================================================

--[[
	Can this player start a move right now?
]]
function ComboService.canAct(player: Player): boolean
	local record = ComboService.get(player)

	if record.state == "Dead" or record.state == "Finisher" then
		return false
	end

	-- Timed states such as Attacking / Stunned.
	if record.stateUntil > 0 and now() < record.stateUntil then
		return false
	end

	return true
end

--[[
	Puts the player into a temporary state for `duration` seconds.
]]
function ComboService.enterTimedState(
	player: Player,
	state: string,
	duration: number
)
	local record = ComboService.get(player)
	record.stateUntil = now() + duration
	notifyState(player, record, state)

	-- Return to Idle automatically when the timer expires.
	task.delay(duration, function()
		local current = records[player]

		if not current then
			return
		end

		if current.finisherLock then
			return
		end

		if now() >= current.stateUntil - 0.001 and current.state ~= "Dead" then
			current.stateUntil = 0
			notifyState(player, current, "Idle")
		end
	end)
end

--[[
	Forces a player back to Idle. Used by cleanup paths (death, respawn,
	finisher abort, leaving).

	IMPORTANT: this also revokes the finisher. A player who dies mid-combo
	must not respawn with the finisher still armed.
]]
function ComboService.resetPlayer(player: Player)
	local record = records[player]

	if not record then
		return
	end

	record.stateUntil = 0
	record.finisherLock = false
	record.comboIndex = 0
	record.comboConnected = 0
	record.finisherReady = false
	record.requestTimestamps = {}

	notifyState(player, record, "Idle")
	notifyCombo(player, record)
end

--[[
	Revokes the finisher without touching the current combo. Used when a
	player leaves or a finisher is aborted after being consumed.
]]
function ComboService.revokeFinisher(player: Player)
	local record = records[player]

	if not record then
		return
	end

	record.finisherReady = false
	notifyCombo(player, record)
end

-- ==========================================================================
-- Rate limiting
-- ==========================================================================

--[[
	Returns true if this request is allowed, false if it should be dropped.
	Uses a sliding one-second window.
]]
function ComboService.allowRequest(player: Player): boolean
	local record = ComboService.get(player)
	local timestamp = now()

	-- Drop anything older than one second.
	local kept = {}

	for _, value in ipairs(record.requestTimestamps) do
		if timestamp - value < 1 then
			table.insert(kept, value)
		end
	end

	record.requestTimestamps = kept

	if #kept >= Config.Combat.MaxRequestsPerSecond then
		return false
	end

	table.insert(record.requestTimestamps, timestamp)
	return true
end

--[[
	Checks the per-move cooldown. Returns true when the move may fire.
]]
function ComboService.consumeCooldown(player: Player, cooldown: number): boolean
	local record = ComboService.get(player)
	local timestamp = now()

	if timestamp - record.lastAttackAt < cooldown then
		return false
	end

	record.lastAttackAt = timestamp
	return true
end

-- ==========================================================================
-- Combo tracking
-- ==========================================================================

--[[
	Call when an M1 hit lands. Advances the chain and unlocks the finisher
	once Config.Finisher.UnlockCombo hits have connected in one chain.

	@return the new combo index (1-based), and whether the chain just completed
]]
function ComboService.registerComboHit(player: Player): (number, boolean)
	local record = ComboService.get(player)
	local timestamp = now()

	-- If the player waited too long, the chain restarted.
	if timestamp - record.lastHitAt > Config.Combat.ComboWindow then
		record.comboConnected = 0
		record.comboIndex = 0
	end

	record.comboIndex += 1
	record.comboConnected += 1
	record.lastHitAt = timestamp

	local completed = record.comboConnected >= Config.Finisher.UnlockCombo

	if completed and not record.finisherReady then
		record.finisherReady = true
		record.finisherUnlockedOnce = true
	end

	notifyCombo(player, record)

	return record.comboIndex, completed
end

--[[
	Call when the player's combo window expires without a hit.
]]
function ComboService.breakCombo(player: Player)
	local record = ComboService.get(player)

	if record.comboConnected == 0 then
		return
	end

	record.comboConnected = 0
	record.comboIndex = 0
	notifyCombo(player, record)
end

--[[
	Consumes the finisher, locking it again.
]]
function ComboService.consumeFinisher(player: Player): boolean
	local record = ComboService.get(player)

	if not record.finisherReady then
		return false
	end

	if now() - record.lastFinisherAt < Config.Finisher.Cooldown then
		return false
	end

	record.finisherReady = false
	record.lastFinisherAt = now()
	record.comboConnected = 0
	record.comboIndex = 0
	notifyCombo(player, record)

	return true
end

--[[
	Locks/unlocks the player for the finisher cinematic. While locked the
	state machine refuses all other moves.
]]
function ComboService.setFinisherLock(player: Player, locked: boolean)
	local record = ComboService.get(player)
	record.finisherLock = locked

	if locked then
		record.stateUntil = math.huge
		notifyState(player, record, "Finisher")
	else
		record.stateUntil = 0
		notifyState(player, record, "Idle")
	end
end

--[[
	Read-only snapshot for other services.
]]
function ComboService.isFinisherReady(player: Player): boolean
	return ComboService.get(player).finisherReady
end

return ComboService
