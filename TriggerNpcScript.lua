--[[
	TriggerNpcScript   (Script -> put a copy INSIDE every NPC model in ServerStorage.TriggerNpcs)

	It does nothing while the NPC is in ServerStorage (scripts don't run there).
	When TriggerNpcSpawner clones the NPC into the Workspace, this script:
	  1. plays the NPC's animation (and an optional sound)
	  2. turns on the Hitbox part: players touching it take damage
	  3. (optional) makes the NPC chase the player who touched the trigger
	  4. fades out and removes the NPC

	WHAT TO PUT IN THE NPC MODEL
	  Humanoid  or  AnimationController   (needed for the animation)
	  HumanoidRootPart                    (or set the model's PrimaryPart)
	  Hitbox          (Part)   the damage area. If it isn't welded to anything,
	                           it gets welded to HitboxFollowPartName automatically.
	                           Weld it yourself to an arm/claw if you want it to
	                           move with the animation.
	  SpawnAnimation  (Animation, optional)  or write the id in AnimationId below
	  SpawnSound      (Sound, optional)
	  TriggerNpcScript (this script)

	PER-NPC SETTINGS WITHOUT EDITING THE SCRIPT
	  Every CONFIG key below can be overridden with an attribute of the same
	  name on the NPC model (same type: number/string/bool).
	  Example: Damage = 50, DespawnWhenAnimationEnds = false, DespawnAfter = 8, ChasePlayer = true
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local npc = script.Parent

local CONFIG = {
	-- Animation
	AnimationName = "SpawnAnimation", -- Animation object inside the NPC
	AnimationId = "", -- used when there is no Animation object, e.g. "rbxassetid://123456"
	AnimationSpeed = 1,
	AnimationLooped = false,
	AnimationFadeTime = 0.1,

	-- Sound
	SoundName = "SpawnSound", -- Sound object inside the NPC, played on spawn

	-- Hitbox / damage
	HitboxName = "Hitbox",
	HitboxFollowPartName = "HumanoidRootPart", -- auto-weld target if the hitbox isn't attached
	HideHitbox = true,
	Damage = 20,
	DamageInterval = 1, -- seconds between hits on the same player while touching
	DamageOncePerPlayer = false, -- true = each player can be hit only once per spawn
	DamageDelay = 0, -- seconds after spawning before the hitbox starts hurting
	DamageDuration = 0, -- seconds the hitbox stays active; 0 = until the NPC despawns
	CheckInterval = 0.1, -- how often the hitbox is checked

	-- Chasing (optional, needs a Humanoid and an unanchored HumanoidRootPart)
	ChasePlayer = false,
	ChaseSpeed = 16,
	ChaseRange = 80, -- also chases other players this close if the target is gone

	-- Despawn
	DespawnWhenAnimationEnds = true, -- disappear as soon as the animation finishes
	AnimationPlayCount = 1, -- looped animations: how many times it plays before disappearing
	FreezeLastPose = true, -- hold the last frame of the animation while fading out
	DespawnDelay = 0, -- seconds to wait after the animation ends before disappearing
	DespawnAfter = 0, -- also disappear this many seconds after spawning (0 = no time limit)
	FallbackLifetime = 5, -- DespawnWhenAnimationEnds is on but the animation is missing/won't load
	FadeOutTime = 0.5, -- 0 = disappear instantly
	-- To make the NPC stay forever: DespawnWhenAnimationEnds = false and DespawnAfter = 0
	DespawnOnDeath = true,

	HideName = true, -- hide the Humanoid name/health bar above the NPC
}

-- Per-NPC overrides through attributes on the model
for key, default in pairs(CONFIG) do
	local value = npc:GetAttribute(key)
	if value ~= nil and typeof(value) == typeof(default) then
		CONFIG[key] = value
	end
end

-- Only run when the NPC was actually spawned in the world
if not npc:IsA("Model") or not npc:IsDescendantOf(workspace) then
	return
end

local function findByName(name, className)
	if name == nil or name == "" then
		return nil
	end
	local direct = npc:FindFirstChild(name, true)
	if direct and (not className or direct:IsA(className)) then
		return direct
	end
	local lowerName = string.lower(name)
	for _, descendant in ipairs(npc:GetDescendants()) do
		if string.lower(descendant.Name) == lowerName and (not className or descendant:IsA(className)) then
			return descendant
		end
	end
	return nil
end

local humanoid = npc:FindFirstChildOfClass("Humanoid")
local animationController = npc:FindFirstChildOfClass("AnimationController")
local rootPart = npc:FindFirstChild("HumanoidRootPart") or npc.PrimaryPart or npc:FindFirstChildWhichIsA("BasePart", true)
local alive = true
local spawnTime = os.clock()

if humanoid and CONFIG.HideName then
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
end

if rootPart and not rootPart.Anchored then
	pcall(function()
		rootPart:SetNetworkOwner(nil)
	end)
end

---------------------------------------------------------------- Hitbox
local hitbox = findByName(CONFIG.HitboxName, "BasePart")
if hitbox then
	hitbox.CanCollide = false
	hitbox.Massless = true
	if CONFIG.HideHitbox then
		hitbox.Transparency = 1
	end

	if #hitbox:GetJoints() == 0 then
		local followPart = findByName(CONFIG.HitboxFollowPartName, "BasePart") or rootPart
		if followPart and followPart ~= hitbox then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = followPart
			weld.Part1 = hitbox
			weld.Parent = hitbox
			hitbox.Anchored = false
		end
	end
else
	warn("[TriggerNpc] " .. npc.Name .. " has no part named '" .. CONFIG.HitboxName .. "', it won't deal damage")
end

---------------------------------------------------------------- Animation
local function getAnimator()
	local owner = humanoid or animationController
	if not owner then
		return nil
	end
	local animator = owner:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = owner
	end
	return animator
end

local function getAnimation()
	local animation = findByName(CONFIG.AnimationName, "Animation")
	if animation then
		return animation
	end
	local id = tostring(CONFIG.AnimationId)
	if id == "" or id == "0" then
		return nil
	end
	if tonumber(id) then
		id = "rbxassetid://" .. id
	end
	animation = Instance.new("Animation")
	animation.AnimationId = id
	return animation
end

local track
do
	local animation = getAnimation()
	local animator = animation and getAnimator()
	if animation and not animator then
		warn("[TriggerNpc] " .. npc.Name .. " needs a Humanoid or AnimationController to play its animation")
	elseif animation then
		local ok, result = pcall(function()
			return animator:LoadAnimation(animation)
		end)
		if ok and result then
			track = result
			track.Priority = Enum.AnimationPriority.Action
			track.Looped = CONFIG.AnimationLooped
			track:Play(CONFIG.AnimationFadeTime, 1, CONFIG.AnimationSpeed)
		else
			warn("[TriggerNpc] Could not load the animation of " .. npc.Name .. ": " .. tostring(result))
		end
	end
end

local sound = findByName(CONFIG.SoundName, "Sound")
if sound then
	sound:Play()
end

---------------------------------------------------------------- Damage
local lastHitTimes = {} -- [player] = os.clock() of the last hit
local overlapParams = OverlapParams.new()
overlapParams.FilterType = Enum.RaycastFilterType.Exclude
overlapParams.FilterDescendantsInstances = { npc }

local damageStart = spawnTime + CONFIG.DamageDelay
local damageEnd = CONFIG.DamageDuration > 0 and (damageStart + CONFIG.DamageDuration) or math.huge

local function tryDamage(player, character)
	local targetHumanoid = character:FindFirstChildOfClass("Humanoid")
	if not targetHumanoid or targetHumanoid.Health <= 0 then
		return
	end
	local lastHit = lastHitTimes[player]
	if lastHit then
		if CONFIG.DamageOncePerPlayer or os.clock() - lastHit < CONFIG.DamageInterval then
			return
		end
	end
	lastHitTimes[player] = os.clock()
	targetHumanoid:TakeDamage(CONFIG.Damage)
end

local function checkHitbox()
	local now = os.clock()
	if not hitbox or not hitbox.Parent or now < damageStart or now > damageEnd then
		return
	end
	local hitThisCheck = {}
	for _, part in ipairs(workspace:GetPartsInPart(hitbox, overlapParams)) do
		local character = part:FindFirstAncestorOfClass("Model")
		local player = character and Players:GetPlayerFromCharacter(character)
		if player and not hitThisCheck[player] then
			hitThisCheck[player] = true
			tryDamage(player, character)
		end
	end
end

---------------------------------------------------------------- Chasing
local canChase = CONFIG.ChasePlayer and humanoid ~= nil and rootPart ~= nil and not rootPart.Anchored
if canChase then
	humanoid.WalkSpeed = CONFIG.ChaseSpeed
end

local function getAliveRoot(player)
	local character = player and player.Character
	local targetHumanoid = character and character:FindFirstChildOfClass("Humanoid")
	local targetRoot = character and character:FindFirstChild("HumanoidRootPart")
	if targetHumanoid and targetHumanoid.Health > 0 and targetRoot then
		return targetRoot
	end
	return nil
end

local function getChaseTarget()
	local userId = npc:GetAttribute("TargetUserId")
	local target = userId and getAliveRoot(Players:GetPlayerByUserId(userId))
	if target and (target.Position - rootPart.Position).Magnitude <= CONFIG.ChaseRange then
		return target
	end
	local closest, closestDistance = nil, CONFIG.ChaseRange
	for _, player in ipairs(Players:GetPlayers()) do
		local otherRoot = getAliveRoot(player)
		if otherRoot then
			local distance = (otherRoot.Position - rootPart.Position).Magnitude
			if distance <= closestDistance then
				closest, closestDistance = otherRoot, distance
			end
		end
	end
	return closest
end

---------------------------------------------------------------- Despawn
local function despawn()
	if not alive then
		return
	end
	alive = false
	-- the animation is NOT stopped here, so the NPC keeps its pose while it fades out

	if CONFIG.FadeOutTime > 0 then
		local tweenInfo = TweenInfo.new(CONFIG.FadeOutTime)
		for _, descendant in ipairs(npc:GetDescendants()) do
			if (descendant:IsA("BasePart") or descendant:IsA("Decal") or descendant:IsA("Texture"))
				and descendant ~= hitbox and descendant.Transparency < 1 then
				TweenService:Create(descendant, tweenInfo, { Transparency = 1 }):Play()
			end
		end
		task.wait(CONFIG.FadeOutTime)
	end

	if npc.Parent then
		npc:Destroy()
	end
end

-- Waits until the animation reaches its last frame (after AnimationPlayCount
-- loops for looped animations). Returns false if there is no animation or it never loaded.
local function waitForAnimationEnd()
	if not track then
		return false
	end

	local loops = 0
	local neededLoops = track.Looped and (math.max(1, CONFIG.AnimationPlayCount) - 1) or 0
	local loopConnection = track.DidLoop:Connect(function()
		loops += 1
	end)

	-- Length is 0 until the animation has loaded
	local waitStart = os.clock()
	while alive and track.Length == 0 do
		if os.clock() - waitStart > 5 then
			loopConnection:Disconnect()
			warn("[TriggerNpc] The animation of " .. npc.Name .. " didn't load, using FallbackLifetime")
			return false
		end
		task.wait()
	end

	local endMargin = 0.05 * math.max(CONFIG.AnimationSpeed, 0.01)
	while alive do
		if not track.IsPlaying then
			break
		end
		if loops >= neededLoops and track.TimePosition >= track.Length - endMargin then
			if CONFIG.FreezeLastPose then
				track:AdjustSpeed(0)
			end
			break
		end
		task.wait()
	end

	loopConnection:Disconnect()
	return true
end

if CONFIG.DespawnAfter > 0 then
	task.delay(CONFIG.DespawnAfter, despawn)
end

if CONFIG.DespawnWhenAnimationEnds then
	task.spawn(function()
		local ended = waitForAnimationEnd()
		if not alive then
			return
		end
		if ended then
			if CONFIG.DespawnDelay > 0 then
				task.wait(CONFIG.DespawnDelay)
			end
		elseif CONFIG.DespawnAfter > 0 then
			return -- no animation: DespawnAfter takes care of it
		else
			task.wait(math.max(0, CONFIG.FallbackLifetime - (os.clock() - spawnTime)))
		end
		despawn()
	end)
end

if humanoid and CONFIG.DespawnOnDeath then
	humanoid.Died:Connect(function()
		task.spawn(despawn)
	end)
end

npc.AncestryChanged:Connect(function()
	if not npc:IsDescendantOf(workspace) then
		alive = false
	end
end)

---------------------------------------------------------------- Main loop
local nextChase = 0
while alive do
	checkHitbox()

	if canChase and os.clock() >= nextChase then
		nextChase = os.clock() + 0.25
		local target = getChaseTarget()
		if target then
			humanoid:MoveTo(target.Position)
		end
	end

	task.wait(CONFIG.CheckInterval)
end
