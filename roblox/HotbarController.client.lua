--[[
	HotbarController.client.lua
	Place this LocalScript in StarterPlayerScripts.

	- Disables default Roblox backpack UI
	- Sends equip toggle requests for hotbar slots 1 and 2
]]

local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local remotesFolder = ReplicatedStorage:WaitForChild("CombatRemotes")
local equipRequestEvent = remotesFolder:WaitForChild("EquipRequest")

local function setBackpackDisabled()
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)
end

setBackpackDisabled()

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end

	local keyToSlot = {
		[Enum.KeyCode.One] = 1,
		[Enum.KeyCode.Two] = 2,
		[Enum.KeyCode.Three] = 3,
		[Enum.KeyCode.Four] = 4,
		[Enum.KeyCode.Five] = 5,
		[Enum.KeyCode.Six] = 6,
		[Enum.KeyCode.Seven] = 7,
		[Enum.KeyCode.Eight] = 8,
		[Enum.KeyCode.Nine] = 9,
		[Enum.KeyCode.Zero] = 10,
	}

	local slotIndex = keyToSlot[input.KeyCode]
	if slotIndex then
		equipRequestEvent:FireServer(slotIndex)
	end
end)
