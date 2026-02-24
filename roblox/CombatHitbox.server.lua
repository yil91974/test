--[[
	CombatHitbox.server.lua
	Place this Script in ServerScriptService.

	Creates one welded hitbox part for every player character.
	This script guards against duplicate runtime copies.
]]

local Players = game:GetService("Players")

if _G.__CombatHitboxServerRunning then
	warn("[CombatHitbox] Duplicate script detected; skipping this copy.")
	return
end
_G.__CombatHitboxServerRunning = true

local HITBOX_NAME = "CombatHitbox"
local HITBOX_SIZE = Vector3.new(4, 6, 4)
local HITBOX_TRANSPARENCY = 0.8

local function getOrCreateHitbox(player)
	local character = player.Character
	if not character then
		return nil
	end

	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not rootPart then
		return nil
	end

	local existing = character:FindFirstChild(HITBOX_NAME)
	if existing and existing:IsA("BasePart") then
		return existing
	end

	local hitbox = Instance.new("Part")
	hitbox.Name = HITBOX_NAME
	hitbox.Size = HITBOX_SIZE
	hitbox.Transparency = HITBOX_TRANSPARENCY
	hitbox.CanCollide = false
	hitbox.CanTouch = false
	hitbox.CanQuery = true
	hitbox.Massless = true
	hitbox.Anchored = false
	hitbox.CFrame = rootPart.CFrame
	hitbox.Parent = character

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = rootPart
	weld.Part1 = hitbox
	weld.Parent = hitbox

	return hitbox
end

local function onCharacterAdded(player)
	task.defer(function()
		if player.Parent ~= Players then
			return
		end
		getOrCreateHitbox(player)
	end)
end

Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function()
		onCharacterAdded(player)
	end)
	if player.Character then
		onCharacterAdded(player)
	end
end)

for _, player in Players:GetPlayers() do
	player.CharacterAdded:Connect(function()
		onCharacterAdded(player)
	end)
	if player.Character then
		onCharacterAdded(player)
	end
end
