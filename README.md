# Roblox Advanced Movement + Open World Base

This repo now focuses on an **open world PvP/PvE foundation** with:

- Sprinting with smooth acceleration/deceleration + FOV feedback.
- Sliding with momentum, steering, jump-cancel, and cooldown.
- Dashing (`Q`) with directional input + optional double-tap-`W` forward dash.
- Advanced jumping with coyote time, jump buffering, **double jump**, wall running, and ledge-hold vault.
- First-person body rendering + camera motion visuals (headbob/sway/landing impact).
- Velocity-based movement profile for momentum chaining.
- Server-side combat hitbox generation (`CombatHitbox`) for all players.

## Files

- `roblox/AdvancedMovement.client.lua` – main LocalScript movement controller.
- `roblox/MovementConfig.lua` – tuning for movement, dash, jump, velocity, visuals, and animations.
- `roblox/CombatHitbox.server.lua` – server script that creates welded character hitboxes.
- `roblox/CharacterLoadingFix.server.lua` – optional server helper for incomplete character loads.
- `roblox/CombatHUD.client.lua` – stylized HUD LocalScript (ornate red health bar + inventory hotbar UI).
- `roblox/CombatClient.client.lua` – click attack client handler + punch animation playback.
- `roblox/WeaponSystem.server.lua` – server-side weapon hit detection, damage, and combat-state sync.

## Setup in Roblox Studio

### Movement
1. Create a **LocalScript** in `StarterPlayer > StarterPlayerScripts`.
2. Paste `roblox/AdvancedMovement.client.lua` into it.
3. Add a child **ModuleScript** named `MovementConfig`.
4. Paste `roblox/MovementConfig.lua` into that ModuleScript.

### HUD (reference-style UI)
1. Create a **LocalScript** in `StarterPlayer > StarterPlayerScripts`.
2. Paste `roblox/CombatHUD.client.lua` into it.
3. This script builds an ornate red health bar above a 10-slot inventory hotbar UI on spawn and updates from combat state.

### Combat + Weapon System
1. Create a **LocalScript** in `StarterPlayer > StarterPlayerScripts`.
2. Paste `roblox/CombatClient.client.lua` into it.
3. (Optional but recommended) Add a child **ModuleScript** named `MovementConfig` and paste `roblox/MovementConfig.lua` into it so `Combat.PunchAnimationId` is used.
4. Create a **Script** in `ServerScriptService`.
5. Paste `roblox/WeaponSystem.server.lua` into it.

### Combat Hitboxes (PvP/PvE base)
1. Create a **Script** in `ServerScriptService`.
2. Paste `roblox/CombatHitbox.server.lua`.
3. Each character will automatically get a welded `CombatHitbox` part.

### Optional scripts
- `CharacterLoadingFix.server.lua` in `ServerScriptService` (optional).

## Default Controls

- **Sprint:** `LeftShift`
- **Dash:** `Q`
- **Forward Dash:** double-tap `W` (if enabled in config)
- **Slide:** `C`
- **Jump:** `Space`
- **Attack:** `Left Mouse Button`
- **Toggle mouse unlock/lock:** `G`

## Tuning Tips

- `Dash.*` controls dash speed, duration, cooldown, and double-tap-forward behavior.
- `Jump.AllowDoubleJump`, `Jump.DoubleJumpCount`, and `Jump.DoubleJumpPower` tune air jump flow.
- `Jump.WallRun.*` tunes wall-run detection, speed, gravity, duration, and jump-off force.
- `Jump.Vault.*` tunes ledge detection and vault power.
- `Velocity.*` tunes momentum/strafe/bunny-hop behavior.
- `Visuals.*` tunes first-person camera bob, slide sway, and landing impact.
- `Combat.PunchAnimationId` sets your punch animation asset for click attacks.

## Animation IDs

Set these in `MovementConfig.lua`:

- `Animations.Walk.AnimationId`
- `Animations.Run.AnimationId`
- `Animations.Slide.AnimationId`
- `Animations.Vault.AnimationId`

Accepted formats:

- Numeric ID: `"1234567890"`
- Prefixed ID: `"rbxassetid://1234567890"`
- Asset URL containing `?id=<number>`
- Asset page URL containing the asset ID in path
