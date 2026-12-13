-- Place this Script in ServerScriptService. Install FishingClient in StarterPlayerScripts.
--
-- Rods and their fish:
--   ServerStorage
--     FishingAssets            (CONFIG.FishAssetsFolderName)
--       Rod1                   Folder named EXACTLY like the rod Tool
--         Fish                 Each child is a fish this rod can catch (Tool, Model or Part)
--         Fish2
--       Rod2
--         Fish
--         Fish2
--     ShopTools / StoryTools
--       Rod1, Rod2             The rod Tools themselves (bought in the shop or given by the story)
--
-- Chance: give each fish a number attribute "Chance" (or a NumberValue/IntValue child named
-- "Chance"). Chances are weights: 70 and 30 means 70% and 30%. 1 and 1 means 50/50. A fish
-- without a Chance uses CONFIG.DefaultFishChance. A fish with Chance 0 is never caught.
-- Optional: a "SellPrice" attribute on a fish overrides the SellPart price for that fish.
-- A rod that has no folder (for example the old "FishingRod") still catches ShopTools.Fish.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local CONFIG = {
	ToolFolderName = "ShopTools",
	RodToolName = "FishingRod", -- Old rod: catches ShopTools.Fish when it has no FishingAssets folder.
	FishToolName = "Fish",
	FishAssetsFolderName = "FishingAssets", -- ServerStorage folder with one folder per rod.
	ExtraRodToolFolders = { "StoryTools" }, -- Other ServerStorage folders that hold rod Tools.
	DefaultFishChance = 1, -- Used when a fish has no Chance.
	ShowCatchName = true, -- Show the caught fish's name above the bobber while reeling in.
	CatchText = "Ai prins: %s",
	CastDistance = 22, -- Horizontal aim range. A rod's CastDistance attribute can shorten or extend it within the line limit.
	MaxBobberDistance = 25, -- Reel in when the player is farther than this from the bobber.
	CastDrop = 14, -- How far the cast searches below the rod's starting height.
	CastHeight = 9,
	CastSeconds = 0.6,
	ReelSeconds = 0.35,
	MinBiteSeconds = 5,
	MaxBiteSeconds = 13,
	BiteWindowSeconds = 15,
	HookSeconds = 6,
	HookSweepSeconds = 1.35, -- Time for the marker to cross the bar once.
	HookZoneWidth = 0.24, -- Fraction of the bar that counts as a hit.
	DryCastSeconds = 3,
	BiteText = "Trage ba retardule",
	DryCastText = "Creca tre sa dai in apa da nus sigur",
}

local ROD_TAG = "FishingRod"
local FISH_TAG = "FishingCatch"
local WATER_TAG = "FishingWater"
local REMOTE_NAME = "FishingRodActivate"
local HOOK_START_DELAY = 0.3
local HOOK_INPUT_GRACE = 0.25
local rng = Random.new()
local casts = {}
local nextHookId = 0

local remote = ReplicatedStorage:FindFirstChild(REMOTE_NAME)
if remote and not remote:IsA("RemoteEvent") then
	warn("Fishing: ReplicatedStorage." .. REMOTE_NAME .. " must be a RemoteEvent.")
	return
end
if not remote then
	remote = Instance.new("RemoteEvent")
	remote.Name = REMOTE_NAME
end

local toolsFolder = ServerStorage:FindFirstChild(CONFIG.ToolFolderName)
if not toolsFolder then
	toolsFolder = Instance.new("Folder")
	toolsFolder.Name = CONFIG.ToolFolderName
	toolsFolder.Parent = ServerStorage
end

local function addPart(tool, part, name, size, color)
	part.Name = name
	part.Size = size
	part.Color = color
	part.Massless = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Parent = tool
	return part
end

local function weldToHandle(part, handle, offset)
	part.CFrame = handle.CFrame * offset
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = handle
	weld.Part1 = part
	weld.Parent = part
end

local function addFishParts(parent)
	local body = addPart(parent, Instance.new("Part"), "Handle", Vector3.new(1.2, 0.65, 0.45), Color3.fromRGB(105, 172, 190))
	body.Shape = Enum.PartType.Ball
	local tail = addPart(parent, Instance.new("WedgePart"), "Tail", Vector3.new(0.46, 0.58, 0.19), Color3.fromRGB(65, 132, 146))
	weldToHandle(tail, body, CFrame.new(-0.66, 0, 0) * CFrame.Angles(0, math.pi / 2, 0))
	return body
