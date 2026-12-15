--[[
	TriggerNpcSpawner   (Script -> put it in ServerScriptService, only ONE copy)

	When a player touches a trigger part, an NPC is cloned from
	ServerStorage.TriggerNpcs and put in the Workspace. The NPC's own script
	(TriggerNpcScript, placed inside every NPC) then plays the animation,
	turns on the hitbox damage and despawns the NPC.

	SETUP
	  ServerStorage
	    TriggerNpcs            (Folder)
	      Monster1             (Model, with Humanoid/AnimationController,
	        TriggerNpcScript    Hitbox part, Animation, TriggerNpcScript)
	  Workspace (or inside any map you load from StoryStorage)
	    NpcTriggers            (Folder, any amount of them, anywhere)
	      Monster1             (Part: touching it spawns "Monster1")

	WHICH PARTS ARE TRIGGERS (any of these works):
	  * a part (or a model) inside a folder named "NpcTriggers"
	  * a part tagged "NpcTrigger" (CollectionService / Tag editor)
	  * a part that has the attribute NpcName
	  * a part whose name is in an NPC's TriggeredBy attribute (see below)

	NPC MODEL ATTRIBUTE (on the model in ServerStorage.TriggerNpcs):
	  TriggeredBy  (string)  name of the part(s) that spawn this NPC, e.g.
	                         "ScareTrigger1" or "ScareTrigger1,HallTrigger".
	                         Just name a part like that anywhere in the
	                         Workspace (or in a loaded map), no folder/tag/
	                         attribute needed on the part. Several NPCs can
	                         have the same TriggeredBy: they all spawn.

	TRIGGER ATTRIBUTES (all optional, put them on the trigger part/model):
	  NpcName      (string)  which NPC to spawn. Default = the trigger's name.
	                         Several NPCs: "Monster1,Monster2"
	  RandomNpc    (bool)    with several names, spawn only ONE random of them
	  Cooldown     (number)  seconds before it can trigger again (default 20)
	  SpawnPart    (string)  name of a part where the NPC appears. Default = the
	                         spot where the NPC model was when you put it in
	                         ServerStorage. Searched next to the trigger first,
	                         then in the whole Workspace.
	  OneTime      (bool)    works only once (until the map is loaded again)
	  OnlyOneAlive (bool)    don't spawn again while the last one still exists
	  FacePlayer   (bool)    the NPC spawns looking at the player who touched it

	Attributes set on the spawned NPC (TriggerNpcScript reads them):
	  TargetUserId      = UserId of the player who touched the trigger
	  SpawnedByTrigger  = name of the trigger part/model that spawned it
	  TriggeredByPlayer = name of the player who touched the trigger
]]

local Players = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

local CONFIG = {
	TemplatesFolderName = "TriggerNpcs", -- folder in ServerStorage with the NPC models
	TriggersFolderName = "NpcTriggers", -- folder name(s) in Workspace with trigger parts
	TriggerTag = "NpcTrigger", -- CollectionService tag that also makes a part a trigger
	SpawnedFolderName = "SpawnedTriggerNpcs", -- spawned NPCs are put in this Workspace folder
	NpcTriggerAttribute = "TriggeredBy", -- attribute on the NPC model listing its trigger part names

	-- Defaults (each trigger can override them with attributes, see above)
	Cooldown = 20,
	OneTime = false,
	OnlyOneAlive = true,
	FacePlayer = false,
	RandomNpc = false,

	HideTriggerParts = true, -- make trigger parts invisible + walk-through
	Debug = false, -- print what happens in the output
}

local triggerStates = setmetatable({}, { __mode = "k" }) -- [triggerRoot] = state
local boundParts = {} -- [part] = connections
local npcsByTriggerName = {} -- [lowercase trigger name] = { npcName, ... } (from TriggeredBy)

local function splitNames(raw)
	local names = {}
	for name in string.gmatch(tostring(raw), "[^,]+") do
		name = string.match(name, "^%s*(.-)%s*$")
		if name ~= "" then
			table.insert(names, name)
		end
	end
	return names
end

local function log(...)
	if CONFIG.Debug then
		print("[TriggerNpc]", ...)
	end
end

local function getSetting(root, part, key)
	local value = root:GetAttribute(key)
	if value == nil and part ~= root then
		value = part:GetAttribute(key)
	end
	if value == nil or (CONFIG[key] ~= nil and typeof(value) ~= typeof(CONFIG[key])) then
		return CONFIG[key]
	end
	return value
end

