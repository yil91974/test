--[[
	CharacterLoadingFix.server.lua
	Optional server utility script to ensure characters load with
	Humanoid + HumanoidRootPart for gameplay scripts.

	Place in ServerScriptService if needed.
]]

local Players = game:GetService("Players")

local function ensureCharacterLoads(player: Player)
	task.wait(1)

	if not player.Character then
		warn("[CharacterLoadingFix] No character for " .. player.Name .. ", requesting respawn")
		player:LoadCharacter()
		return
	end

	local humanoid = player.Character:FindFirstChildOfClass("Humanoid")
	local rootPart = player.Character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not rootPart then
		warn("[CharacterLoadingFix] Character missing components for " .. player.Name .. ", respawning")
		player:LoadCharacter()
		return
	end

	if humanoid.Health <= 0 then
		warn("[CharacterLoadingFix] Character is dead for " .. player.Name .. ", respawning")
		player:LoadCharacter()
	end
end

Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function()
		task.delay(0.5, function()
			if player.Parent == Players then
				ensureCharacterLoads(player)
			end
		end)
	end)

	if player.Character then
		task.delay(0.5, function()
			ensureCharacterLoads(player)
		end)
	end
end)

for _, player in Players:GetPlayers() do
	if player.Character then
		task.delay(0.5, function()
			ensureCharacterLoads(player)
		end)
	end
end