end

-- Every folder inside FishingAssets is a rod name. The client gets the list through an
-- attribute on the RemoteEvent because it cannot see ServerStorage.
local rodNames = {}

local function getFishAssetsFolder()
	return ServerStorage:FindFirstChild(CONFIG.FishAssetsFolderName)
end

local function refreshRodNames()
	table.clear(rodNames)
	rodNames[CONFIG.RodToolName] = true
	local assets = getFishAssetsFolder()
	if assets then
		for _, child in ipairs(assets:GetChildren()) do
			if child:IsA("Folder") then
				rodNames[child.Name] = true
			end
		end
	end

	local folders = { toolsFolder }
	for _, folderName in ipairs(CONFIG.ExtraRodToolFolders or {}) do
		local folder = ServerStorage:FindFirstChild(folderName)
		if folder then table.insert(folders, folder) end
	end
	for _, folder in ipairs(folders) do
		for _, child in ipairs(folder:GetChildren()) do
			if rodNames[child.Name] then
				if child:IsA("Tool") then
					-- Clones keep the tag, so rods given to players are recognised too.
					CollectionService:AddTag(child, ROD_TAG)
				elseif child.Name == CONFIG.RodToolName then
					warn("Fishing: " .. child:GetFullName() .. " must be a Tool.")
				end
			end
		end
	end

	local list = {}
	for name in pairs(rodNames) do table.insert(list, name) end
	table.sort(list)
	remote:SetAttribute("RodNames", table.concat(list, ","))
end

local function isRodTool(tool)
	return tool.Name == CONFIG.RodToolName or rodNames[tool.Name] == true or CollectionService:HasTag(tool, ROD_TAG)
end

refreshRodNames()
local fishAssets = getFishAssetsFolder()
if fishAssets then
	fishAssets.ChildAdded:Connect(refreshRodNames)
	fishAssets.ChildRemoved:Connect(refreshRodNames)
else
	warn("Fishing: No ServerStorage." .. CONFIG.FishAssetsFolderName .. " folder; only " .. CONFIG.RodToolName .. " can fish.")
end

local fishTemplate = toolsFolder:FindFirstChild(CONFIG.FishToolName)
if not fishTemplate then
	fishTemplate = Instance.new("Tool")
	fishTemplate.Name = CONFIG.FishToolName
	fishTemplate.CanBeDropped = false
	addFishParts(fishTemplate)
	fishTemplate.Parent = toolsFolder
elseif not fishTemplate:IsA("Tool") or not fishTemplate.Archivable then
	warn("Fishing: " .. fishTemplate:GetFullName() .. " must be a cloneable Tool.")
	return
end
CollectionService:AddTag(fishTemplate, FISH_TAG)

local bobbers = Instance.new("Folder")
bobbers.Name = "FishingBobbers"
bobbers.Parent = Workspace

local function isCatchTemplate(instance)
	return (instance:IsA("Tool") or instance:IsA("Model") or instance:IsA("BasePart")) and instance.Archivable
end

local function getFishChance(fish)
	local chance = tonumber(fish:GetAttribute("Chance"))
	if chance == nil then
		local value = fish:FindFirstChild("Chance")
		if value and (value:IsA("NumberValue") or value:IsA("IntValue") or value:IsA("StringValue")) then
			chance = tonumber(value.Value)
		end
	end
	return math.max(0, chance or CONFIG.DefaultFishChance)
end