local function getSpawnedFolder()
	local folder = workspace:FindFirstChild(CONFIG.SpawnedFolderName)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = CONFIG.SpawnedFolderName
		folder.Parent = workspace
	end
	return folder
end

local function getTemplatesFolder()
	return ServerStorage:FindFirstChild(CONFIG.TemplatesFolderName)
		or ServerStorage:WaitForChild(CONFIG.TemplatesFolderName, 5)
end

local function findTemplate(npcName)
	local folder = getTemplatesFolder()
	if not folder then
		warn("[TriggerNpc] ServerStorage." .. CONFIG.TemplatesFolderName .. " folder not found")
		return nil
	end

	local direct = folder:FindFirstChild(npcName)
	if direct then
		return direct
	end

	local lowerName = string.lower(npcName)
	for _, descendant in ipairs(folder:GetDescendants()) do
		if descendant:IsA("Model") and string.lower(descendant.Name) == lowerName then
			return descendant
		end
	end
	return nil
end

local function findSpawnPart(trigger, spawnName)
	local searchFrom = trigger.Parent
	while searchFrom and searchFrom ~= game do
		local found = searchFrom:FindFirstChild(spawnName, true)
		if found and found:IsA("BasePart") then
			return found
		end
		if searchFrom == workspace then
			break
		end
		searchFrom = searchFrom.Parent
	end
	return nil
end

-- A trigger can be a single part, or a model inside the NpcTriggers folder
-- (then all its parts share one cooldown and the attributes are read from the model).
local function getTriggerRoot(part)
	local current = part
	while current.Parent and current.Parent ~= workspace and current.Parent ~= game do
		if current.Parent:IsA("Folder") and current.Parent.Name == CONFIG.TriggersFolderName then
			return current
		end
		current = current.Parent
	end
	return part
end

local function isTriggerPart(part)
	if not part:IsA("BasePart") or not part:IsDescendantOf(workspace) then
		return false
	end
	local spawned = workspace:FindFirstChild(CONFIG.SpawnedFolderName)
	if spawned and part:IsDescendantOf(spawned) then
		return false
	end
	if CollectionService:HasTag(part, CONFIG.TriggerTag) or part:GetAttribute("NpcName") ~= nil then
		return true
	end
	if npcsByTriggerName[string.lower(part.Name)] then
		return true
	end
	local folder = part:FindFirstAncestor(CONFIG.TriggersFolderName)
	return folder ~= nil and folder:IsA("Folder")
end

local function getNpcNames(root, part)
	local names = {}
	local explicit = root:GetAttribute("NpcName") or part:GetAttribute("NpcName")
	if explicit ~= nil then
		names = splitNames(explicit)
	end

	-- NPCs whose TriggeredBy attribute names this trigger
	local linked = npcsByTriggerName[string.lower(root.Name)]
		or (root ~= part and npcsByTriggerName[string.lower(part.Name)])
	if linked then
		for _, npcName in ipairs(linked) do
			if not table.find(names, npcName) then
				table.insert(names, npcName)
			end
		end
	end

	if #names == 0 then
		names = { root.Name }
	end
	return names
end

local function hasAliveNpc(state)
	for npc in pairs(state.alive) do
		if npc.Parent then
			return true
		end
		state.alive[npc] = nil
	end
	return false
end

local function spawnNpc(root, part, npcName, player)
	local template = findTemplate(npcName)
	if not template then
		warn("[TriggerNpc] No NPC named '" .. npcName .. "' in ServerStorage." .. CONFIG.TemplatesFolderName)
		return nil
	end

	local npc = template:Clone()
	local pivot = template:GetPivot()

	local spawnName = getSetting(root, part, "SpawnPart")
	if type(spawnName) == "string" and spawnName ~= "" then
		local spawnPart = findSpawnPart(part, spawnName)
		if spawnPart then
			pivot = spawnPart.CFrame
		else
			warn("[TriggerNpc] SpawnPart '" .. spawnName .. "' not found, using the NPC's saved position")
		end
	end

	if getSetting(root, part, "FacePlayer") then
		local character = player.Character
		local playerRoot = character and character:FindFirstChild("HumanoidRootPart")
		if playerRoot then
			local position = pivot.Position
			local lookAt = Vector3.new(playerRoot.Position.X, position.Y, playerRoot.Position.Z)
			if (lookAt - position).Magnitude > 0.05 then
				pivot = CFrame.lookAt(position, lookAt)
			end
		end
	end

	npc:PivotTo(pivot)
	npc:SetAttribute("TargetUserId", player.UserId)
	npc:SetAttribute("SpawnedByTrigger", root.Name)
	npc:SetAttribute("TriggeredByPlayer", player.Name)
	npc.Parent = getSpawnedFolder()
	log("Spawned", npcName, "for", player.Name)
	return npc
