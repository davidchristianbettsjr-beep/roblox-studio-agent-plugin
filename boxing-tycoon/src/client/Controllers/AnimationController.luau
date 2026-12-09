--[[
	AnimationController: decides how each fighter looks, using animation
	assets where Config/Animations has them and procedural poses otherwise.

	Base poses follow replicated state:
	  KnockedDown / KO        -> lying on the canvas
	  Blocking / BlockStun    -> high guard (your own block shows instantly,
	                             before the server confirms it)
	  in a combat zone        -> boxing guard
	  otherwise               -> nothing (normal Roblox walk/idle)

	Actions (punches, slips, reactions) are played when CombatController
	predicts your own action, or when the server's CombatFx says someone
	else acted.

	Asset animations played on your own character replicate to other players
	automatically, so for other players with an asset set we play nothing
	(their own client already does). NPC asset animations will be played by
	the server when CPU fighters arrive in Milestone 2; until then NPCs
	always use procedural poses.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AnimationConfig = require(Shared.Config.Animations)
local CombatConfig = require(Shared.Config.Combat)
local Poses = require(Shared.Config.ProceduralPoses)

local ClientRoot = script.Parent.Parent
local PoseMath = require(ClientRoot.Animation.PoseMath)
local ProceduralAnimator = require(ClientRoot.Animation.ProceduralAnimator)

local LocalPlayer = Players.LocalPlayer

local AnimationController = {}

local built: { [string]: { [string]: CFrame } } = {}
local localBlockOverride = false
local tracks: { [string]: AnimationTrack } = {} -- asset tracks on our own character
local currentLoop: string? = nil

local function pose(name: string): { [string]: CFrame }
	local cached = built[name]
	if cached == nil then
		cached = PoseMath.Build(Poses[name])
		built[name] = cached
	end
	return cached
end

local function punchPose(move: string, body: boolean): { [string]: CFrame }
	local key = if body then move .. "Body" else move
	local cached = built[key]
	if cached == nil then
		local spec = Poses[move]
		if body then
			local hand = CombatConfig.Moves[move].Hand
			-- Orthodox: lead = left. Mirrored poses (southpaw) arrive with styles in M2.
			local shoulder = if hand == "Lead" then "LeftShoulder" else "RightShoulder"
			spec = PoseMath.WithBody(spec, shoulder, Poses.BodyAdjust)
		end
		cached = PoseMath.Build(spec)
		built[key] = cached
	end
	return cached
end

local function assetId(key: string): string?
	local entry = AnimationConfig.Assets[key]
	if entry and entry.Id ~= "" then
		return entry.Id
	end
	return nil
end

local function isLocalCharacter(model: Model): boolean
	return model == LocalPlayer.Character
end

local function isOtherPlayer(model: Model): boolean
	return Players:GetPlayerFromCharacter(model) ~= nil and not isLocalCharacter(model)
end

local function getTrack(key: string): AnimationTrack?
	local existing = tracks[key]
	if existing then
		return existing
	end
	local id = assetId(key)
	local character = LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local animator = humanoid and humanoid:FindFirstChildOfClass("Animator")
	if id == nil or animator == nil then
		return nil
	end
	local animation = Instance.new("Animation")
	animation.AnimationId = id
	local ok, track = pcall(function()
		return animator:LoadAnimation(animation)
	end)
	if not ok then
		warn(`[AnimationController] couldn't load {key} ({id}): {tostring(track)}`)
		return nil
	end
	track.Priority = Enum.AnimationPriority.Action
	tracks[key] = track
	return track
end

-- Returns true if an asset animation handled it.
local function playAsset(model: Model, key: string, duration: number?): boolean
	if not isLocalCharacter(model) then
		return false
	end
	local track = getTrack(key)
	if track == nil then
		return false
	end
	local speed = 1
	local entry = AnimationConfig.Assets[key]
	if duration and entry.ImpactTime then
		speed = entry.ImpactTime / duration
	end
	track:Play(AnimationConfig.FadeIn, 1, speed)
	return true
end

local function basePoseName(model: Model): string?
	local state = model:GetAttribute("CombatState")
	if state == "KnockedDown" or state == "KO" then
		return "KnockedDown"
	end
	local blocking = state == "Blocking" or state == "BlockStun"
	if isLocalCharacter(model) then
		blocking = localBlockOverride and state ~= "Standing"
	end
	if blocking then
		return "Block"
	end
	if model:GetAttribute("InCombatZone") then
		return "Guard"
	end
	return nil
end

local function updateLocalLoop(name: string?)
	if name == currentLoop then
		return
	end
	if currentLoop and tracks[currentLoop] then
		tracks[currentLoop]:Stop(AnimationConfig.FadeOut)
	end
	currentLoop = nil
	if name and assetId(name) then
		local track = getTrack(name)
		if track then
			track.Looped = true
			track.Priority = Enum.AnimationPriority.Idle
			track:Play(AnimationConfig.FadeIn)
			currentLoop = name
		end
	end
end

local function refreshBase(model: Model)
	if isOtherPlayer(model) then
		local name = basePoseName(model)
		-- Their client plays a looping asset if one exists.
		if name and assetId(name) then
			ProceduralAnimator.SetBase(model, nil)
			return
		end
	end
	local name = basePoseName(model)
	if isLocalCharacter(model) then
		updateLocalLoop(name)
		if name and assetId(name) then
			ProceduralAnimator.SetBase(model, nil)
			return
		end
	end
	ProceduralAnimator.SetBase(model, if name then pose(name) else nil)
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

-- A punch: `windup` is the time to impact, `recovery` the time after.
function AnimationController:PlayMove(model: Model, move: string, body: boolean, windup: number, recovery: number?)
	local key = if body then move .. "Body" else move
	if playAsset(model, key, windup) then
		return
	end
	if isOtherPlayer(model) and assetId(key) then
		return
	end
	local recover = recovery or CombatConfig.Moves[move].Recovery
	ProceduralAnimator.PlayAction(model, punchPose(move, body), windup, Poses.Timing.PunchHoldSeconds, recover)
end

function AnimationController:PlaySlip(model: Model, direction: string)
	local key = if direction == "Duck" then "Duck" else "Slip" .. direction
	if playAsset(model, key) then
		return
	end
	if isOtherPlayer(model) and assetId(key) then
		return
	end
	local slip = CombatConfig.Slip
	local inTime = slip.EvadeEnd * 0.4
	ProceduralAnimator.PlayAction(model, pose(key), inTime, slip.EvadeEnd - inTime, slip.Duration - slip.EvadeEnd + 0.1)
end

function AnimationController:PlayReaction(model: Model, body: boolean)
	local key = if body then "HitBody" else "HitHead"
	if playAsset(model, key) then
		return
	end
	if isOtherPlayer(model) and assetId(key) then
		return
	end
	local length = Poses.Timing.ReactionSeconds
	ProceduralAnimator.PlayAction(model, pose(key), length * 0.2, length * 0.2, length * 0.6)
end

-- Cancel your own predicted action (the server rejected it).
function AnimationController:CancelAction(model: Model)
	ProceduralAnimator.StopAction(model)
	if isLocalCharacter(model) then
		for key, track in tracks do
			if key ~= currentLoop and track.IsPlaying then
				track:Stop(AnimationConfig.FadeOut)
			end
		end
	end
end

-- Show your own block immediately, before the server confirms it.
function AnimationController:SetLocalBlock(blocking: boolean)
	localBlockOverride = blocking
	local character = LocalPlayer.Character
	if character then
		refreshBase(character)
	end
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

local watched: { [Model]: { RBXScriptConnection } } = {}

local function watch(model: Instance)
	if not model:IsA("Model") or watched[model] then
		return
	end
	local connections = {
		model:GetAttributeChangedSignal("CombatState"):Connect(function()
			refreshBase(model)
		end),
		model:GetAttributeChangedSignal("InCombatZone"):Connect(function()
			refreshBase(model)
		end),
	}
	watched[model] = connections
	refreshBase(model)
end

local function unwatch(model: Instance)
	local connections = watched[model :: Model]
	if connections then
		for _, connection in connections do
			connection:Disconnect()
		end
		watched[model :: Model] = nil
	end
	if model:IsA("Model") then
		ProceduralAnimator.Forget(model)
	end
end

function AnimationController:Start()
	CollectionService:GetInstanceAddedSignal("Combatant"):Connect(watch)
	CollectionService:GetInstanceRemovedSignal("Combatant"):Connect(unwatch)
	for _, model in CollectionService:GetTagged("Combatant") do
		watch(model)
	end

	LocalPlayer.CharacterAdded:Connect(function()
		table.clear(tracks)
		currentLoop = nil
		localBlockOverride = false
	end)

	RunService.PreSimulation:Connect(function(dt)
		local camera = workspace.CurrentCamera
		ProceduralAnimator.Step(
			dt,
			Poses.Timing.StateBlendSpeed,
			if camera then camera.CFrame.Position else nil,
			Poses.Timing.MaxAnimatedDistance
		)
	end)
end

return AnimationController
