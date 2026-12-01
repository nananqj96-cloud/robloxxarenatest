--!strict
--[[
	CleanupLegacy
	==============
	Removes leftovers from the old knife / Blue-Jelly system.

	IMPORTANT: Rojo only ADDS and UPDATES instances. If you delete a file from
	your project folder, Rojo does NOT delete the matching instance that is
	already in your place. That is why the old GUI "kept showing up": the
	ScreenGui still lived in PlayerGui / StarterGui.

	This script runs on the client at join and deletes known legacy instances
	by name, from every container that matters. It prints what it removed so
	you can confirm the cleanup worked.

	It also handles the case where those names belong to *new* system objects:
	everything the new combat system creates uses different names, and the
	allow-list below protects them.

	Rojo: StarterPlayer/StarterPlayerScripts/CleanupLegacy.lua -> LocalScript
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local StarterPack = game:GetService("StarterPack")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

-- ==========================================================================
-- Configuration
-- ==========================================================================

-- Every name used by the old system. Matching is exact, case sensitive.
local LEGACY_GUI_NAMES = {
	"KnifeGui",
	"JellyGui",
	"KnifeHUD",
	"JellyHUD",
	"CombatGui_Legacy",
	"BlueJellyGui",
	"KnifeViewmodelGui",
	"TestGui",
	"MainGui",
	"ScreenGuiKnife",
}

local LEGACY_OBJECT_NAMES = {
	"Viewmodel",
	"KnifeViewmodel",
	"ViewModel",
	"KnifeEffects",
	"Effects",
	"KnifeServer",
	"KnifeClient",
	"KnifeConfig",
	"JellyEffects",
	"KnifeRemotes",
	"OldRemotes",
}

-- Folders this system legitimately owns. Never touch their contents.
local PROTECTED_NAMES = {
	"CombatGui",
	"ComboDummies",
	"CombatCraters",
	"CombatRemotes",
	"Combat",
	"Shared",
	"DebrisCleanup",
}

-- ==========================================================================
-- Helpers
-- ==========================================================================

local removed: { string } = {}

local function isProtected(instance: Instance): boolean
	local current: Instance? = instance

	while current do
		if table.find(PROTECTED_NAMES, current.Name) then
			return true
		end
		current = current.Parent
	end

	return false
end

--[[
	Destroys every child of `container` whose name is in `names`.
]]
local function sweep(container: Instance, names: { string }, label: string)
	for _, child in ipairs(container:GetChildren()) do
		if table.find(names, child.Name) and not isProtected(child) then
			local where = child:GetFullName()
			child:Destroy()
			table.insert(removed, ("%s  (%s)"):format(where, label))
		end
	end
end

-- ==========================================================================
-- Run
-- ==========================================================================

local function runCleanup()
	removed = {}

	-- 1. PlayerGui: this is where the old ScreenGui actually lived.
	sweep(player:WaitForChild("PlayerGui"), LEGACY_GUI_NAMES, "PlayerGui")
	sweep(player:WaitForChild("PlayerGui"), LEGACY_OBJECT_NAMES, "PlayerGui")

	-- 2. StarterGui: Rojo does not remove these, they re-clone on respawn.
	sweep(StarterGui, LEGACY_GUI_NAMES, "StarterGui")

	-- 3. StarterPack: old Tool named "Knife".
	for _, child in ipairs(StarterPack:GetChildren()) do
		if child:IsA("Tool") and (child.Name == "Knife" or child.Name == "JellyKnife") then
			table.insert(removed, ("%s  (StarterPack)"):format(child:GetFullName()))
			child:Destroy()
		end
	end

	-- 4. ReplicatedStorage: old remotes and effect folders.
	local replicatedGui = ReplicatedStorage:FindFirstChild("GUI")
	if replicatedGui and not isProtected(replicatedGui) then
		table.insert(removed, ("%s  (ReplicatedStorage)"):format(replicatedGui:GetFullName()))
		replicatedGui:Destroy()
	end
	sweep(ReplicatedStorage, LEGACY_OBJECT_NAMES, "ReplicatedStorage")

	-- 5. Workspace: leftover effect parts and old viewmodels.
	for _, child in ipairs(Workspace:GetChildren()) do
		if table.find(LEGACY_OBJECT_NAMES, child.Name) and not isProtected(child) then
			table.insert(removed, ("%s  (Workspace)"):format(child:GetFullName()))
			child:Destroy()
		end
	end

	-- 6. Lighting: the old ColorCorrection / Bloom effects.
	local Lighting = game:GetService("Lighting")

	for _, child in ipairs(Lighting:GetChildren()) do
		if child:IsA("ColorCorrectionEffect") or child:IsA("BloomEffect") or child:IsA("BlurEffect") then
			-- Only remove ones the old system made, matched by name.
			if child.Name == "KnifeColorCorrection"
				or child.Name == "KnifeBloom"
				or child.Name == "KnifeBlur"
				or child.Name == "JellyBloom"
				or child.Name == "CombatColorCorrection_Legacy"
			then
				table.insert(removed, ("%s  (Lighting)"):format(child:GetFullName()))
				child:Destroy()
			end
		end
	end

	-- 7. The character: old viewmodel parts parented to the character.
	local character = player.Character

	if character then
		for _, child in ipairs(character:GetChildren()) do
			if table.find(LEGACY_OBJECT_NAMES, child.Name) and not isProtected(child) then
				table.insert(removed, ("%s  (Character)"):format(child:GetFullName()))
				child:Destroy()
			end
		end
	end
end

-- Run now, and again whenever the character respawns (some old systems
-- re-created their GUI on respawn).
runCleanup()

player.CharacterAdded:Connect(function()
	task.wait(0.5)
	runCleanup()
end)

-- ==========================================================================
-- Report
-- ==========================================================================

if #removed > 0 then
	print(("[CleanupLegacy] Removed %d legacy instance(s):"):format(#removed))

	for _, line in ipairs(removed) do
		print("  - " .. line)
	end

	print("[CleanupLegacy] If any old GUI still appears, check StarterGui in Studio:")
	print("[CleanupLegacy]   Rojo does NOT delete instances that were removed from the filesystem.")
else
	print("[CleanupLegacy] No legacy knife/GUI instances found. All clean.")
end
