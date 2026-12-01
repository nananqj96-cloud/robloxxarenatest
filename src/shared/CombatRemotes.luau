--!strict
--[[
	CombatRemotes
	==============
	Creates and returns every RemoteEvent the combat system needs, safely.

	Both the server and the client call get(). Whichever runs first creates
	the folder and remotes; the other simply finds them. This removes the race
	where a client tries to wait for a remote the server has not made yet, and
	removes the need to hand-place RemoteEvents in Studio.

		local Remotes = require(ReplicatedStorage.Shared.CombatRemotes).get()
		Remotes.Attack:FireServer(...)

	Rojo: ReplicatedStorage/Shared/CombatRemotes.lua -> ModuleScript
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CombatRemotes = {}

local FOLDER_NAME = "CombatRemotes"

-- Every remote and which direction it travels.
--   C2S = client to server    S2C = server to client    S2C_ALL = broadcast
local REMOTE_NAMES = {
	"AttackRequest", -- C2S: player wants to perform a move
	"BlockRequest", -- C2S: player wants to start/stop blocking
	"MoveBroadcast", -- S2C_ALL: play a move animation on a character
	"HitBroadcast", -- S2C_ALL: a hit landed (VFX, sound, damage number)
	"FinisherBroadcast", -- S2C_ALL: run the finisher cinematic
	"FinisherImpact", -- S2C_ALL: the cinematic's impact frame
	"StateChanged", -- S2C: this player's own state changed
	"ComboUpdated", -- S2C: this player's combo / finisher counters
	"Notice", -- S2C: small toast messages ("No target in range")
}

export type RemoteSet = {
	AttackRequest: RemoteEvent,
	BlockRequest: RemoteEvent,
	MoveBroadcast: RemoteEvent,
	HitBroadcast: RemoteEvent,
	FinisherBroadcast: RemoteEvent,
	FinisherImpact: RemoteEvent,
	StateChanged: RemoteEvent,
	ComboUpdated: RemoteEvent,
	Notice: RemoteEvent,
}

local cached: RemoteSet? = nil

local function isServer(): boolean
	return RunService:IsServer()
end

--[[
	Returns the remote folder, creating it if this is the server.
]]
local function getFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)

	if existing and existing:IsA("Folder") then
		return existing
	end

	if not isServer() then
		-- A client must never create replicated objects; wait instead.
		return ReplicatedStorage:WaitForChild(FOLDER_NAME, 30) :: Folder
	end

	local folder = Instance.new("Folder")
	folder.Name = FOLDER_NAME
	-- Parent last so the folder appears fully populated.
	for _, name in ipairs(REMOTE_NAMES) do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
	end
	folder.Parent = ReplicatedStorage

	return folder
end

--[[
	Returns a table of every remote, creating them on the server if needed.
]]
function CombatRemotes.get(): RemoteSet
	if cached then
		return cached
	end

	local folder = getFolder()
	local set = {} :: any

	for _, name in ipairs(REMOTE_NAMES) do
		local remote = folder:FindFirstChild(name)

		if remote and remote:IsA("RemoteEvent") then
			set[name] = remote
		elseif isServer() then
			local created = Instance.new("RemoteEvent")
			created.Name = name
			created.Parent = folder
			set[name] = created
		else
			set[name] = folder:WaitForChild(name, 30) :: RemoteEvent
		end
	end

	cached = set
	return set
end

--[[
	Server only: destroys the folder, e.g. when hot-reloading in Studio.
]]
function CombatRemotes.destroy()
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if folder then
		folder:Destroy()
	end
	cached = nil
end

return CombatRemotes
