--[[
	RoadNpcPathScript.lua
	Put this SCRIPT (a normal Script, not a LocalScript) directly inside the NPC Model.

	The NPC needs:
	  - a Humanoid
	  - a HumanoidRootPart
	  - UNANCHORED parts (an anchored NPC cannot walk)

	The path (ONE folder can hold the waypoints of MANY NPCs):
	  Workspace (or the same loaded map folder as the NPC)
	    RoadNpcsPath
	      DrLW1, DrLW2, DrLW3 ...   waypoints of the NPC named "DrL"
	      DrMW1, DrMW2 ...          waypoints of the NPC named "DrM"
	      DrNW1, DrNW2 ...          waypoints of the NPC named "DrN"

	  Name = <prefix> + W + <number>. The prefix is the NPC's name, or the NPC's "PathPrefix"
	  attribute if the model has another name (for example NPC "Doamna" with PathPrefix "DrL").
	  Each NPC walks only its own waypoints, in number order: W1, W2, W3 ... W10, W11.
	  Parts named only with a number (1, 2, 3) are used by an NPC that has no waypoints of its own.

	Like a payload: the NPC only walks while a player is within PlayerRange studs of it.
	When everyone walks away, it stops and waits, then continues when someone comes back.

	Optional attributes on a path Part:
	  Order (number)      Use this instead of the number in the name.
	  WaitTime (number)   Seconds the NPC waits at this point before going on.

	Optional attributes on the NPC Model (override CONFIG, useful for several NPCs):
	  PathPrefix (string), PathFolder (string), PlayerRange (number), WalkSpeed (number),
	  EndBehavior (string)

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
local pathPrefix = tostring(npc:GetAttribute("PathPrefix") or npc.Name)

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

local pointOrder = {}

-- "DrLW12" with prefix "DrL" -> 12. Not case-sensitive; the W is optional ("DrL12" works too).
local function getOwnWaypointNumber(partName)
	local lowerName, lowerPrefix = string.lower(partName), string.lower(pathPrefix)
	if lowerPrefix == "" or string.sub(lowerName, 1, #lowerPrefix) ~= lowerPrefix then
		return nil
	end
	local digits = string.match(string.sub(lowerName, #lowerPrefix + 1), "^%s*w?%s*(%d+)%s*$")
	return tonumber(digits)
end

-- Shared, unprefixed points: "1", "2" or "Point1", "Point2".
local function getSharedWaypointNumber(partName)
	return tonumber(string.match(partName, "^%s*(%d+)%s*$") or string.match(partName, "^[Pp]oint%s*(%d+)%s*$"))
end

local function refreshPoints()
	table.clear(points)
	table.clear(pointOrder)
	if not pathFolder then return end

	local own, shared = {}, {}
	for _, child in ipairs(pathFolder:GetChildren()) do
		if child:IsA("BasePart") then
			local ownNumber = getOwnWaypointNumber(child.Name)
			local sharedNumber = getSharedWaypointNumber(child.Name)
			if ownNumber then
				table.insert(own, child)
				pointOrder[child] = tonumber(child:GetAttribute("Order")) or ownNumber
			elseif sharedNumber then
				table.insert(shared, child)
				pointOrder[child] = tonumber(child:GetAttribute("Order")) or sharedNumber
			end
		end
	end

	-- This NPC's own waypoints win; plain numbered points are only a fallback.
	for _, part in ipairs(#own > 0 and own or shared) do
		table.insert(points, part)
		if CONFIG.HidePathParts then
			part.Transparency = 1
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			part.Anchored = true
		end
	end
	table.sort(points, function(a, b)
		local orderA, orderB = pointOrder[a] or math.huge, pointOrder[b] or math.huge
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
if #points == 0 then
	warn("RoadNpcPath: " .. npc.Name .. " found no waypoints named " .. pathPrefix .. "W1, " .. pathPrefix
		.. "W2... in " .. pathFolder:GetFullName() .. ". Rename the parts or set the NPC's PathPrefix attribute.")
end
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