-- Picks which fish this rod catches, using each fish's Chance as a weight.
local function chooseCatch(rodTool)
	local folderName = rodTool:GetAttribute("FishFolder") or rodTool.Name
	local assets = getFishAssetsFolder()
	local folder = assets and assets:FindFirstChild(tostring(folderName))
	if not folder then
		return fishTemplate -- Old single-fish behaviour.
	end

	local options, total = {}, 0
	for _, fish in ipairs(folder:GetChildren()) do
		if isCatchTemplate(fish) then
			local chance = getFishChance(fish)
			if chance > 0 then
				total += chance
				table.insert(options, { fish = fish, chance = chance })
			end
		end
	end
	if total <= 0 then
		warn("Fishing: " .. folder:GetFullName() .. " has no fish with a Chance above 0.")
		return nil
	end

	local roll = rng:NextNumber(0, total)
	for _, option in ipairs(options) do
		roll -= option.chance
		if roll <= 0 then
			return option.fish
		end
	end
	return options[#options].fish
end

local function getMainPart(instance)
	if instance:IsA("BasePart") then return instance end
	if instance:IsA("Tool") then
		local handle = instance:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then return handle end
	end
	if instance:IsA("Model") and instance.PrimaryPart then return instance.PrimaryPart end
	return instance:FindFirstChildWhichIsA("BasePart", true)
end

-- Turns a fish template into a Tool for the Backpack. Tools are cloned as they are;
-- Models/Parts are wrapped in a Tool with their main part as the Handle.
local function makeCatchTool(template)
	local tool
	if template:IsA("Tool") then
		tool = template:Clone()
	else
		local visual = template:Clone()
		local parts = {}
		if visual:IsA("BasePart") then table.insert(parts, visual) end
		for _, descendant in ipairs(visual:GetDescendants()) do
			if descendant:IsA("BasePart") then table.insert(parts, descendant) end
		end
		if #parts == 0 then
			warn("Fishing: " .. template:GetFullName() .. " has no parts to hold.")
			visual:Destroy()
			return nil
		end

		local handle = getMainPart(visual) or parts[1]
		tool = Instance.new("Tool")
		tool.Name = template.Name
		tool.CanBeDropped = false
		for name, value in pairs(template:GetAttributes()) do
			tool:SetAttribute(name, value)
		end
		if visual:IsA("Model") then
			for _, child in ipairs(visual:GetChildren()) do child.Parent = tool end
			visual:Destroy()
		else
			visual.Parent = tool
		end
		handle.Parent = tool
		handle.Name = "Handle"
		for _, part in ipairs(parts) do
			part.Anchored = false
			part.CanCollide = false
			part.Massless = true
			if part ~= handle then
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = handle
				weld.Part1 = part
				weld.Parent = part
			end
		end
	end

	-- The shop sells everything with this tag, so Fish2, Fish3... sell too.
	CollectionService:AddTag(tool, FISH_TAG)
	return tool
end

local function closeHook(player, cast)
	local hook = cast.hook
	cast.hook = nil
	if hook and player.Parent == Players then
		remote:FireClient(player, "HookEnd", hook.id)
	end
end

local function clearCast(player, cast)
	casts[player] = nil
	closeHook(player, cast)
	cast.rodAncestryChanged:Disconnect()
	cast.bobber:Destroy()
	if cast.temporaryTip then cast.tip:Destroy() end
end

local function castIsActive(player, cast)
	return player.Character == cast.character and cast.tool.Parent == cast.character
		and cast.character:IsDescendantOf(Workspace) and cast.humanoid.Health > 0
		and cast.root.Parent == cast.character
		and cast.tip:IsDescendantOf(cast.tool) and cast.bobber.Parent == bobbers
end

local function isInRange(cast)
	return (cast.root.Position - cast.bobber.Position).Magnitude <= CONFIG.MaxBobberDistance
end

local function horizontalOffset(direction)
	return Vector3.new(direction.X, 0, direction.Z)
end

local function isFishingWater(hit)
	local part = hit.Instance
	if part == Workspace.Terrain then return hit.Material == Enum.Material.Water end
	if not part:IsA("BasePart") then return false end
	return CollectionService:HasTag(part, WATER_TAG)
		or (part.Name == "Water Block" and (part:FindFirstAncestor("TacauCityResidence") or part:FindFirstAncestor("Tacaul")) ~= nil)
end

local function raycastForFishing(origin, direction, params)
	for _ = 1, 12 do
		local hit = Workspace:Raycast(origin, direction, params)
		if not hit then return nil end
		local part = hit.Instance
		if part == Workspace.Terrain or not part:IsA("BasePart") or part.CanCollide
			or part.Transparency < 1 or isFishingWater(hit) then
			return hit
		end
		-- Invisible triggers such as WaterDanger must not intercept the line.
		params:AddToFilter(part)
	end
	return nil
end

local function getCastGoal(start, root, distance, aimOrigin, aimDirection, params)
	local towards = horizontalOffset(root.CFrame.LookVector)
	local reach = distance
	if typeof(aimOrigin) == "Vector3" and typeof(aimDirection) == "Vector3"
		and (aimOrigin - root.Position).Magnitude <= 256
		and aimDirection.Magnitude > 0 and aimDirection.Magnitude < math.huge then
		local aimHit = raycastForFishing(aimOrigin, aimDirection.Unit * 512, params)
		if aimHit then
			towards = horizontalOffset(aimHit.Position - root.Position)
			reach = math.min(distance, towards.Magnitude)
			if towards.Magnitude <= distance and aimHit.Position.Y >= start.Y - CONFIG.CastDrop
				and aimHit.Position.Y <= start.Y + CONFIG.CastHeight then
				return aimHit.Position - aimHit.Normal * 0.75
			end
		else
			towards = horizontalOffset(aimDirection)
		end
	end
	if towards.Magnitude < 0.001 then towards = -Vector3.zAxis end
	local landing = Vector3.new(root.Position.X, start.Y, root.Position.Z) + towards.Unit * reach
	local surface = raycastForFishing(landing + Vector3.yAxis * CONFIG.CastHeight,
		-Vector3.yAxis * (CONFIG.CastHeight + CONFIG.CastDrop), params)
	return surface and (surface.Position - Vector3.yAxis * 0.75) or (landing - Vector3.yAxis * CONFIG.CastDrop)
end

local function startCast(player, tool, character, humanoid, root, aimOrigin, aimDirection)
	local tip = tool:FindFirstChild("RodTip", true)
	local temporaryTip = not (tip and tip:IsA("Attachment") and tip.Parent:IsA("BasePart"))
	if temporaryTip then
		local handle = tool:FindFirstChild("Handle")
		if not handle or not handle:IsA("BasePart") then return end
		tip = Instance.new("Attachment")
		tip.Parent = handle
	end

	local start = tip.WorldPosition
	local maxDistance = math.max(1, CONFIG.MaxBobberDistance - 2)
	local distance = math.clamp(tonumber(tool:GetAttribute("CastDistance")) or CONFIG.CastDistance, 1, maxDistance)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	params.IgnoreWater = false
	local goal = getCastGoal(start, root, distance, aimOrigin, aimDirection, params)

	local bobber = Instance.new("Part")
	bobber.Name = "FishingBobber"
	bobber.Shape = Enum.PartType.Ball
	bobber.Size = Vector3.new(0.85, 0.85, 0.85)
	bobber.Material = Enum.Material.Neon
	bobber.Color = Color3.fromRGB(255, 65, 45)
	bobber.Anchored = true
	bobber.CanCollide = false
	bobber.CanQuery = false
	bobber.CanTouch = false
	bobber.Position = start
	local lineEnd = Instance.new("Attachment")
	lineEnd.Parent = bobber
	local line = Instance.new("Beam")
	line.Name = "FishingLine"
	line.Attachment0 = tip
	line.Attachment1 = lineEnd
	line.Width0 = 0.09
	line.Width1 = 0.09
	line.LightEmission = 0.8
	line.FaceCamera = true
	line.Color = ColorSequence.new(Color3.fromRGB(223, 233, 240))
	line.Parent = bobber
	bobber.Parent = bobbers

	local cast = {
		tool = tool,
		character = character,
		humanoid = humanoid,
		root = root,
		tip = tip,
		temporaryTip = temporaryTip,
		bobber = bobber,
		rayParams = params,
		phase = "Casting",
		startedAt = Workspace:GetServerTimeNow(),
		start = start,
		goal = goal,
	}
	casts[player] = cast
	cast.rodAncestryChanged = tool.AncestryChanged:Connect(function(instance, parent)
		if instance == tool and parent ~= character and casts[player] == cast then
			clearCast(player, cast)
		end
	end)
end

local function showBobberText(cast, text, color)
	local prompt = Instance.new("BillboardGui")
	prompt.Size = UDim2.fromOffset(132, 28)
	prompt.StudsOffsetWorldSpace = Vector3.new(0, 1, 0)
	prompt.MaxDistance = 120
	prompt.AlwaysOnTop = true
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.Font = Enum.Font.GothamBold
	label.TextSize = 18
	label.TextColor3 = color
	label.TextStrokeTransparency = 0.15
	label.Parent = prompt
	prompt.Parent = cast.bobber
	cast.prompt = prompt
end

local function startReeling(player, cast, now, caughtFish)
	cast.caughtFish = caughtFish == true
	cast.phase = "Reeling"
	cast.startedAt = now
	cast.start = cast.bobber.Position
	closeHook(player, cast)
	if cast.prompt then
		cast.prompt:Destroy()
		cast.prompt = nil
	end
	if cast.caughtFish then
		cast.catchTemplate = chooseCatch(cast.tool)
		if not cast.catchTemplate then
			cast.caughtFish = false
			return
		end

		-- Hang a copy of the caught fish's main part on the line (cosmetic only).
		local sourcePart = getMainPart(cast.catchTemplate)
		local fish = sourcePart and sourcePart:Clone()
		if fish then
			for _, descendant in ipairs(fish:GetDescendants()) do
				if descendant:IsA("LuaSourceContainer") or descendant:IsA("JointInstance")
					or descendant:IsA("WeldConstraint") or descendant:IsA("TouchTransmitter") then
					descendant:Destroy()
				end
			end
			fish.Anchored = false
			fish.Massless = true
			fish.CanCollide = false
			fish.CanQuery = false
			fish.CanTouch = false
			fish.Parent = cast.bobber
		else
			fish = addFishParts(cast.bobber)
		end
		weldToHandle(fish, cast.bobber, CFrame.new(0, -0.55, 0))

		if CONFIG.ShowCatchName then
			showBobberText(cast, string.format(CONFIG.CatchText, cast.catchTemplate.Name), Color3.fromRGB(95, 222, 147))
		end
	end
end

local function startHook(player, cast, now)
	nextHookId += 1
	local startAt = now + HOOK_START_DELAY
	local halfWidth = math.clamp(CONFIG.HookZoneWidth, 0.05, 0.8) / 2
	local center = rng:NextNumber(halfWidth + 0.05, 0.95 - halfWidth)
	local hook = {
		id = nextHookId,
		startAt = startAt,
		endsAt = startAt + CONFIG.HookSeconds,
		sweepSeconds = CONFIG.HookSweepSeconds,
		zoneStart = center - halfWidth,
		zoneEnd = center + halfWidth,
	}
	cast.phase = "Hooking"
	cast.hook = hook
	if cast.prompt then
		cast.prompt:Destroy()
		cast.prompt = nil
	end
	remote:FireClient(player, "HookStart", hook, cast.tool)
end

local function attemptHook(player, id, pressedAt)
	local cast = casts[player]
	local hook = cast and cast.hook
	if not hook or hook.id ~= id then return end
	if not castIsActive(player, cast) then
		clearCast(player, cast)
		return
	end
	local now = Workspace:GetServerTimeNow()
	local clickedAt = now
	if type(pressedAt) == "number" and pressedAt == pressedAt then
		clickedAt = math.clamp(pressedAt, now - HOOK_INPUT_GRACE, now)
	end
	-- The client and server use the same bouncing marker position.
	local marker = 1 - math.abs(((clickedAt - hook.startAt) / hook.sweepSeconds) % 2 - 1)
	local won = clickedAt >= hook.startAt and clickedAt < hook.endsAt
		and marker >= hook.zoneStart and marker <= hook.zoneEnd
		and isInRange(cast) and cast.waterPart:IsDescendantOf(Workspace)
	startReeling(player, cast, now, won)
end

local function landCast(cast, hit, now)
	if hit then
		cast.surface = hit.Position
		cast.bobber.Position = cast.surface + hit.Normal * 0.35
		if isFishingWater(hit) then
			cast.waterPart = hit.Instance
			cast.phase = "Waiting"
			cast.phaseEndsAt = now + rng:NextNumber(CONFIG.MinBiteSeconds, CONFIG.MaxBiteSeconds)
			return
		end
	end
	cast.phase = "Dry"
	cast.phaseEndsAt = now + CONFIG.DryCastSeconds
	showBobberText(cast, CONFIG.DryCastText, Color3.fromRGB(240, 240, 240))
end

local function updateCast(player, cast, now)
	if not castIsActive(player, cast) then
		clearCast(player, cast)
		return
	end

	if cast.phase ~= "Reeling" and (not isInRange(cast)
		or (cast.waterPart and not cast.waterPart:IsDescendantOf(Workspace))) then
		startReeling(player, cast, now)
		return
	end

	if cast.phase == "Casting" then
		local alpha = math.clamp((now - cast.startedAt) / CONFIG.CastSeconds, 0, 1)
		local nextPosition = cast.start:Lerp(cast.goal, alpha) + Vector3.yAxis * (4 * CONFIG.CastHeight * alpha * (1 - alpha))
		local step = nextPosition - cast.bobber.Position
		local hit = step.Magnitude > 0 and raycastForFishing(cast.bobber.Position, step, cast.rayParams)
		if not hit then cast.bobber.Position = nextPosition end
		if hit or alpha >= 1 then landCast(cast, hit, now) end
	elseif cast.phase == "Waiting" and now >= cast.phaseEndsAt then
		cast.phase = "Biting"
		cast.biteStartedAt = now
		cast.phaseEndsAt = now + CONFIG.BiteWindowSeconds
		cast.bobber.Color = Color3.fromRGB(255, 220, 62)
		showBobberText(cast, CONFIG.BiteText, cast.bobber.Color)
	elseif cast.phase == "Biting" then
		if now >= cast.phaseEndsAt then
			startReeling(player, cast, now)
		else
			cast.bobber.Position = cast.surface + Vector3.yAxis * (0.2 + 0.4 * math.sin((now - cast.biteStartedAt) * 14))
		end
	elseif cast.phase == "Hooking" and now >= cast.hook.endsAt + HOOK_INPUT_GRACE then
		startReeling(player, cast, now)
	elseif cast.phase == "Dry" and now >= cast.phaseEndsAt then
		startReeling(player, cast, now)
	elseif cast.phase == "Reeling" then
		local alpha = math.clamp((now - cast.startedAt) / CONFIG.ReelSeconds, 0, 1)
		cast.bobber.CFrame = CFrame.new(cast.start:Lerp(cast.tip.WorldPosition, alpha))
		if alpha >= 1 then
			clearCast(player, cast)
			local backpack = player:FindFirstChildOfClass("Backpack")
			if cast.caughtFish and backpack and cast.catchTemplate then
				local fish = makeCatchTool(cast.catchTemplate)
				if fish then fish.Parent = backpack end
			end
		end
	end
end

RunService.Heartbeat:Connect(function()
	local now = Workspace:GetServerTimeNow()
	for player, cast in pairs(casts) do updateCast(player, cast, now) end
end)

Players.PlayerRemoving:Connect(function(player)
	local cast = casts[player]
	if cast then clearCast(player, cast) end
end)

remote.OnServerEvent:Connect(function(player, tool, aimOrigin, aimDirection)
	if tool == "Hook" then
		attemptHook(player, aimOrigin, aimDirection)
		return
	end
	local character = player.Character
	if not character or typeof(tool) ~= "Instance" or not tool:IsA("Tool") or tool.Parent ~= character
		or not isRodTool(tool) or not tool.Enabled then return end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not root or not root:IsA("BasePart") then return end

	local cast = casts[player]
	if cast and (cast.tool ~= tool or not castIsActive(player, cast)) then
		clearCast(player, cast)
		cast = nil
	end
	if not cast then
		startCast(player, tool, character, humanoid, root, aimOrigin, aimDirection)
	elseif cast.phase ~= "Reeling" and cast.phase ~= "Hooking" then
		local now = Workspace:GetServerTimeNow()
		if cast.phase == "Biting" and now < cast.phaseEndsAt and isInRange(cast)
			and cast.waterPart:IsDescendantOf(Workspace) then
			startHook(player, cast, now)
		else
			startReeling(player, cast, now)
		end
	end
end)
remote.Parent = ReplicatedStorage