end

local function onTriggerTouched(part, hit)
	local character = hit:FindFirstAncestorOfClass("Model")
	local player = character and Players:GetPlayerFromCharacter(character)
	if not player then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end

	local root = getTriggerRoot(part)
	local state = triggerStates[root]
	if not state then
		state = { readyAt = 0, used = false, alive = {} }
		triggerStates[root] = state
	end

	if state.used or os.clock() < state.readyAt then
		return
	end
	if getSetting(root, part, "OnlyOneAlive") and hasAliveNpc(state) then
		return
	end

	state.readyAt = os.clock() + math.max(0, getSetting(root, part, "Cooldown"))
	if getSetting(root, part, "OneTime") then
		state.used = true
	end

	local names = getNpcNames(root, part)
	if #names > 1 and getSetting(root, part, "RandomNpc") then
		names = { names[math.random(1, #names)] }
	end

	for _, npcName in ipairs(names) do
		local npc = spawnNpc(root, part, npcName, player)
		if npc then
			state.alive[npc] = true
		end
	end
end

local function unbindPart(part)
	local connections = boundParts[part]
	if not connections then
		return
	end
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end
	boundParts[part] = nil
	local root = getTriggerRoot(part)
	if not root.Parent or not root:IsDescendantOf(workspace) then
		triggerStates[root] = nil
	end
end

local function bindPart(part)
	if boundParts[part] or not isTriggerPart(part) then
		return
	end

	if CONFIG.HideTriggerParts then
		part.Transparency = 1
		part.CanCollide = false
	end
	part.CanTouch = true

	boundParts[part] = {
		part.Touched:Connect(function(hit)
			onTriggerTouched(part, hit)
		end),
		part.AncestryChanged:Connect(function()
			if not part:IsDescendantOf(workspace) then
				unbindPart(part)
			end
		end),
	}
	log("Trigger ready:", part:GetFullName())
end

local function bindAllParts()
	for _, descendant in ipairs(workspace:GetDescendants()) do
		if descendant:IsA("BasePart") then
			bindPart(descendant)
		end
	end
end

-- Reads the TriggeredBy attribute of every NPC model in TriggerNpcs
local function refreshTriggerIndex()
	table.clear(npcsByTriggerName)
	local folder = ServerStorage:FindFirstChild(CONFIG.TemplatesFolderName)
	if not folder then
		return
	end
	for _, descendant in ipairs(folder:GetDescendants()) do
		local raw = descendant:IsA("Model") and descendant:GetAttribute(CONFIG.NpcTriggerAttribute)
		if type(raw) == "string" then
			for _, triggerName in ipairs(splitNames(raw)) do
				local key = string.lower(triggerName)
				npcsByTriggerName[key] = npcsByTriggerName[key] or {}
				if not table.find(npcsByTriggerName[key], descendant.Name) then
					table.insert(npcsByTriggerName[key], descendant.Name)
				end
			end
		end
	end
end

local refreshQueued = false
local function queueRefresh()
	if refreshQueued then
		return
	end
	refreshQueued = true
	task.defer(function()
		refreshQueued = false
		refreshTriggerIndex()
		bindAllParts()
	end)
end

local function watchTemplatesFolder(folder)
	folder.DescendantAdded:Connect(queueRefresh)
	folder.DescendantRemoving:Connect(queueRefresh)
	for _, descendant in ipairs(folder:GetDescendants()) do
		if descendant:IsA("Model") then
			descendant:GetAttributeChangedSignal(CONFIG.NpcTriggerAttribute):Connect(queueRefresh)
		end
	end
end

refreshTriggerIndex()
bindAllParts()

task.spawn(function()
	local folder = ServerStorage:FindFirstChild(CONFIG.TemplatesFolderName)
		or ServerStorage:WaitForChild(CONFIG.TemplatesFolderName, math.huge)
	watchTemplatesFolder(folder)
	queueRefresh()
end)

workspace.DescendantAdded:Connect(function(descendant)
	if descendant:IsA("BasePart") then
		-- wait a frame so attributes/tags of freshly cloned maps are in place
		task.defer(bindPart, descendant)
	end
end)

CollectionService:GetInstanceAddedSignal(CONFIG.TriggerTag):Connect(function(instance)
	if instance:IsA("BasePart") then
		bindPart(instance)
	end
end)
