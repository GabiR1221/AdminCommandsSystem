-- Place this LocalScript in StarterPlayer/StarterPlayerScripts.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local remote = ReplicatedStorage:WaitForChild("FishingRodActivate")
local activeHook

-- The server lists every rod name (FishingRod + each folder in ServerStorage.FishingAssets).
local rodNames = {}
local function refreshRodNames()
	table.clear(rodNames)
	rodNames.FishingRod = true
	for name in string.gmatch(tostring(remote:GetAttribute("RodNames") or ""), "[^,]+") do
		rodNames[name] = true
	end
end
refreshRodNames()
remote:GetAttributeChangedSignal("RodNames"):Connect(refreshRodNames)

local function isRodTool(tool)
	return rodNames[tool.Name] == true or CollectionService:HasTag(tool, "FishingRod")
end

local function closeHook()
	local state = activeHook
	if not state then return end
	activeHook = nil
	state.render:Disconnect()
	state.gui:Destroy()
end

local function pressHook()
	local state = activeHook
	if not state or state.pressedAt then return end
	local now = Workspace:GetServerTimeNow()
	if now < state.hook.startAt or now >= state.hook.endsAt then return end
	state.pressedAt = now
	remote:FireServer("Hook", state.hook.id, now)
end

local function showHook(hook, tool)
	closeHook()
	if not player.Character or not tool or tool.Parent ~= player.Character then return end

	local gui = Instance.new("ScreenGui")
	gui.Name = "FishingHookGui"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 60

	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.72)
	panel.Size = UDim2.new(0.8, 0, 0, 118)
	panel.BackgroundColor3 = Color3.fromRGB(18, 24, 29)
	panel.BorderSizePixel = 0
	panel.Parent = gui
	local bounds = Instance.new("UISizeConstraint")
	bounds.MaxSize = Vector2.new(420, 118)
	bounds.Parent = panel

	local instruction = Instance.new("TextLabel")
	instruction.Size = UDim2.new(1, 0, 0, 30)
	instruction.BackgroundTransparency = 1
	instruction.Text = "Apasa pe Suge cand bara e pe spatiul verde"
	instruction.Font = Enum.Font.GothamMedium
	instruction.TextSize = 14
	instruction.TextColor3 = Color3.fromRGB(238, 244, 245)
	instruction.TextWrapped = true
	instruction.Parent = panel

	local bar = Instance.new("Frame")
	bar.Position = UDim2.new(0, 16, 0, 34)
	bar.Size = UDim2.new(1, -32, 0, 18)
	bar.BackgroundColor3 = Color3.fromRGB(58, 72, 80)
	bar.BorderSizePixel = 0
	bar.Parent = panel

	local zone = Instance.new("Frame")
	zone.Position = UDim2.fromScale(hook.zoneStart, 0)
	zone.Size = UDim2.fromScale(hook.zoneEnd - hook.zoneStart, 1)
	zone.BackgroundColor3 = Color3.fromRGB(95, 222, 147)
	zone.BorderSizePixel = 0
	zone.Parent = bar

	local marker = Instance.new("Frame")
	marker.AnchorPoint = Vector2.new(0.5, 0.5)
	marker.Position = UDim2.fromScale(0, 0.5)
	marker.Size = UDim2.fromOffset(4, 24)
	marker.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	marker.BorderSizePixel = 0
	marker.ZIndex = 2
	marker.Parent = bar

	local button = Instance.new("TextButton")
	button.AnchorPoint = Vector2.new(0.5, 0)
	button.Position = UDim2.new(0.5, 0, 0, 62)
	button.Size = UDim2.new(0.72, 0, 0, 46)
	button.BackgroundColor3 = Color3.fromRGB(38, 102, 73)
	button.BorderSizePixel = 0
	button.Text = "Suge"
	button.Font = Enum.Font.GothamBold
	button.TextSize = 18
	button.TextColor3 = Color3.fromRGB(255, 255, 255)
	button.Parent = panel

	local state = { hook = hook, gui = gui }
	activeHook = state
	button.Activated:Connect(function()
		if activeHook == state then pressHook() end
	end)
	state.render = RunService.RenderStepped:Connect(function()
		if activeHook ~= state then return end
		local now = Workspace:GetServerTimeNow()
		if not player.Character or tool.Parent ~= player.Character or now >= hook.endsAt + 0.5 then
			closeHook()
			return
		end
		local elapsed = math.clamp((state.pressedAt or now) - hook.startAt, 0, hook.endsAt - hook.startAt)
		local progress = 1 - math.abs((elapsed / hook.sweepSeconds) % 2 - 1)
		marker.Position = UDim2.fromScale(progress, 0.5)
	end)
	gui.Parent = playerGui
end

remote.OnClientEvent:Connect(function(action, payload, tool)
	if action == "HookStart" then
		showHook(payload, tool)
	elseif action == "HookEnd" and activeHook and activeHook.hook.id == payload then
		closeHook()
	end
end)

local function activateRod(position)
	local character = player.Character
	local camera = Workspace.CurrentCamera
	if not character or not camera then return end

	for _, tool in ipairs(character:GetChildren()) do
		if tool:IsA("Tool") and tool.Enabled and isRodTool(tool) then
			local aim = position or camera.ViewportSize / 2
			local ray = camera:ViewportPointToRay(aim.X, aim.Y)
			remote:FireServer(tool, ray.Origin, ray.Direction)
			return
		end
	end
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then return end
	if activeHook then
		if input.KeyCode == Enum.KeyCode.ButtonR2 then pressHook() end
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		activateRod(UserInputService:GetMouseLocation())
	elseif input.KeyCode == Enum.KeyCode.ButtonR2 then
		activateRod()
	end
end)

UserInputService.TouchTapInWorld:Connect(function(position, processed)
	if not processed and not activeHook then activateRod(position) end
end)
