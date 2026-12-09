--[[
	CombatService: connects CombatCore (the rules) to the Roblox world.

	Every server frame (Heartbeat) it:
	  1. records each fighter's root CFrame into their PositionHistory, so
	     punches can be checked against where targets *were* on the
	     attacker's screen (lag compensation);
	  2. steps CombatCore;
	  3. copies each fighter's health / stamina / state into attributes on
	     their model, which replicate to every client for HUDs and poses;
	  4. turns core events into cosmetic effects for nearby clients
	     (CombatFx, an UnreliableRemoteEvent: a lost effect doesn't matter,
	     and unreliable events never hold up anything else) and into
	     Events for other server systems (stats now, XP and challenges later).

	Players request actions through the Action remote; RemoteGuard rate
	limits and ActionValidator parses them before they reach the core.

	Attributes set on every fighter model (tagged "Combatant"):
	  CombatantId, IsNpc, CombatState, Health, MaxHealth, Stamina,
	  MaxStamina, KnockdownMeter, DownCount, GetUpProgress
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.Config.Combat)
local Remotes = require(Shared.Net.Remotes)
local Signal = require(Shared.Util.Signal)

local ServerRoot = script.Parent.Parent
local ActionValidator = require(ServerRoot.Net.ActionValidator)
local CombatCore = require(ServerRoot.Combat.CombatCore)
local PositionHistory = require(ServerRoot.Combat.PositionHistory)
local RemoteGuard = require(ServerRoot.Net.RemoteGuard)
local CharacterService = require(script.Parent.CharacterService)
local MovementService = require(script.Parent.MovementService)

local COMBATANT_TAG = "Combatant"

local CombatService = {}

-- Fired with each CombatCore event (see CombatCore for the list), after
-- effects have been sent. Fighter fields are CombatCore fighter tables;
-- use fighter.Kind == "Player" and fighter.Owner to get the Player.
CombatService.Events = Signal.new()

type Entry = {
	Fighter: any,
	Model: Model,
	Root: BasePart,
	History: any,
	Synced: { [string]: any },
}

local core: any = nil
local entries: { [number]: Entry } = {} -- by fighter id
local fighterByModel: { [Model]: any } = {}
local fighterByPlayer: { [Player]: any } = {}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function rewindFor(fighter): number
	local lag = CombatConfig.LagCompensation
	if not lag.Enabled or fighter.Kind ~= "Player" then
		return 0
	end
	local ok, ping = pcall(function()
		return fighter.Owner:GetNetworkPing()
	end)
	if not ok or type(ping) ~= "number" then
		ping = 0.1
	end
	return math.min(ping * lag.PingMultiplier + lag.ExtraSeconds, lag.MaxRewindSeconds)
end

local function canDamage(attacker, target): boolean
	if attacker.Kind == "Player" and target.Kind == "Player" then
		if not CombatConfig.Rules.AllowPlayerVsPlayer then
			return false
		end
	end
	-- Players can only be hit inside a combat zone.
	if target.Kind == "Player" and not MovementService:IsInCombatZone(target.Owner) then
		return false
	end
	return true
end

local function modelOf(fighter): Model?
	local entry = fighter and entries[fighter.Id]
	return entry and entry.Model
end

local function roundTo(value: number, step: number): number
	return math.floor(value / step + 0.5) * step
end

-- Copy fighter values into model attributes, only when they change, so
-- regenerating stamina doesn't spam replication every frame.
local function syncAttributes(entry: Entry)
	local fighter = entry.Fighter
	local values = {
		CombatState = fighter.State,
		Health = roundTo(fighter.Health, 1),
		MaxHealth = fighter.Stats.MaxHealth,
		Stamina = roundTo(fighter.Stamina, 1),
		MaxStamina = fighter.Stats.MaxStamina,
		KnockdownMeter = roundTo(fighter.Knockdown, 1),
		DownCount = if fighter.Down then fighter.Down.Count else 0,
		GetUpProgress = roundTo(CombatCore.GetUpFraction(fighter), 0.02),
	}
	local synced = entry.Synced
	for name, value in values do
		if synced[name] ~= value then
			synced[name] = value
			entry.Model:SetAttribute(name, value)
		end
	end
end

local function playersNear(position: Vector3, radius: number): { Player }
	local result = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and (root.Position - position).Magnitude <= radius then
			table.insert(result, player)
		end
	end
	return result
end

local function sendFx(payload: { [string]: any }, position: Vector3, except: Player?)
	local remote = Remotes.Get("CombatFx")
	for _, player in playersNear(position, CombatConfig.Replication.FxRadius) do
		if player ~= except then
			remote:FireClient(player, payload)
		end
	end
end

local function sendResult(fighter, seq: number?, reason: string?)
	if fighter.Kind == "Player" and seq ~= nil then
		Remotes.Get("ActionResult"):FireClient(fighter.Owner, { s = seq, r = reason })
	end
end

local function positionOf(fighter): Vector3?
	local entry = entries[fighter.Id]
	return entry and entry.Root.Position
end

---------------------------------------------------------------------------
-- Core events -> effects
---------------------------------------------------------------------------

local function round1(value: number): number
	return math.floor(value * 10 + 0.5) / 10
end

local function onCoreEvent(event: { [string]: any })
	local kind = event.Type
	if kind == "MoveStarted" then
		local fighter = event.Fighter
		local position = positionOf(fighter)
		if position then
			-- The attacker's own client already predicted this.
			local except = if fighter.Kind == "Player" then fighter.Owner else nil
			sendFx(
				{ e = "Move", a = modelOf(fighter), m = event.Move, b = event.Body, w = event.Windup },
				position,
				except
			)
		end
	elseif kind == "SlipStarted" then
		local fighter = event.Fighter
		local position = positionOf(fighter)
		if position then
			local except = if fighter.Kind == "Player" then fighter.Owner else nil
			sendFx({ e = "Slip", a = modelOf(fighter), d = event.Direction }, position, except)
		end
	elseif kind == "Hit" then
		sendFx({
			e = "Hit",
			a = modelOf(event.Attacker),
			t = modelOf(event.Target),
			m = event.Move,
			b = event.Body,
			o = event.Outcome,
			d = round1(event.Damage),
			c = event.Counter,
			k = event.Combo,
			p = event.Position,
		}, event.Position)
	elseif kind == "Evaded" then
		local position = positionOf(event.Target)
		if position then
			sendFx(
				{ e = "Evade", a = modelOf(event.Attacker), t = modelOf(event.Target), d = event.Direction },
				position
			)
		end
	elseif kind == "Interrupted" then
		sendResult(event.Fighter, event.Seq, "Interrupted")
	elseif kind == "Rejected" then
		sendResult(event.Fighter, event.Seq, event.Reason)
	elseif kind == "GuardBreak" or kind == "Knockdown" or kind == "GetUp" or kind == "KO" or kind == "Count" then
		local position = positionOf(event.Fighter)
		if position then
			sendFx({
				e = kind,
				t = modelOf(event.Fighter),
				a = modelOf(event.Attacker),
				n = event.Count,
			}, position)
		end
	end

	CombatService.Events:Fire(event)
end

---------------------------------------------------------------------------
-- Registration
---------------------------------------------------------------------------

local function register(fighter, model: Model, root: BasePart)
	local entry: Entry = {
		Fighter = fighter,
		Model = model,
		Root = root,
		History = PositionHistory.new(CombatConfig.LagCompensation.HistorySeconds),
		Synced = {},
	}
	entries[fighter.Id] = entry
	fighterByModel[model] = fighter
	model:SetAttribute("CombatantId", fighter.Id)
	model:SetAttribute("IsNpc", fighter.Kind ~= "Player")
	syncAttributes(entry)
	CollectionService:AddTag(model, COMBATANT_TAG)
end

local function unregister(fighter)
	local entry = entries[fighter.Id]
	if entry then
		entries[fighter.Id] = nil
		fighterByModel[entry.Model] = nil
		if entry.Model.Parent then
			CollectionService:RemoveTag(entry.Model, COMBATANT_TAG)
		end
	end
	core:RemoveFighter(fighter)
end

local function onCharacterReady(player: Player, character: Model, _humanoid: Humanoid, root: BasePart)
	local previous = fighterByPlayer[player]
	if previous then
		unregister(previous)
	end
	-- Milestone 2 passes the player's attribute-derived stats here.
	local fighter = core:AddFighter({ Kind = "Player", Owner = player })
	fighterByPlayer[player] = fighter
	register(fighter, character, root)
end

local function onCharacterRemoving(player: Player, character: Model)
	local fighter = fighterByPlayer[player]
	if fighter and fighterByModel[character] == fighter then
		fighterByPlayer[player] = nil
		unregister(fighter)
	end
end

---------------------------------------------------------------------------
-- Player actions
---------------------------------------------------------------------------

local function onAction(player: Player, action)
	local fighter = fighterByPlayer[player]
	if fighter == nil then
		return
	end
	local seq = action.Seq
	-- Fighting only happens in combat zones; blocks and mashing are allowed
	-- anywhere (they can't hurt anyone).
	if (action.Type == "Punch" or action.Type == "Slip") and not MovementService:IsInCombatZone(player) then
		sendResult(fighter, seq, "NotInZone")
		return
	end
	local ok, reason = core:RequestAction(fighter, action, os.clock())
	if not ok then
		sendResult(fighter, seq, reason)
	end
end

---------------------------------------------------------------------------
-- Public API (used by NPC services now, bouts later)
---------------------------------------------------------------------------

-- Adds an NPC fighter. `stats` overrides Combat.BaseStats.
function CombatService:RegisterNpc(model: Model, root: BasePart, stats: { [string]: number }?)
	local fighter = core:AddFighter({ Kind = "Npc", Owner = model, Stats = stats })
	register(fighter, model, root)
	return fighter
end

function CombatService:UnregisterNpc(fighter)
	unregister(fighter)
end

-- Same rules as players, minus the remote: (ok, reason).
function CombatService:NpcAction(fighter, action: { [string]: any }): (boolean, string?)
	return core:RequestAction(fighter, action, os.clock())
end

function CombatService:GetFighterForPlayer(player: Player)
	return fighterByPlayer[player]
end

function CombatService:GetFighterForModel(model: Model)
	return fighterByModel[model]
end

function CombatService:GetModel(fighter): Model?
	return modelOf(fighter)
end

function CombatService:GetRootCFrame(fighter): CFrame?
	local entry = entries[fighter.Id]
	return entry and entry.Root.CFrame
end

-- Nearest fighter to `position` passing `filter(fighter)`, with its distance.
function CombatService:GetNearestFighter(position: Vector3, filter: ((any) -> boolean)?): (any, number)
	local best, bestDistance = nil, math.huge
	for _, entry in entries do
		local fighter = entry.Fighter
		if filter == nil or filter(fighter) then
			local distance = (entry.Root.Position - position).Magnitude
			if distance < bestDistance then
				best, bestDistance = fighter, distance
			end
		end
	end
	return best, bestDistance
end

-- Replace a fighter's stats (Milestone 2: attributes and gear).
function CombatService:SetStats(fighter, stats: { [string]: number }?)
	core:SetStats(fighter, stats)
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

local function heartbeat()
	local now = os.clock()
	for id, entry in entries do
		if entry.Root.Parent == nil then
			-- The model was destroyed without telling us (e.g. an NPC removed in Studio).
			unregister(entry.Fighter)
			entries[id] = nil
		else
			entry.History:Push(now, entry.Root.CFrame)
		end
	end
	core:Step(now)
	for _, entry in entries do
		syncAttributes(entry)
	end
end

function CombatService:Init()
	core = CombatCore.new({
		Config = CombatConfig,
		GetRootCFrame = function(fighter)
			local entry = entries[fighter.Id]
			return entry and entry.Root.CFrame
		end,
		GetTargetCFrame = function(fighter, rewindSeconds)
			local entry = entries[fighter.Id]
			if entry == nil then
				return nil
			end
			if rewindSeconds <= 0 then
				return entry.Root.CFrame
			end
			return entry.History:Sample(os.clock() - rewindSeconds) or entry.Root.CFrame
		end,
		GetRewindSeconds = rewindFor,
		CanDamage = canDamage,
		Emit = onCoreEvent,
	})

	CharacterService.CharacterReady:Connect(onCharacterReady)
	CharacterService.CharacterRemoving:Connect(onCharacterRemoving)
	Players.PlayerRemoving:Connect(function(player)
		local fighter = fighterByPlayer[player]
		if fighter then
			fighterByPlayer[player] = nil
			unregister(fighter)
		end
	end)

	RemoteGuard.OnEvent(Remotes.Get("Action"), ActionValidator.Parse, onAction)
end

function CombatService:Start()
	RunService.Heartbeat:Connect(heartbeat)
end

return CombatService
