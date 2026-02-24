--[[
	CombatHUD.client.lua
	Place this LocalScript in StarterPlayerScripts.

	- Ornate health bar synced to Humanoid health payload
	- 2-slot custom hotbar (1 and 2)
	- Equipped slot highlight
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local localPlayer = Players.LocalPlayer

local hotbarSlots = {}
local healthFillFrame
local equipRequestEvent

local function makeFrame(parent, name, size, position, color)
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = size
	frame.Position = position
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	frame.Parent = parent
	return frame
end

local function addStroke(target, thickness, color, transparency)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = thickness
	stroke.Color = color
	stroke.Transparency = transparency or 0
	stroke.Parent = target
	return stroke
end

local function setGradient(target, c1, c2)
	local existing = target:FindFirstChildOfClass("UIGradient")
	if existing then
		existing:Destroy()
	end

	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(c1, c2)
	gradient.Parent = target
end

local function styleSlot(slotUi, itemName)
	slotUi.ItemName.Text = itemName or ""

	if itemName and itemName ~= "" then
		slotUi.ItemName.TextTransparency = 0
		slotUi.ItemName.TextColor3 = Color3.fromRGB(16, 16, 18)
		slotUi.Inner.BackgroundColor3 = Color3.fromRGB(230, 223, 201)
		setGradient(slotUi.Inner, Color3.fromRGB(244, 238, 221), Color3.fromRGB(200, 191, 165))
	else
		slotUi.ItemName.TextTransparency = 1
		slotUi.Inner.BackgroundColor3 = Color3.fromRGB(12, 9, 11)
		setGradient(slotUi.Inner, Color3.fromRGB(24, 21, 23), Color3.fromRGB(7, 6, 7))
	end
end

local function styleEquipped(slotUi, equipped)
	if equipped then
		slotUi.OuterStroke.Color = Color3.fromRGB(255, 215, 112)
		slotUi.OuterStroke.Thickness = 3
	else
		slotUi.OuterStroke.Color = Color3.fromRGB(166, 171, 185)
		slotUi.OuterStroke.Thickness = 2
	end
end

local function createHealthBar(screenGui)
	local outer = makeFrame(screenGui, "HealthBarOuter", UDim2.fromOffset(460, 30), UDim2.new(0.5, -230, 1, -154), Color3.fromRGB(48, 51, 62))
	addStroke(outer, 2, Color3.fromRGB(166, 171, 185), 0.03)

	local mid = makeFrame(outer, "Mid", UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4), Color3.fromRGB(34, 33, 41))
	addStroke(mid, 1, Color3.fromRGB(120, 126, 139), 0.1)

	local back = makeFrame(mid, "Back", UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4), Color3.fromRGB(37, 10, 10))
	addStroke(back, 1, Color3.fromRGB(124, 58, 58), 0.2)

	healthFillFrame = makeFrame(back, "HealthFill", UDim2.new(1, 0, 1, 0), UDim2.fromOffset(0, 0), Color3.fromRGB(121, 9, 14))
	setGradient(healthFillFrame, Color3.fromRGB(163, 18, 26), Color3.fromRGB(86, 3, 8))
end

local function createHotbar(screenGui)
	local hotbar = makeFrame(screenGui, "Hotbar", UDim2.fromOffset(980, 74), UDim2.new(0.5, -490, 1, -92), Color3.fromRGB(0, 0, 0))
	hotbar.BackgroundTransparency = 1

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 8)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Parent = hotbar

	for slotIndex = 1, 10 do
		local outer = makeFrame(hotbar, "Slot" .. slotIndex, UDim2.fromOffset(90, 62), UDim2.fromOffset(0, 0), Color3.fromRGB(48, 51, 62))
		local outerStroke = addStroke(outer, 2, Color3.fromRGB(166, 171, 185), 0.04)

		local inner = makeFrame(outer, "Inner", UDim2.new(1, -8, 1, -8), UDim2.fromOffset(4, 4), Color3.fromRGB(12, 9, 11))
		addStroke(inner, 1, Color3.fromRGB(70, 63, 66), 0.2)

		local itemName = Instance.new("TextLabel")
		itemName.Name = "ItemName"
		itemName.BackgroundTransparency = 1
		itemName.Size = UDim2.new(1, -8, 1, -8)
		itemName.Position = UDim2.fromOffset(4, 4)
		itemName.Font = Enum.Font.Garamond
		itemName.TextSize = 15
		itemName.TextXAlignment = Enum.TextXAlignment.Left
		itemName.TextYAlignment = Enum.TextYAlignment.Top
		itemName.TextWrapped = true
		itemName.Parent = inner

		local key = makeFrame(outer, "KeyTag", UDim2.fromOffset(18, 18), UDim2.fromOffset(3, -8), Color3.fromRGB(24, 26, 35))
		addStroke(key, 1, Color3.fromRGB(149, 155, 169), 0.08)

		local keyText = Instance.new("TextLabel")
		keyText.BackgroundTransparency = 1
		keyText.Size = UDim2.fromScale(1, 1)
		keyText.Font = Enum.Font.GothamBold
		keyText.Text = (slotIndex == 10) and "0" or tostring(slotIndex)
		keyText.TextScaled = true
		keyText.TextColor3 = Color3.fromRGB(235, 237, 242)
		keyText.Parent = key

		outer.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 and equipRequestEvent then
				equipRequestEvent:FireServer(slotIndex)
			end
		end)

		hotbarSlots[slotIndex] = {
			OuterStroke = outerStroke,
			Inner = inner,
			ItemName = itemName,
		}

		styleSlot(hotbarSlots[slotIndex], "")
		styleEquipped(hotbarSlots[slotIndex], false)
	end
end

local function updateHealth(health, maxHealth)
	if not healthFillFrame then
		return
	end

	local ratio = 0
	if maxHealth and maxHealth > 0 then
		ratio = math.clamp(health / maxHealth, 0, 1)
	end
	
	healthFillFrame.Size = UDim2.new(ratio, 0, 1, 0)
end

local function updateInventory(inventory, equippedSlot)
	for slotIndex = 1, 10 do
		local slotUi = hotbarSlots[slotIndex]
		if slotUi then
			local item = ""
			if type(inventory) == "table" then
				item = inventory[slotIndex] or ""
			end
			styleSlot(slotUi, item)
			styleEquipped(slotUi, equippedSlot == slotIndex)
		end
	end
end

local function buildGui()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local existing = playerGui:FindFirstChild("CombatHUD")
	if existing then
		existing:Destroy()
	end

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "CombatHUD"
	screenGui.IgnoreGuiInset = true
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Parent = playerGui

	table.clear(hotbarSlots)
	createHotbar(screenGui)
	createHealthBar(screenGui)
end

local function connectCombatState()
	local remotes = ReplicatedStorage:WaitForChild("CombatRemotes", 10)
	if not remotes then
		return
	end

	equipRequestEvent = remotes:WaitForChild("EquipRequest", 10)
	local stateEvent = remotes:WaitForChild("CombatState", 10)
	if not stateEvent then
		return
	end

	stateEvent.OnClientEvent:Connect(function(payload)
		if typeof(payload) ~= "table" then
			return
		end

		updateHealth(payload.health or 0, payload.maxHealth or 100)
		updateInventory(payload.inventory, payload.equippedSlot or 0)
	end)
end

buildGui()
connectCombatState()
