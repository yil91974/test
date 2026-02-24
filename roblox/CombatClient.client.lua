--[[
	CombatClient.client.lua
	Place this LocalScript in StarterPlayerScripts.

	Client combat input + animation:
	- Sends M1 attack requests
	- Holds right mouse to block
	- Tap F to parry
	- Plays punch combo animations locally
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local localPlayer = Players.LocalPlayer

local function readCombatConfigFromModule(module)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end

	local ok, configOrError = pcall(function()
		return require(module)
	end)
	if not ok or type(configOrError) ~= "table" then
		return nil
	end

	if type(configOrError.Combat) ~= "table" then
		return nil
	end

	return configOrError.Combat
end

local function resolveCombatConfig()
	local direct = readCombatConfigFromModule(script:FindFirstChild("MovementConfig"))
	if direct then
		return direct
	end

	local playerScripts = localPlayer:FindFirstChild("PlayerScripts")
	if playerScripts then
		for _, descendant in ipairs(playerScripts:GetDescendants()) do
			if descendant:IsA("ModuleScript") and descendant.Name == "MovementConfig" then
				local cfg = readCombatConfigFromModule(descendant)
				if cfg then
					return cfg
				end
			end
		end
	end

	local replicatedModule = ReplicatedStorage:FindFirstChild("MovementConfig")
	local replicated = readCombatConfigFromModule(replicatedModule)
	if replicated then
		return replicated
	end

	return {}
end

local CombatConfig = resolveCombatConfig()

local ATTACK_COOLDOWN = 0.12
local COMBO_RESET_TIME = 1

local remotesFolder = ReplicatedStorage:WaitForChild("CombatRemotes")
local attackRequestEvent = remotesFolder:WaitForChild("AttackRequest")
local blockRequestEvent = remotesFolder:WaitForChild("BlockRequest")
local parryRequestEvent = remotesFolder:WaitForChild("ParryRequest")
local stateEvent = remotesFolder:WaitForChild("CombatState")

local animator
local comboTracks = {}
local lastAttackAt = 0
local comboIndex = 0
local comboExpiresAt = 0

local equippedSlot = 0
local inventory = { "", "", "", "", "", "", "", "", "", "" }
local isBlocking = false
local isStunned = false

local function normalizeAnimationId(animationId)
	if animationId == nil then
		return nil
	end

	if typeof(animationId) == "number" then
		return "rbxassetid://" .. tostring(animationId)
	end

	if typeof(animationId) ~= "string" then
		return nil
	end

	local trimmed = animationId:match("^%s*(.-)%s*$")
	if trimmed == "" then
		return nil
	end

	local directId = trimmed:match("^(%d+)$")
	if directId then
		return "rbxassetid://" .. directId
	end

	if trimmed:match("^rbxassetid://%d+$") then
		return trimmed
	end

	local queryId = trimmed:match("[?&]id=(%d+)")
	if queryId then
		return "rbxassetid://" .. queryId
	end

	local pathId = trimmed:match("/(%d+)")
	if pathId then
		return "rbxassetid://" .. pathId
	end

	return nil
end

local function getPunchAnimationIds()
	local ids = {}

	if type(CombatConfig.PunchComboAnimationIds) == "table" then
		for _, animationId in ipairs(CombatConfig.PunchComboAnimationIds) do
			table.insert(ids, animationId)
		end
	end

	if #ids == 0 then
		table.insert(ids, CombatConfig.PunchAnimationId or "")
	end

	local hasAnyValid = false
	for _, animationId in ipairs(ids) do
		if normalizeAnimationId(animationId) then
			hasAnyValid = true
			break
		end
	end
	if not hasAnyValid then
		warn("[CombatClient] No valid Punch animation id found. Set MovementConfig.Combat.PunchAnimationId.")
	end

	return ids
end

local function createTrackFromId(animationId)
	if not animator then
		return nil
	end

	local normalized = normalizeAnimationId(animationId)
	if not normalized then
		return nil
	end

	local animation = Instance.new("Animation")
	animation.AnimationId = normalized
	local ok, trackOrError = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	animation:Destroy()

	if not ok then
		warn("[CombatClient] Failed to load punch animation:", trackOrError)
		return nil
	end

	local track = trackOrError
	track.Priority = Enum.AnimationPriority.Action
	track.Looped = false
	return track
end

local function loadPunchTracks(character)
	comboTracks = {}
	animator = nil

	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end

	for _, animationId in ipairs(getPunchAnimationIds()) do
		local track = createTrackFromId(animationId)
		if track then
			table.insert(comboTracks, track)
		end
	end
end

local function stopAllPunchTracks()
	for _, track in ipairs(comboTracks) do
		if track.IsPlaying then
			track:Stop(0.03)
		end
	end
end

local function playComboAnimation()
	if #comboTracks == 0 then
		return
	end

	local now = os.clock()
	if now > comboExpiresAt then
		comboIndex = 0
	end

	comboIndex += 1
	if comboIndex > 3 then
		comboIndex = 1
	end
	comboExpiresAt = now + COMBO_RESET_TIME

	local trackIndex = comboIndex
	if trackIndex > #comboTracks then
		trackIndex = ((comboIndex - 1) % #comboTracks) + 1
	end

	stopAllPunchTracks()
	comboTracks[trackIndex]:Play(0.03)
end

local function canAttack()
	if isStunned or isBlocking then
		return false
	end

	if equippedSlot ~= 1 then
		return false
	end

	return inventory[1] == "Punch"
end

local function performAttack()
	if not canAttack() then
		return
	end

	local now = os.clock()
	if now - lastAttackAt < ATTACK_COOLDOWN then
		return
	end
	lastAttackAt = now

	attackRequestEvent:FireServer()
	playComboAnimation()
end

stateEvent.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end

	if type(payload.inventory) == "table" then
		for slotIndex = 1, 10 do
			inventory[slotIndex] = payload.inventory[slotIndex] or ""
		end
	end

	equippedSlot = payload.equippedSlot or 0
	isBlocking = payload.isBlocking == true
	isStunned = payload.isStunned == true
end)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		performAttack()
	elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
		blockRequestEvent:FireServer(true)
	elseif input.KeyCode == Enum.KeyCode.F then
		parryRequestEvent:FireServer()
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		blockRequestEvent:FireServer(false)
	end
end)

localPlayer.CharacterAdded:Connect(loadPunchTracks)
if localPlayer.Character then
	loadPunchTracks(localPlayer.Character)
end
