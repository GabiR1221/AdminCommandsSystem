--[[
	RoadNpcPathScript.lua
	Put this SCRIPT (a normal Script, not a LocalScript) directly inside the NPC Model.

	The NPC needs:
	  - a Humanoid
	  - a HumanoidRootPart
	  - UNANCHORED parts (an anchored NPC cannot walk)

	The path:
	  Workspace (or the same loaded map folder as the NPC)
	    RoadNpcsPath          Folder with the path Parts
	      1                   Parts are walked in number order: 1, 2, 3 ... 10, 11
	      2                   (names like "Point1", "Point2" also work)
	      3

	Like a payload: the NPC only walks while a player is within PlayerRange studs of it.
	When everyone walks away, it stops and waits, then continues when someone comes back.

	Optional attributes on a path Part:
	  Order (number)      Use this instead of the number in the name.
	  WaitTime (number)   Seconds the NPC waits at this point before going on.

	Optional attributes on the NPC Model (override CONFIG, useful for several NPCs):
	  PathFolder (string), PlayerRange (number), WalkSpeed (number), EndBehavior (string)

	Attributes the script sets on the NPC Model (other scripts can read them):
	  PathMoving (bool)     true while it is walking.
	  PathFinished (bool)   true when it reached the last point (EndBehavior = "Stop").
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local CONFIG = {
	PathFolderName = "RoadNpcsPath",
	PlayerRange = 20, -- Studs. The NPC only moves while a living player is this close.
	WalkSpeed = 10,
	EndBehavior = "Stop", -- "Stop" at the last point, "Loop" back to point 1, or "PingPong" back and forth.
	ReachDistance = 2.5, -- How close (flat distance) counts as "reached this point".
	CheckInterval = 0.15, -- Seconds between checks. Lower = more responsive, slightly more work.
	StartDelay = 0, -- Seconds to wait before starting.
	HidePathParts = true, -- Make the path Parts invisible and walk-through.

	-- If the NPC makes no progress for this long (for example stuck on a step), it jumps.
	StuckSeconds = 2.5,
	TeleportIfStuck = false, -- true: after 3 failed jumps it is moved onto the point.

	-- Animations. If the NPC has Roblox's default "Animate" script, leave these empty.
	-- Otherwise put Animation objects named "Walk" and "Idle" inside the NPC, or paste the IDs here.
	WalkAnimationId = "", -- e.g. "rbxassetid://123456"
	IdleAnimationId = "",
	WalkAnimationSpeed = 1,
}

local npc = script.Parent
local humanoid = npc:WaitForChild("Humanoid")
local root = npc:WaitForChild("HumanoidRootPart")

local function setting(name, configName)
	local value = npc:GetAttribute(name)
	if value == nil then
		return CONFIG[configName or name]
	end
	return value
end

local playerRange = tonumber(setting("PlayerRange")) or 20
local endBehavior = string.lower(tostring(setting("EndBehavior")))
local pathFolderName = tostring(setting("PathFolder", "PathFolderName"))

humanoid.WalkSpeed = tonumber(setting("WalkSpeed")) or 10

if root.Anchored then
	warn("RoadNpcPath: " .. npc:GetFullName() .. ".HumanoidRootPart is Anchored; unanchor the NPC so it can walk.")
end

-- The server moves the NPC, so it should also own its physics (smoother, no client lag).
pcall(function()
	root:SetNetworkOwner(nil)
end)

---------------------------------------------------------------------------
-- Animations
---------------------------------------------------------------------------
local walkTrack, idleTrack

local function loadTrack(name, id)
	local animation = npc:FindFirstChild(name)
	if not (animation and animation:IsA("Animation")) then
		if id == "" then
			return nil
		end
		animation = Instance.new("Animation")
		animation.AnimationId = id
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	local ok, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	if ok then
		track.Looped = true
		return track
	end
	warn("RoadNpcPath: could not load the " .. name .. " animation: " .. tostring(track))
	return nil
end

if not npc:FindFirstChild("Animate") then
	walkTrack = loadTrack("Walk", CONFIG.WalkAnimationId)
	idleTrack = loadTrack("Idle", CONFIG.IdleAnimationId)
	if walkTrack then walkTrack.Priority = Enum.AnimationPriority.Movement end
	if idleTrack then
		idleTrack.Priority = Enum.AnimationPriority.Idle
		idleTrack:Play(0.2)
	end
end

local function setWalkingAnimation(walking)
	if walking then
		if walkTrack and not walkTrack.IsPlaying then
			walkTrack:Play(0.2, 1, CONFIG.WalkAnimationSpeed)
		end
		if idleTrack and idleTrack.IsPlaying then idleTrack:Stop(0.2) end
	else
		if walkTrack and walkTrack.IsPlaying then walkTrack:Stop(0.2) end
		if idleTrack and not idleTrack.IsPlaying then idleTrack:Play(0.2) end
	end
end

-- Running reports the real speed, so the animation also stops if the NPC is blocked.
humanoid.Running:Connect(function(speed)
	setWalkingAnimation(speed > 0.5)
end)

---------------------------------------------------------------------------
-- Path
---------------------------------------------------------------------------
local points = {}
local pathFolder

local function getPointOrder(part)
	local order = tonumber(part:GetAttribute("Order"))
	if order then return order end
	local digits = string.match(part.Name, "(%d+)%s*$") or string.match(part.Name, "%d+")
	return tonumber(digits) or math.huge
end

local function refreshPoints()
	table.clear(points)
	if not pathFolder then return end
	for _, child in ipairs(pathFolder:GetChildren()) do
		if child:IsA("BasePart") then
			table.insert(points, child)
			if CONFIG.HidePathParts then
				child.Transparency = 1
				child.CanCollide = false
				child.CanTouch = false
				child.CanQuery = false
				child.Anchored = true
			end
		end
	end
	table.sort(points, function(a, b)
		local orderA, orderB = getPointOrder(a), getPointOrder(b)
		if orderA ~= orderB then return orderA < orderB end
		return a.Name < b.Name
	end)
end

local function flatDistance(a, b)
	local offset = a - b
	return Vector3.new(offset.X, 0, offset.Z).Magnitude
end

local function isPlayerNearby()
	local position = root.Position
	for _, player in ipairs(Players:GetPlayers()) do
		local character = player.Character
		local playerRoot = character and character:FindFirstChild("HumanoidRootPart")
		local playerHumanoid = character and character:FindFirstChildOfClass("Humanoid")
		if playerRoot and playerHumanoid and playerHumanoid.Health > 0
			and (playerRoot.Position - position).Magnitude <= playerRange then
			return true
		end
	end
	return false
end

local isMoving = nil
local function setMoving(moving)
	if isMoving == moving then return end
	isMoving = moving
	npc:SetAttribute("PathMoving", moving)
	if not moving then
		-- Walking to where it already stands stops it immediately.
		humanoid:MoveTo(root.Position)
	end
end

---------------------------------------------------------------------------
-- Main loop
---------------------------------------------------------------------------
task.wait(CONFIG.StartDelay)

-- Look next to the NPC first (for an NPC + path inside a map loaded with LoadMap),
-- then directly in Workspace, then anywhere in Workspace. Keep trying for 30 seconds.
local function findPathFolder()
	local ancestor = npc.Parent
	while ancestor and ancestor ~= game do
		local found = ancestor:FindFirstChild(pathFolderName)
		if found then return found end
		if ancestor == Workspace then break end
		ancestor = ancestor.Parent
	end
	return Workspace:FindFirstChild(pathFolderName, true)
end

local searchUntil = os.clock() + 30
pathFolder = findPathFolder()
while not pathFolder and os.clock() < searchUntil and npc.Parent do
	task.wait(0.5)
	pathFolder = findPathFolder()
end
if not pathFolder then
	warn("RoadNpcPath: Workspace." .. pathFolderName .. " was not found; " .. npc.Name .. " will not move.")
	return
end
refreshPoints()
pathFolder.ChildAdded:Connect(refreshPoints)
pathFolder.ChildRemoved:Connect(refreshPoints)

local index = 1
local direction = 1
local finished = false
local bestDistance = math.huge
local lastProgressAt = os.clock()
local stuckJumps = 0
npc:SetAttribute("PathFinished", false)

local function goToNextPoint()
	local count = #points
	bestDistance = math.huge
	lastProgressAt = os.clock()
	stuckJumps = 0

	if endBehavior == "loop" then
		index = index % count + 1
	elseif endBehavior == "pingpong" then
		if count <= 1 then
			finished = true
			return
		end
		if index + direction > count or index + direction < 1 then
			direction = -direction
		end
		index += direction
	else -- "stop"
		if index >= count then
			finished = true
			npc:SetAttribute("PathFinished", true)
		else
			index += 1
		end
	end
end

while npc.Parent and humanoid.Health > 0 do
	local target = points[math.clamp(index, 1, math.max(#points, 1))]

	if finished or not target then
		setMoving(false)
		task.wait(0.5)
	elseif not isPlayerNearby() then
		-- Payload style: nobody close, so stand still and wait.
		setMoving(false)
		lastProgressAt = os.clock() -- Waiting is not being stuck.
		task.wait(CONFIG.CheckInterval)
	else
		local distance = flatDistance(root.Position, target.Position)
		if distance <= CONFIG.ReachDistance then
			local waitTime = tonumber(target:GetAttribute("WaitTime")) or 0
			if waitTime > 0 then
				setMoving(false)
				task.wait(waitTime)
			end
			goToNextPoint()
		else
			setMoving(true)
			-- Re-issued every check: MoveTo gives up by itself after 8 seconds otherwise.
			humanoid:MoveTo(target.Position)

			if distance < bestDistance - 0.5 then
				bestDistance = distance
				lastProgressAt = os.clock()
			elseif os.clock() - lastProgressAt >= CONFIG.StuckSeconds then
				stuckJumps += 1
				lastProgressAt = os.clock()
				if CONFIG.TeleportIfStuck and stuckJumps > 3 then
					npc:PivotTo(CFrame.new(target.Position + Vector3.new(0, 3, 0)) * root.CFrame.Rotation)
					stuckJumps = 0
				else
					humanoid.Jump = true
				end
			end
			task.wait(CONFIG.CheckInterval)
		end
	end
end

setMoving(false)
