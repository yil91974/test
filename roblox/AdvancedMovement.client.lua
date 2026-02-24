--[[
	AdvancedMovement.client.lua
	Place this LocalScript in StarterPlayerScripts.
	Place MovementConfig.lua as a child ModuleScript of this LocalScript,
	or update the require() path below.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local localPlayer = Players.LocalPlayer
local MovementConfig = require(script:WaitForChild("MovementConfig"))

local SprintConfig = MovementConfig.Sprint
local SlideConfig = MovementConfig.Slide
local DashConfig = MovementConfig.Dash or { Enabled = false }
local FirstPersonConfig = MovementConfig.FirstPerson or { Enabled = true }
local JumpConfig = MovementConfig.Jump
local WallRunConfig = JumpConfig.WallRun or { Enabled = false }
local VaultConfig = JumpConfig.Vault or { Enabled = false }
local VelocityConfig = MovementConfig.Velocity or { Enabled = false }
local AnimationConfig = MovementConfig.Animations or { Enabled = false }
local VisualsConfig = MovementConfig.Visuals or { Enabled = true }

local character
local humanoid
local rootPart
local camera

local moveSpeed = SprintConfig.WalkSpeed
local isSprinting = false
local wantsToSprint = false
local isSliding = false
local slideVelocity = Vector3.zero
local slideCooldownUntil = 0
local lastSlideEndedAt = -math.huge

local jumpQueuedAt = -math.huge
local lastGroundedAt = 0
local wasGrounded = false
local jumpsUsed = 0
local lastVaultAt = -math.huge
local isWallRunning = false
local wallRunEndsAt = -math.huge
local wallRunCooldownUntil = -math.huge
local wallRunNormal = Vector3.zero
local isLedgeHolding = false
local ledgeHangPosition
local ledgeLookVector
local ledgeVaultHeight = 0
local firstPersonCameraOffset = Vector3.zero
local isMouseUnlocked = false
local dashCooldownUntil = 0
local dashEndsAt = 0
local dashDirection = Vector3.zero
local lastForwardTapAt = -math.huge
local bobTimer = 0
local bobOffset = Vector3.zero
local landingOffsetY = 0

local sprintTween
local animator
local walkTrack
local runTrack
local slideTrack
local vaultTrack

local stopWallRun

local function safeDisconnect(connection)
	if connection then
		connection:Disconnect()
	end
end

local characterAddedConnection
local stateChangedConnection
local descendantAddedConnection

local function setCameraFOV(targetFOV)
	if not camera then
		return
	end

	if sprintTween then
		sprintTween:Cancel()
	end

	local tweenInfo = TweenInfo.new(1 / math.max(SprintConfig.FOVLerpSpeed, 0.1), Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	sprintTween = TweenService:Create(camera, tweenInfo, {FieldOfView = targetFOV})
	sprintTween:Play()
end

local function horizontalVelocity(vector)
	return Vector3.new(vector.X, 0, vector.Z)
end

local function stopTrack(track)
	if track and track.IsPlaying then
		track:Stop(0.15)
	end
end

local function setFirstPersonBodyVisibility(part)
	if not part or not part:IsA("BasePart") then
		return
	end

	if not FirstPersonConfig.Enabled then
		part.LocalTransparencyModifier = 0
		return
	end

	if part.Name == "Head" then
		part.LocalTransparencyModifier = 1
		return
	end

	if FirstPersonConfig.HideAccessories and part.Parent and part.Parent:IsA("Accessory") then
		part.LocalTransparencyModifier = 1
		return
	end


	local lowerName = string.lower(part.Name)
	if FirstPersonConfig.ViewModelStyle == "ArmsTorso" then
		local isLegPart = string.find(lowerName, "leg", 1, true)
			or string.find(lowerName, "foot", 1, true)
			or string.find(lowerName, "lowertorso", 1, true)
		if isLegPart then
			part.LocalTransparencyModifier = 1
			return
		end
	elseif FirstPersonConfig.ViewModelStyle == "ArmsLegs" then
		local isTorsoPart = string.find(lowerName, "torso", 1, true)
		if isTorsoPart then
			part.LocalTransparencyModifier = 1
			return
		end
	end

	part.LocalTransparencyModifier = 0
end

local function applyFirstPersonBodyVisibility()
	if not character then
		return
	end

	for _, descendant in character:GetDescendants() do
		setFirstPersonBodyVisibility(descendant)
	end
end

local function updateCameraMotionVisuals(deltaTime, grounded)
	if not VisualsConfig.Enabled or not rootPart then
		bobOffset = Vector3.zero
		landingOffsetY = landingOffsetY + (0 - landingOffsetY) * math.clamp((VisualsConfig.LandingRecoverSpeed or 10) * deltaTime, 0, 1)
		return
	end

	local horizontalSpeed = horizontalVelocity(rootPart.AssemblyLinearVelocity).Magnitude
	local speedFactor = math.clamp(horizontalSpeed / math.max(SprintConfig.SprintSpeed, 1), 0, 1)
	local moveFactor = (humanoid and humanoid.MoveDirection.Magnitude > 0.05) and 1 or 0

	local walkFreq = VisualsConfig.WalkBobFrequency or 8
	local sprintFreq = VisualsConfig.SprintBobFrequency or 12
	local bobFrequency = isSprinting and sprintFreq or walkFreq
	bobTimer += deltaTime * bobFrequency * math.max(speedFactor, 0.15)

	local targetX = 0
	local targetY = 0
	local targetZ = 0

	if grounded and moveFactor > 0 then
		if isSliding then
			local slideAmp = VisualsConfig.SlideBobAmplitude or 0.03
			targetY = math.sin(bobTimer * 2.2) * slideAmp
			targetX = math.cos(bobTimer * 1.2) * slideAmp * 0.55
			targetZ = -math.abs(math.sin(bobTimer * 1.1)) * slideAmp * 0.7
		else
			local ampX = (VisualsConfig.BobAmplitudeX or 0.035) * speedFactor
			local ampY = (VisualsConfig.BobAmplitudeY or 0.05) * speedFactor
			local ampZ = (VisualsConfig.BobAmplitudeZ or 0.04) * speedFactor
			targetX = math.sin(bobTimer * 0.5) * ampX
			targetY = math.abs(math.sin(bobTimer)) * ampY
			targetZ = -math.abs(math.cos(bobTimer * 0.5)) * ampZ
		end
	elseif not grounded then
		local vertical = rootPart.AssemblyLinearVelocity.Y
		targetY = math.clamp(-vertical * 0.0028, -0.06, 0.06)
		targetZ = math.clamp(-vertical * 0.0018, -0.05, 0.05)
	end

	local bobLerp = math.clamp((VisualsConfig.BobLerpSpeed or 12) * deltaTime, 0, 1)
	bobOffset = bobOffset:Lerp(Vector3.new(targetX, targetY, targetZ), bobLerp)

	local landingRecover = math.clamp((VisualsConfig.LandingRecoverSpeed or 10) * deltaTime, 0, 1)
	landingOffsetY = landingOffsetY + (0 - landingOffsetY) * landingRecover
end

local function updateFirstPersonCameraOffset(deltaTime)
	if not humanoid then
		return
	end

	local targetX = 0
	local targetY = FirstPersonConfig.BaseOffsetY or -0.52
	local targetZ = FirstPersonConfig.BaseOffsetZ or -0.92

	if isSprinting then
		targetY = targetY - (SprintConfig.FirstPersonRunDrop or 0.12)
		targetZ = targetZ - (SprintConfig.FirstPersonRunBackOffset or 0.2)
	end

	if isSliding then
		targetY = targetY - (SlideConfig.CameraDrop or 1.15)
		targetZ = targetZ - (SlideConfig.FirstPersonSlideBackOffset or 0.35)
	end

	local lerpSpeed = math.max(SlideConfig.CameraDropLerpSpeed or 14, 0.1)
	local alpha = math.clamp(lerpSpeed * deltaTime, 0, 1)
	targetX += bobOffset.X
	targetY += bobOffset.Y + landingOffsetY
	targetZ += bobOffset.Z
	local targetOffset = Vector3.new(targetX, targetY, targetZ)
	firstPersonCameraOffset = firstPersonCameraOffset:Lerp(targetOffset, alpha)
	humanoid.CameraOffset = firstPersonCameraOffset

	applyFirstPersonBodyVisibility()
	if localPlayer.CameraMode ~= Enum.CameraMode.Classic then
		localPlayer.CameraMode = Enum.CameraMode.Classic
	end

	if isMouseUnlocked then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		UserInputService.MouseIconEnabled = false
	end
	if camera and camera.CameraType ~= Enum.CameraType.Custom then
		camera.CameraType = Enum.CameraType.Custom
	end
end


local function canDash()
	if not DashConfig.Enabled or not rootPart then
		return false
	end

	return os.clock() >= dashCooldownUntil
end

local function startDash(direction)
	if not canDash() then
		return false
	end

	if direction.Magnitude <= 0.01 then
		direction = horizontalVelocity(rootPart.CFrame.LookVector)
	end

	if direction.Magnitude <= 0.01 then
		return false
	end

	dashDirection = direction.Unit
	dashEndsAt = os.clock() + (DashConfig.Duration or 0.18)
	dashCooldownUntil = os.clock() + (DashConfig.Cooldown or 0.55)
	stopWallRun(true)
	isSliding = false
	lastSlideEndedAt = os.clock()
	return true
end

local function updateDashState()
	if not DashConfig.Enabled or not rootPart then
		return
	end

	if os.clock() >= dashEndsAt then
		return
	end

	local speed = DashConfig.Speed or 92
	local vertical = rootPart.AssemblyLinearVelocity.Y
	if not isGrounded() then
		vertical *= DashConfig.AirControlMultiplier or 0.4
	end

	rootPart.AssemblyLinearVelocity = dashDirection * speed + Vector3.new(0, vertical, 0)
end

local function clampHorizontalVelocity(maxSpeed)
	if not rootPart or maxSpeed <= 0 then
		return
	end

	local velocity = rootPart.AssemblyLinearVelocity
	local horizontal = horizontalVelocity(velocity)
	local speed = horizontal.Magnitude
	if speed <= maxSpeed then
		return
	end

	local clampedHorizontal = horizontal.Unit * maxSpeed
	rootPart.AssemblyLinearVelocity = Vector3.new(clampedHorizontal.X, velocity.Y, clampedHorizontal.Z)
end

local function applyUntitledStyleVelocity(deltaTime, grounded)
	if not VelocityConfig.Enabled or not VelocityConfig.UntitledStyleEnabled or not rootPart or isSliding then
		return
	end

	local currentVelocity = rootPart.AssemblyLinearVelocity
	local horizontal = horizontalVelocity(currentVelocity)
	local moveDirection = humanoid.MoveDirection
	local hasInput = moveDirection.Magnitude > 0.01
	local wishDirection = hasInput and moveDirection.Unit or Vector3.zero

	local function accelerate(currentHorizontal, direction, wishSpeed, accelRate)
		if direction.Magnitude < 0.01 then
			return currentHorizontal
		end

		local currentSpeedAlongWish = currentHorizontal:Dot(direction)
		local addSpeed = wishSpeed - currentSpeedAlongWish
		if addSpeed <= 0 then
			return currentHorizontal
		end

		local accelSpeed = math.min(addSpeed, accelRate * wishSpeed * deltaTime)
		return currentHorizontal + direction * accelSpeed
	end

	if grounded then
		local control = math.max(VelocityConfig.GroundControl or 10, 0)
		local turnResponsiveness = math.max(VelocityConfig.TurnResponsiveness or 7, 0)
		if horizontal.Magnitude > 0.05 then
			local blendAlpha = math.clamp((control + turnResponsiveness) * 0.5 * deltaTime, 0, 1)
			horizontal = horizontal:Lerp(wishDirection * horizontal.Magnitude, blendAlpha)
		end

		if hasInput then
			local sprintMultiplier = isSprinting and 1.2 or 1
			local targetSpeed = (isSprinting and SprintConfig.SprintSpeed or SprintConfig.WalkSpeed) * sprintMultiplier
			horizontal = accelerate(horizontal, wishDirection, targetSpeed, VelocityConfig.GroundAcceleration or 14)
		else
			local friction = math.clamp(1 - ((VelocityConfig.GroundFriction or 9) * deltaTime), 0, 1)
			horizontal *= friction
		end
	else
		if hasInput then
			local airMax = VelocityConfig.AirMaxSpeed or 70
			local horizontalDir = horizontal.Magnitude > 0.05 and horizontal.Unit or wishDirection
			local strafeDot = math.abs(horizontalDir:Dot(wishDirection))
			local isStrafing = strafeDot < 0.8
			local accelRate = isStrafing and (VelocityConfig.StrafeAcceleration or 5.2) or (VelocityConfig.AirAcceleration or 3.4)
			horizontal = accelerate(horizontal, wishDirection, airMax, accelRate)

			local airControl = math.max(VelocityConfig.AirControl or 0.85, 0)
			if horizontal.Magnitude > 0.05 then
				local steerAlpha = math.clamp(airControl * deltaTime, 0, 1)
				horizontal = horizontal:Lerp(wishDirection * horizontal.Magnitude, steerAlpha)
			end
		end

		local airCap = VelocityConfig.AirMaxSpeed or 70
		if horizontal.Magnitude > airCap then
			horizontal = horizontal.Unit * airCap
		end
	end

	rootPart.AssemblyLinearVelocity = Vector3.new(horizontal.X, currentVelocity.Y, horizontal.Z)
end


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

	local prefixedId = trimmed:match("^rbxassetid://(%d+)$")
	if prefixedId then
		return "rbxassetid://" .. prefixedId
	end

	local urlId = trimmed:match("[?&]id=(%d+)")
	if urlId then
		return "rbxassetid://" .. urlId
	end

	local pathId = trimmed:match("/(%d+)")
	if pathId then
		return "rbxassetid://" .. pathId
	end

	local anyId = trimmed:match("(%d%d%d%d%d+)")
	if anyId then
		return "rbxassetid://" .. anyId
	end

	return nil
end

local function createTrack(animationData, isLooped)
	if not AnimationConfig.Enabled or not animator or not animationData then
		return nil
	end

	local normalizedAnimationId = normalizeAnimationId(animationData.AnimationId)
	if not normalizedAnimationId then
		return nil
	end

	local animation = Instance.new("Animation")
	local assigned = pcall(function()
		animation.AnimationId = normalizedAnimationId
	end)
	if not assigned then
		warn(("[AdvancedMovement] Invalid animation id '%s'. Use numeric id, rbxassetid://<id>, or asset URL with ?id=<id>."):format(tostring(animationData.AnimationId)))
		animation:Destroy()
		return nil
	end

	local ok, trackOrError = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	if not ok then
		warn(("[AdvancedMovement] Failed to load animation '%s': %s"):format(animation.AnimationId, tostring(trackOrError)))
		animation:Destroy()
		return nil
	end

	local track = trackOrError
	track.Priority = animationData.Priority or Enum.AnimationPriority.Movement
	track.Looped = isLooped ~= false
	track:AdjustSpeed(animationData.Speed or 1)
	animation:Destroy()

	return track
end

local function playTrack(track)
	if track and not track.IsPlaying then
		track:Play(0.15)
	end
end

local function playVaultTrack()
	if not vaultTrack then
		return
	end

	if vaultTrack.IsPlaying then
		vaultTrack:Stop(0.05)
	end

	vaultTrack:Play(0.05)
end

local function stopLedgeHold()
	if not isLedgeHolding then
		return
	end

	isLedgeHolding = false
	ledgeHangPosition = nil
	ledgeLookVector = nil
	ledgeVaultHeight = 0

	if humanoid then
		humanoid.AutoRotate = true
		humanoid.PlatformStand = false
	end
end

local function startLedgeHold(edgeTopPosition, wallNormal, vaultDirection, vaultHeight)
	stopWallRun(false)
	isLedgeHolding = true
	ledgeLookVector = vaultDirection
	ledgeVaultHeight = vaultHeight

	local hangDistance = VaultConfig.HangDistance or 1.15
	local hangDrop = VaultConfig.HangDrop or 2.2
	local outward = horizontalVelocity(wallNormal)
	if outward.Magnitude < 0.01 then
		outward = -vaultDirection
	else
		outward = outward.Unit
	end

	ledgeHangPosition = edgeTopPosition + (outward * hangDistance) - Vector3.new(0, hangDrop, 0)

	isSliding = false
	isSprinting = false
	lastSlideEndedAt = os.clock()
	slideCooldownUntil = os.clock() + (SlideConfig.Cooldown * (SlideConfig.JumpCancelCooldownMultiplier or 1))

	if humanoid then
		humanoid.AutoRotate = false
		humanoid.PlatformStand = true
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	end

	if rootPart then
		rootPart.AssemblyLinearVelocity = Vector3.zero
		rootPart.CFrame = CFrame.lookAt(ledgeHangPosition, ledgeHangPosition + vaultDirection)
	end
end

local function updateAnimationState()
	if not AnimationConfig.Enabled or not humanoid then
		return
	end

	local moving = humanoid.MoveDirection.Magnitude > 0.05

	if isSliding then
		playTrack(slideTrack)
		stopTrack(walkTrack)
		stopTrack(runTrack)
		return
	end

	stopTrack(slideTrack)

	if not moving then
		stopTrack(walkTrack)
		stopTrack(runTrack)
		return
	end

	if isSprinting then
		playTrack(runTrack)
		stopTrack(walkTrack)
	else
		playTrack(walkTrack)
		stopTrack(runTrack)
	end
end

local function updateSprintState()
	if not humanoid or not SprintConfig.Enabled then
		return
	end

	local isMoving = humanoid.MoveDirection.Magnitude > 0.05
	local canSprint = wantsToSprint and isMoving and not isSliding
	isSprinting = canSprint

	if isSprinting then
		setCameraFOV(SprintConfig.FOVSprint)
	else
		setCameraFOV(SprintConfig.FOVNormal)
	end
end

local function getCurrentGravityScale()
	if not JumpConfig.Enabled then
		return 1
	end

	if isWallRunning then
		return WallRunConfig.GravityScale or 0.3
	end

	local verticalVelocity = rootPart and rootPart.AssemblyLinearVelocity.Y or 0
	if verticalVelocity < 0 then
		return JumpConfig.FallGravityScale
	end

	if verticalVelocity > 0 and not UserInputService:IsKeyDown(Enum.KeyCode.Space) then
		return JumpConfig.LowJumpGravityScale
	end

	return 1
end

local function isGrounded()
	if not humanoid then
		return false
	end

	local state = humanoid:GetState()
	return state == Enum.HumanoidStateType.Running
		or state == Enum.HumanoidStateType.RunningNoPhysics
		or state == Enum.HumanoidStateType.Landed
end

stopWallRun = function(applyCooldown)
	if not isWallRunning then
		return
	end

	isWallRunning = false
	wallRunEndsAt = -math.huge
	wallRunNormal = Vector3.zero

	if applyCooldown then
		wallRunCooldownUntil = os.clock() + (WallRunConfig.Cooldown or 0.35)
	end
end

local function getWallRunNormal()
	if not WallRunConfig.Enabled or not character or not rootPart then
		return nil
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }

	local checkDistance = WallRunConfig.RayDistance or 2.8
	local directions = {
		rootPart.CFrame.RightVector,
		-rootPart.CFrame.RightVector,
	}

	for _, direction in directions do
		local result = workspace:Raycast(rootPart.Position, direction * checkDistance, params)
		if result and result.Normal and result.Normal.Y <= (WallRunConfig.MaxWallNormalY or 0.2) then
			return result.Normal
		end
	end

	return nil
end

local function tryStartWallRun()
	if not WallRunConfig.Enabled or not rootPart or isGrounded() or isSliding or isLedgeHolding then
		return false
	end

	if os.clock() < wallRunCooldownUntil then
		return false
	end

	if isWallRunning and os.clock() < wallRunEndsAt then
		return true
	end

	local planarSpeed = horizontalVelocity(rootPart.AssemblyLinearVelocity).Magnitude
	if planarSpeed < (WallRunConfig.MinSpeed or 24) then
		return false
	end

	local wallNormal = getWallRunNormal()
	if not wallNormal then
		return false
	end

	isWallRunning = true
	wallRunNormal = wallNormal
	wallRunEndsAt = os.clock() + (WallRunConfig.Duration or 0.75)
	return true
end

local function updateWallRun(deltaTime)
	if not isWallRunning or not rootPart then
		return
	end

	if os.clock() >= wallRunEndsAt then
		stopWallRun(true)
		return
	end

	local latestNormal = getWallRunNormal()
	if latestNormal then
		wallRunNormal = latestNormal
	else
		stopWallRun(true)
		return
	end

	local alongWall = rootPart.CFrame.LookVector - (wallRunNormal * rootPart.CFrame.LookVector:Dot(wallRunNormal))
	local horizontalAlong = horizontalVelocity(alongWall)
	if horizontalAlong.Magnitude < 0.01 then
		horizontalAlong = horizontalVelocity(rootPart.CFrame.LookVector)
	end
	horizontalAlong = horizontalAlong.Unit

	local runSpeed = WallRunConfig.Speed or SprintConfig.SprintSpeed * 1.15
	local targetHorizontal = horizontalAlong * runSpeed
	local currentHorizontal = horizontalVelocity(rootPart.AssemblyLinearVelocity)
	local blend = math.clamp((WallRunConfig.TurnResponsiveness or 10) * deltaTime, 0, 1)
	local finalHorizontal = currentHorizontal:Lerp(targetHorizontal, blend)

	local vertical = math.max(rootPart.AssemblyLinearVelocity.Y, WallRunConfig.UpwardAssist or 1.5)
	rootPart.AssemblyLinearVelocity = Vector3.new(finalHorizontal.X, vertical, finalHorizontal.Z)
end

local function tryStartLedgeHold()
	if not JumpConfig.Enabled or not VaultConfig.Enabled or not rootPart or not character then
		return false
	end

	if isLedgeHolding or isWallRunning then
		return false
	end

	if isGrounded() then
		return false
	end

	if rootPart.AssemblyLinearVelocity.Y > (VaultConfig.MaxGrabFallSpeed or 8) then
		return false
	end

	if VaultConfig.RequireJumpHeld and not UserInputService:IsKeyDown(Enum.KeyCode.Space) then
		return false
	end

	if os.clock() - lastVaultAt < (VaultConfig.Cooldown or 0.45) then
		return false
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }

	local lookVector = horizontalVelocity(rootPart.CFrame.LookVector)
	if lookVector.Magnitude < 0.01 then
		return false
	end
	lookVector = lookVector.Unit

	local forwardDistance = VaultConfig.ForwardCheckDistance or 3.4
	local wallCheckHeight = VaultConfig.ForwardCheckHeight or 1.8
	local wallCheckOrigin = rootPart.Position + Vector3.new(0, wallCheckHeight, 0)
	local wallResult = workspace:Raycast(wallCheckOrigin, lookVector * forwardDistance, params)
	if not wallResult then
		return false
	end

	if wallResult.Normal.Y > (VaultConfig.MaxWallNormalY or 0.35) then
		return false
	end

	local minHeight = VaultConfig.MinVaultHeight or 1.2
	local maxHeight = VaultConfig.MaxVaultHeight or 5.8
	local topProbeHeight = VaultConfig.TopProbeHeight or (maxHeight + 1.2)
	local topProbeOrigin = rootPart.Position + lookVector * (forwardDistance + 0.8) + Vector3.new(0, topProbeHeight, 0)
	local downDistance = topProbeHeight + 2
	local landingResult = workspace:Raycast(topProbeOrigin, Vector3.new(0, -downDistance, 0), params)
	if not landingResult then
		return false
	end

	local landingPart = landingResult.Instance
	if not landingPart or not landingPart:IsA("BasePart") then
		return false
	end

	local edgeMargin = math.max(VaultConfig.EdgeGrabMargin or 1.1, 0)
	local localPoint = landingPart.CFrame:PointToObjectSpace(landingResult.Position)
	local halfSize = landingPart.Size * 0.5
	local edgeDistanceX = halfSize.X - math.abs(localPoint.X)
	local edgeDistanceZ = halfSize.Z - math.abs(localPoint.Z)
	local nearestEdgeDistance = math.min(edgeDistanceX, edgeDistanceZ)
	if nearestEdgeDistance > edgeMargin then
		return false
	end

	local edgeLocal = Vector3.new(localPoint.X, halfSize.Y, localPoint.Z)
	if edgeDistanceX < edgeDistanceZ then
		edgeLocal = Vector3.new((localPoint.X >= 0 and halfSize.X or -halfSize.X), halfSize.Y, localPoint.Z)
	else
		edgeLocal = Vector3.new(localPoint.X, halfSize.Y, (localPoint.Z >= 0 and halfSize.Z or -halfSize.Z))
	end

	local edgeTopPosition = landingPart.CFrame:PointToWorldSpace(edgeLocal)

	local vaultHeight = edgeTopPosition.Y - rootPart.Position.Y
	if vaultHeight < minHeight or vaultHeight > maxHeight then
		return false
	end

	startLedgeHold(edgeTopPosition, wallResult.Normal, lookVector, vaultHeight)
	return true
end

local function performLedgeVaultJump()
	if not isLedgeHolding or not rootPart or not humanoid or not ledgeLookVector then
		return false
	end

	local vaultDirection = ledgeLookVector

	local minHeight = VaultConfig.MinVaultHeight or 1.2
	local maxHeight = VaultConfig.MaxVaultHeight or 5.8
	local vaultRange = math.max(maxHeight - minHeight, 0.001)
	local heightRatio = math.clamp((ledgeVaultHeight - minHeight) / vaultRange, 0, 1)
	local inverseHeightRatio = 1 - heightRatio

	local forwardSpeed = VaultConfig.ForwardPower or 34
	local baseUpward = VaultConfig.BaseUpwardPower or 30
	local heightBonus = VaultConfig.HeightBonusUpwardPower or 28
	local upPower = baseUpward + (inverseHeightRatio * heightBonus)

	stopLedgeHold()
	lastVaultAt = os.clock()
	rootPart.AssemblyLinearVelocity = Vector3.new(vaultDirection.X * forwardSpeed, upPower, vaultDirection.Z * forwardSpeed)
	playVaultTrack()
	humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
	return true
end

local function canStartSlide()
	if not SlideConfig.Enabled or isSliding or not humanoid or not rootPart then
		return false
	end

	if os.clock() < slideCooldownUntil then
		return false
	end

	if not isGrounded() then
		return false
	end

	local speed = horizontalVelocity(rootPart.AssemblyLinearVelocity).Magnitude
	return speed >= SlideConfig.MinSpeedToStart
end

local function startSlide()
	stopWallRun(true)
	if not canStartSlide() then
		return
	end

	isSliding = true
	isSprinting = false
	setCameraFOV(SprintConfig.FOVNormal)

	local moveDir = humanoid.MoveDirection.Magnitude > 0 and humanoid.MoveDirection.Unit or horizontalVelocity(rootPart.CFrame.LookVector).Unit
	slideVelocity = moveDir * SlideConfig.InitialBoost * 3

	task.delay(SlideConfig.Duration, function()
		if isSliding then
			isSliding = false
			lastSlideEndedAt = os.clock()
			slideCooldownUntil = os.clock() + SlideConfig.Cooldown
		end
	end)
end

local function cancelSlideForJump()
	if not isSliding then
		return
	end

	isSliding = false
	lastSlideEndedAt = os.clock()
	local cooldownMultiplier = SlideConfig.JumpCancelCooldownMultiplier or 1
	slideCooldownUntil = os.clock() + (SlideConfig.Cooldown * cooldownMultiplier)
end

local function handleJumpRequest()
	jumpQueuedAt = os.clock()
end

local function performJump(isDoubleJump)
	if not humanoid or not rootPart then
		return
	end

	local jumpPower = isDoubleJump and (JumpConfig.DoubleJumpPower or (JumpConfig.JumpPower + 4)) or JumpConfig.JumpPower
	local planar = horizontalVelocity(rootPart.AssemblyLinearVelocity)
	local jumpVerticalBoost = 0

	if VelocityConfig.Enabled then
		local slideWindow = VelocityConfig.SlideJumpWindow or 0.22
		local jumpedFromSlide = isSliding or (os.clock() - lastSlideEndedAt <= slideWindow)
		if jumpedFromSlide then
			local movementDirection = planar.Magnitude > 0.05 and planar.Unit or (humanoid.MoveDirection.Magnitude > 0 and humanoid.MoveDirection.Unit or horizontalVelocity(rootPart.CFrame.LookVector).Unit)
			local currentSpeed = planar.Magnitude
			local multiplied = currentSpeed * (VelocityConfig.SlideJumpSpeedMultiplier or 1.2)
			local boostedSpeed = multiplied + (VelocityConfig.SlideJumpForwardBoost or 14)
			local maxSpeed = VelocityConfig.MaxHorizontalSpeed or 90
			planar = movementDirection * math.min(boostedSpeed, maxSpeed)
			jumpVerticalBoost = VelocityConfig.SlideJumpVerticalBoost or 10
		end

		local bhopWindow = VelocityConfig.BunnyHopWindow or 0.15
		if (os.clock() - lastGroundedAt) <= bhopWindow then
			local currentSpeed = planar.Magnitude
			if currentSpeed > 0.05 then
				local bonusSpeed = currentSpeed * (VelocityConfig.BunnyHopSpeedBonus or 0.08)
				local boostedSpeed = currentSpeed + bonusSpeed
				local maxSpeed = VelocityConfig.MaxHorizontalSpeed or 90
				planar = planar.Unit * math.min(boostedSpeed, maxSpeed)
			end
		end
	end

	rootPart.AssemblyLinearVelocity = planar + Vector3.new(0, jumpPower + jumpVerticalBoost, 0)
	humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
end

local function processJumpBuffer()
	if not JumpConfig.Enabled or not humanoid then
		return
	end

	if os.clock() - jumpQueuedAt > JumpConfig.JumpBuffer then
		return
	end

	if isLedgeHolding then
		if performLedgeVaultJump() then
			jumpQueuedAt = -math.huge
			return
		end
	end

	local grounded = isGrounded()
	local canUseCoyote = (os.clock() - lastGroundedAt) <= JumpConfig.CoyoteTime

	if grounded or canUseCoyote then
		jumpsUsed = 0
		performJump(false)
		jumpQueuedAt = -math.huge
		return
	end

	if isWallRunning and rootPart then
		local jumpAway = horizontalVelocity(wallRunNormal)
		if jumpAway.Magnitude > 0.01 then
			jumpAway = jumpAway.Unit * (WallRunConfig.JumpOffPower or 36)
		else
			jumpAway = Vector3.zero
		end

		stopWallRun(true)
		local planar = horizontalVelocity(rootPart.AssemblyLinearVelocity)
		rootPart.AssemblyLinearVelocity = planar + jumpAway + Vector3.new(0, (WallRunConfig.JumpUpwardPower or JumpConfig.JumpPower), 0)
		humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
		jumpQueuedAt = -math.huge
		return
	end

	if JumpConfig.AllowDoubleJump and jumpsUsed < (JumpConfig.DoubleJumpCount or 1) then
		jumpsUsed += 1
		performJump(true)
		jumpQueuedAt = -math.huge
	end
end

local function resetCharacterState()
	stopLedgeHold()
	moveSpeed = SprintConfig.WalkSpeed
	isSprinting = false
	wantsToSprint = false
	isSliding = false
	slideVelocity = Vector3.zero
	slideCooldownUntil = 0
	dashCooldownUntil = 0
	dashEndsAt = 0
	dashDirection = Vector3.zero
	lastForwardTapAt = -math.huge
	jumpQueuedAt = -math.huge
	lastGroundedAt = 0
	wasGrounded = false
	jumpsUsed = 0
	lastVaultAt = -math.huge
	isWallRunning = false
	wallRunEndsAt = -math.huge
	wallRunCooldownUntil = -math.huge
	wallRunNormal = Vector3.zero
	isLedgeHolding = false
	ledgeHangPosition = nil
	ledgeLookVector = nil
	ledgeVaultHeight = 0
	lastSlideEndedAt = -math.huge
	firstPersonCameraOffset = Vector3.zero
	isMouseUnlocked = false
	bobTimer = 0
	bobOffset = Vector3.zero
	landingOffsetY = 0
	UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
	UserInputService.MouseIconEnabled = false
	if humanoid then
		humanoid.CameraOffset = Vector3.zero
	end
	animator = nil
	walkTrack = nil
	runTrack = nil
	slideTrack = nil
	vaultTrack = nil
end

local function onCharacterAdded(newCharacter)
	character = newCharacter

	humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		humanoid = character:WaitForChild("Humanoid", 5)
	end

	rootPart = character:FindFirstChild("HumanoidRootPart")
	if not rootPart then
		rootPart = character:WaitForChild("HumanoidRootPart", 5)
	end

	if not humanoid or not rootPart then
		warn("[AdvancedMovement] Failed to load character components properly")
		return
	end

	safeDisconnect(descendantAddedConnection)
	descendantAddedConnection = character.DescendantAdded:Connect(setFirstPersonBodyVisibility)
	applyFirstPersonBodyVisibility()

	camera = workspace.CurrentCamera

	resetCharacterState()
	humanoid.WalkSpeed = SprintConfig.WalkSpeed
	humanoid.UseJumpPower = true
	humanoid.JumpPower = JumpConfig.JumpPower


	if AnimationConfig.Enabled then
		animator = humanoid:FindFirstChildOfClass("Animator")
		if not animator then
			animator = Instance.new("Animator")
			animator.Parent = humanoid
		end

		walkTrack = createTrack(AnimationConfig.Walk)
		runTrack = createTrack(AnimationConfig.Run)
		slideTrack = createTrack(AnimationConfig.Slide)
		vaultTrack = createTrack(AnimationConfig.Vault, false)
	end

	safeDisconnect(stateChangedConnection)
	stateChangedConnection = humanoid.StateChanged:Connect(function(_, newState)
		if newState == Enum.HumanoidStateType.Landed then
			lastGroundedAt = os.clock()
			jumpsUsed = 0
			if VisualsConfig.Enabled then
				landingOffsetY = -(VisualsConfig.LandingImpact or 0.12)
			end
		end
	end)
end

local function updateMovement(deltaTime)
	if not character or not humanoid or not rootPart then
		return
	end

	if isLedgeHolding and ledgeHangPosition and ledgeLookVector then
		rootPart.AssemblyLinearVelocity = Vector3.zero
		rootPart.CFrame = CFrame.lookAt(ledgeHangPosition, ledgeHangPosition + ledgeLookVector)
		processJumpBuffer()
		updateFirstPersonCameraOffset(deltaTime)
		updateAnimationState()
		return
	end

	local grounded = isGrounded()
	if grounded then
		lastGroundedAt = os.clock()
		jumpsUsed = 0
		stopWallRun(false)
	elseif tryStartLedgeHold() then
		updateFirstPersonCameraOffset(deltaTime)
		updateAnimationState()
		return
	else
		tryStartWallRun()
	end
	wasGrounded = grounded
	updateCameraMotionVisuals(deltaTime, grounded)

	updateSprintState()

	local targetSpeed = SprintConfig.WalkSpeed
	if isSprinting then
		targetSpeed = SprintConfig.SprintSpeed
	end

	local accel = targetSpeed > moveSpeed and SprintConfig.Acceleration or SprintConfig.Deceleration
	moveSpeed += math.sign(targetSpeed - moveSpeed) * math.min(math.abs(targetSpeed - moveSpeed), accel * deltaTime)
	humanoid.WalkSpeed = moveSpeed

	if isSliding then
		slideVelocity *= SlideConfig.Friction
		if SlideConfig.CanSteer and humanoid.MoveDirection.Magnitude > 0 then
			local steerVelocity = humanoid.MoveDirection.Unit * slideVelocity.Magnitude
			slideVelocity = slideVelocity:Lerp(steerVelocity, SlideConfig.SteerStrength)
		end

		local existingY = rootPart.AssemblyLinearVelocity.Y
		rootPart.AssemblyLinearVelocity = slideVelocity + Vector3.new(0, existingY, 0)
	elseif isWallRunning then
		updateWallRun(deltaTime)
	else
		applyUntitledStyleVelocity(deltaTime, grounded)
	end

	updateDashState()
	updateFirstPersonCameraOffset(deltaTime)
	updateAnimationState()

	if VelocityConfig.Enabled then
		clampHorizontalVelocity(VelocityConfig.MaxHorizontalSpeed or 90)
	end

	if JumpConfig.Enabled then
		processJumpBuffer()
		if not grounded then
			local gravityScale = getCurrentGravityScale()
			local gravityDelta = workspace.Gravity * (gravityScale - 1) * deltaTime
			rootPart.AssemblyLinearVelocity -= Vector3.new(0, gravityDelta, 0)

			if not isWallRunning and JumpConfig.AirControl > 0 and humanoid.MoveDirection.Magnitude > 0 then
				local horizontal = horizontalVelocity(rootPart.AssemblyLinearVelocity)
				local desired = humanoid.MoveDirection.Unit * moveSpeed
				local controlled = horizontal:Lerp(desired, JumpConfig.AirControl * deltaTime * 6)
				rootPart.AssemblyLinearVelocity = Vector3.new(controlled.X, rootPart.AssemblyLinearVelocity.Y, controlled.Z)
			end
		end
	end
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return
	end

	if input.KeyCode == SprintConfig.KeyCode then
		wantsToSprint = true
	elseif DashConfig.UseDoubleTapForward and input.KeyCode == Enum.KeyCode.W then
		local now = os.clock()
		if (now - lastForwardTapAt) <= (DashConfig.DoubleTapWindow or 0.22) then
			startDash(horizontalVelocity(rootPart and rootPart.CFrame.LookVector or Vector3.new(0, 0, 1)))
			lastForwardTapAt = -math.huge
		else
			lastForwardTapAt = now
		end
	elseif input.KeyCode == DashConfig.KeyCode then
		local dashInputDirection = Vector3.zero
		if humanoid and humanoid.MoveDirection.Magnitude > 0.05 then
			dashInputDirection = humanoid.MoveDirection.Unit
		elseif rootPart then
			dashInputDirection = horizontalVelocity(rootPart.CFrame.LookVector).Unit
		end
		startDash(dashInputDirection)
	elseif input.KeyCode == (FirstPersonConfig.MouseUnlockKey or Enum.KeyCode.G) then
		isMouseUnlocked = not isMouseUnlocked
	elseif input.KeyCode == SlideConfig.KeyCode then
		startSlide()
	elseif input.KeyCode == Enum.KeyCode.Space then
		if isSliding and (SlideConfig.AllowJumpCancel ~= false) then
			cancelSlideForJump()
			handleJumpRequest()
		elseif not (isSliding and SlideConfig.BlocksJump) then
			handleJumpRequest()
		end
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.KeyCode == SprintConfig.KeyCode then
		wantsToSprint = false
	end
end)

characterAddedConnection = localPlayer.CharacterAdded:Connect(onCharacterAdded)
if localPlayer.Character then
	onCharacterAdded(localPlayer.Character)
end

RunService.RenderStepped:Connect(updateMovement)

script.Destroying:Connect(function()
	stopLedgeHold()
	safeDisconnect(characterAddedConnection)
	safeDisconnect(stateChangedConnection)
	safeDisconnect(descendantAddedConnection)
end)
