--[[
	WeaponSystem.server.lua
	Place this Script in ServerScriptService.

	Server-authoritative combat + inventory state:
	- 2-slot hotbar inventory replication
	- Equip/unequip handling
	- M1 punch combo attacks (3-hit)
	- Blocking + parry + stun resolution
	- Health sync for HUD
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local REMOTE_FOLDER_NAME = "CombatRemotes"
local ATTACK_EVENT_NAME = "AttackRequest"
local EQUIP_EVENT_NAME = "EquipRequest"
local BLOCK_EVENT_NAME = "BlockRequest"
local PARRY_EVENT_NAME = "ParryRequest"
local STATE_EVENT_NAME = "CombatState"

local HOTBAR_SIZE = 10
local EQUIPPED_NONE = 0

local COMBO_RESET_TIME = 1
local PER_TARGET_HIT_COOLDOWN = 0.15
local STAGGER_DURATION = 0.22
local FINAL_HIT_STUN_DURATION = 0.35

local BLOCK_DAMAGE_MULTIPLIER = 0.3
local BLOCK_ANGLE_DOT_THRESHOLD = -0.2

local PARRY_WINDOW_DURATION = 0.2
local PARRY_COOLDOWN = 1.2
local PARRY_STUN_DURATION = 1

local ATTACKS = {
	[1] = {
		damage = 10,
		cooldown = 0.25,
		lunge = 28,
		hitboxSize = Vector3.new(4.5, 4.5, 4.5),
		hitboxForwardOffset = 2.8,
	},
	[2] = {
		damage = 12,
		cooldown = 0.28,
		lunge = 30,
		hitboxSize = Vector3.new(4.8, 4.8, 4.8),
		hitboxForwardOffset = 3.1,
	},
	[3] = {
		damage = 16,
		cooldown = 0.42,
		lunge = 34,
		hitboxSize = Vector3.new(5.2, 5.0, 5.2),
		hitboxForwardOffset = 3.4,
		stunDuration = FINAL_HIT_STUN_DURATION,
	},
}

local remotesFolder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
if not remotesFolder then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = REMOTE_FOLDER_NAME
	remotesFolder.Parent = ReplicatedStorage
end

local function getOrCreateRemoteEvent(name)
	local remote = remotesFolder:FindFirstChild(name)
	if remote and remote:IsA("RemoteEvent") then
		return remote
	end

	local newRemote = Instance.new("RemoteEvent")
	newRemote.Name = name
	newRemote.Parent = remotesFolder
	return newRemote
end

local attackRequestEvent = getOrCreateRemoteEvent(ATTACK_EVENT_NAME)
local equipRequestEvent = getOrCreateRemoteEvent(EQUIP_EVENT_NAME)
local blockRequestEvent = getOrCreateRemoteEvent(BLOCK_EVENT_NAME)
local parryRequestEvent = getOrCreateRemoteEvent(PARRY_EVENT_NAME)
local combatStateEvent = getOrCreateRemoteEvent(STATE_EVENT_NAME)

local playerDataByUserId = {}

local function getCharacterHumanoidAndRoot(player)
	local character = player.Character
	if not character then
		return nil, nil, nil
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local rootPart = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not rootPart then
		return character, nil, nil
	end

	return character, humanoid, rootPart
end

local function getOrCreatePlayerData(player)
	local data = playerDataByUserId[player.UserId]
	if data then
		return data
	end

	data = {
		inventory = { "Punch", "", "", "", "", "", "", "", "", "" },
		equippedSlot = EQUIPPED_NONE,
		isBlocking = false,
		parryWindowUntil = 0,
		parryCooldownUntil = 0,
		stunnedUntil = 0,
		lastAttackAt = 0,
		comboIndex = 0,
		comboExpiresAt = 0,
		lastHitByHumanoid = {},
	}
	playerDataByUserId[player.UserId] = data
	return data
end

local function isPlayerStunned(data, now)
	return now < (data.stunnedUntil or 0)
end

local function clearCombatControlState(data)
	data.isBlocking = false
	data.parryWindowUntil = 0
end

local function buildInventoryPayload(inventory)
	local payload = {}
	for slotIndex = 1, HOTBAR_SIZE do
		payload[slotIndex] = inventory[slotIndex] or ""
	end
	return payload
end

local function getHealthPayload(player)
	local currentHealth = 0
	local maxHealth = 100

	local _, humanoid = getCharacterHumanoidAndRoot(player)
	if humanoid then
		currentHealth = math.max(humanoid.Health, 0)
		maxHealth = math.max(humanoid.MaxHealth, 1)
	end

	return currentHealth, maxHealth
end

local function sendCombatState(player)
	if player.Parent ~= Players then
		return
	end

	local data = getOrCreatePlayerData(player)
	local currentHealth, maxHealth = getHealthPayload(player)
	local now = os.clock()

	combatStateEvent:FireClient(player, {
		health = currentHealth,
		maxHealth = maxHealth,
		inventory = buildInventoryPayload(data.inventory),
		equippedSlot = data.equippedSlot,
		isBlocking = data.isBlocking,
		isStunned = isPlayerStunned(data, now),
		stunnedUntil = data.stunnedUntil,
	})
end

local function tryGetPlayerFromHumanoid(humanoid)
	if not humanoid then
		return nil
	end

	local model = humanoid.Parent
	if not model or not model:IsA("Model") then
		return nil
	end

	return Players:GetPlayerFromCharacter(model)
end

local function isBlockingAgainstAttacker(targetHumanoid, attackerRootPart)
	local targetModel = targetHumanoid.Parent
	if not targetModel then
		return false
	end

	local targetRoot = targetModel:FindFirstChild("HumanoidRootPart")
	if not targetRoot then
		return false
	end

	local toAttacker = (attackerRootPart.Position - targetRoot.Position)
	if toAttacker.Magnitude <= 0.001 then
		return true
	end

	local facingDot = targetRoot.CFrame.LookVector:Dot(toAttacker.Unit)
	return facingDot >= BLOCK_ANGLE_DOT_THRESHOLD
end

local function setStun(targetPlayer, duration)
	if not targetPlayer then
		return
	end

	local data = getOrCreatePlayerData(targetPlayer)
	local now = os.clock()
	local newStunUntil = now + duration
	if newStunUntil > (data.stunnedUntil or 0) then
		data.stunnedUntil = newStunUntil
	end
	clearCombatControlState(data)
	sendCombatState(targetPlayer)
end

local function onTargetParried(attacker)
	setStun(attacker, PARRY_STUN_DURATION)
end

local function applyHitToHumanoid(attacker, attackerData, attackerRootPart, targetHumanoid, attackData)
	if not targetHumanoid or targetHumanoid.Health <= 0 then
		return
	end

	local attackerCharacter = attacker.Character
	if attackerCharacter and targetHumanoid:IsDescendantOf(attackerCharacter) then
		return
	end

	local now = os.clock()
	local cooldownKey = targetHumanoid
	if now - (attackerData.lastHitByHumanoid[cooldownKey] or 0) < PER_TARGET_HIT_COOLDOWN then
		return
	end
	attackerData.lastHitByHumanoid[cooldownKey] = now

	local targetPlayer = tryGetPlayerFromHumanoid(targetHumanoid)
	if targetPlayer then
		local targetData = getOrCreatePlayerData(targetPlayer)

		if now < (targetData.parryWindowUntil or 0) and not isPlayerStunned(targetData, now) then
			targetData.parryWindowUntil = 0
			sendCombatState(targetPlayer)
			onTargetParried(attacker)
			return
		end

		if targetData.isBlocking and isBlockingAgainstAttacker(targetHumanoid, attackerRootPart) then
			targetHumanoid:TakeDamage(attackData.damage * BLOCK_DAMAGE_MULTIPLIER)
			sendCombatState(targetPlayer)
			return
		end
	end

	targetHumanoid:TakeDamage(attackData.damage)

	if targetPlayer then
		local stunDuration = attackData.stunDuration or STAGGER_DURATION
		setStun(targetPlayer, stunDuration)
		sendCombatState(targetPlayer)
	end
end

local function handleEquipRequest(player, requestedSlot)
	if typeof(requestedSlot) ~= "number" then
		return
	end

	local slotIndex = math.floor(requestedSlot)
	if slotIndex < 1 or slotIndex > HOTBAR_SIZE then
		return
	end

	local data = getOrCreatePlayerData(player)
	local itemInSlot = data.inventory[slotIndex]

	if data.equippedSlot == slotIndex then
		data.equippedSlot = EQUIPPED_NONE
	elseif itemInSlot and itemInSlot ~= "" then
		data.equippedSlot = slotIndex
	else
		data.equippedSlot = EQUIPPED_NONE
	end

	sendCombatState(player)
end

local function handleBlockRequest(player, shouldBlock)
	if typeof(shouldBlock) ~= "boolean" then
		return
	end

	local data = getOrCreatePlayerData(player)
	local now = os.clock()
	if isPlayerStunned(data, now) then
		data.isBlocking = false
		sendCombatState(player)
		return
	end

	data.isBlocking = shouldBlock
	if shouldBlock then
		data.parryWindowUntil = 0
	end
	sendCombatState(player)
end

local function handleParryRequest(player)
	local data = getOrCreatePlayerData(player)
	local now = os.clock()

	if isPlayerStunned(data, now) then
		return
	end

	if now < (data.parryCooldownUntil or 0) then
		return
	end

	data.parryWindowUntil = now + PARRY_WINDOW_DURATION
	data.parryCooldownUntil = now + PARRY_COOLDOWN
	data.isBlocking = false
	sendCombatState(player)
end

local function handleAttackRequest(player)
	local data = getOrCreatePlayerData(player)
	local now = os.clock()

	if isPlayerStunned(data, now) then
		return
	end

	if data.isBlocking then
		return
	end

	if data.equippedSlot == EQUIPPED_NONE then
		return
	end

	local equippedItem = data.inventory[data.equippedSlot]
	if equippedItem ~= "Punch" then
		return
	end

	if now < data.lastAttackAt then
		return
	end

	if now > data.comboExpiresAt then
		data.comboIndex = 0
	end

	local nextComboIndex = data.comboIndex + 1
	if nextComboIndex > 3 then
		nextComboIndex = 1
	end

	local attackData = ATTACKS[nextComboIndex]
	if not attackData then
		return
	end

	data.comboIndex = nextComboIndex
	data.comboExpiresAt = now + COMBO_RESET_TIME
	data.lastAttackAt = now + attackData.cooldown

	local character, humanoid, rootPart = getCharacterHumanoidAndRoot(player)
	if not character or not humanoid or not rootPart or humanoid.Health <= 0 then
		return
	end

	local lungeVector = rootPart.CFrame.LookVector * attackData.lunge
	rootPart.AssemblyLinearVelocity = Vector3.new(lungeVector.X, rootPart.AssemblyLinearVelocity.Y, lungeVector.Z)

	local attackCenter = rootPart.CFrame * CFrame.new(0, 0, -attackData.hitboxForwardOffset)
	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	overlapParams.FilterDescendantsInstances = { character }

	local touchedParts = workspace:GetPartBoundsInBox(attackCenter, attackData.hitboxSize, overlapParams)
	local hitHumanoids = {}
	for _, part in touchedParts do
		local model = part:FindFirstAncestorOfClass("Model")
		if model then
			local targetHumanoid = model:FindFirstChildOfClass("Humanoid")
			if targetHumanoid and targetHumanoid ~= humanoid then
				hitHumanoids[targetHumanoid] = true
			end
		end
	end

	for targetHumanoid in pairs(hitHumanoids) do
		applyHitToHumanoid(player, data, rootPart, targetHumanoid, attackData)
	end

	sendCombatState(player)
end

local function onCharacterAdded(player, character)
	task.defer(function()
		if player.Parent ~= Players then
			return
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid then
			humanoid = character:WaitForChild("Humanoid", 5)
		end
		if not humanoid then
			return
		end

		local data = getOrCreatePlayerData(player)
		clearCombatControlState(data)
		data.stunnedUntil = 0
		data.comboIndex = 0
		data.comboExpiresAt = 0
		data.lastAttackAt = 0

		humanoid.HealthChanged:Connect(function()
			sendCombatState(player)
		end)

		humanoid.Died:Connect(function()
			clearCombatControlState(data)
			data.equippedSlot = EQUIPPED_NONE
			sendCombatState(player)
		end)

		sendCombatState(player)
	end)
end

Players.PlayerAdded:Connect(function(player)
	getOrCreatePlayerData(player)

	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)

	if player.Character then
		onCharacterAdded(player, player.Character)
	else
		sendCombatState(player)
	end
end)

Players.PlayerRemoving:Connect(function(player)
	playerDataByUserId[player.UserId] = nil
end)

for _, player in Players:GetPlayers() do
	getOrCreatePlayerData(player)
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	if player.Character then
		onCharacterAdded(player, player.Character)
	else
		sendCombatState(player)
	end
end

attackRequestEvent.OnServerEvent:Connect(handleAttackRequest)
equipRequestEvent.OnServerEvent:Connect(handleEquipRequest)
blockRequestEvent.OnServerEvent:Connect(handleBlockRequest)
parryRequestEvent.OnServerEvent:Connect(handleParryRequest)
