--[[
	CombatController: your side of a fight.

	The server decides everything that matters. This controller makes it
	*feel* instant:
	  1. When you press Jab, it checks what it can locally (not busy, not
	     down, enough stamina by the last known value), starts the punch
	     animation right away and sends the action with a sequence number.
	  2. If the server rejects it (busy, out of stamina, hit first), the
	     server replies with that sequence number and the animation is
	     cancelled. Otherwise the server's verdict arrives as effects.
	  3. A press slightly before you're free is remembered and thrown the
	     moment you are (input buffering), so combos don't get dropped.

	While knocked down, every punch button press is a mash to get up.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.Config.Combat)
local CombatStates = require(Shared.CombatStates)
local Remotes = require(Shared.Net.Remotes)
local RateLimiter = require(Shared.Util.RateLimiter)
local Trove = require(Shared.Util.Trove)

local AnimationController = require(script.Parent.AnimationController)
local HudController = require(script.Parent.HudController)
local InputController = require(script.Parent.InputController)
local LockOnController = require(script.Parent.LockOnController)
local MovementController = require(script.Parent.MovementController)

local LocalPlayer = Players.LocalPlayer

local CombatController = {}

local REJECTION_MESSAGES = {
	Stamina = "Too tired!",
	NotInZone = "Step into the ring to fight",
}

local seq = 0
local windupEndsAt = 0
local busyUntil = 0
local localBlock = false
local buffered: { Kind: string, Move: string?, At: number }? = nil
local pending: { [number]: number } = {} -- seq -> time sent
local mashLimiter = RateLimiter.new(CombatConfig.Knockdown.MashMaxPressesPerSecond, 2)
local characterTrove = Trove.new()

local function character(): Model?
	return LocalPlayer.Character
end

local function serverState(): string
	local model = character()
	return (model and model:GetAttribute("CombatState")) or "Idle"
end

local function speedMultiplier(): number
	-- Milestone 2 publishes Hand Speed as an attribute; until then, baseline.
	local model = character()
	local value = model and model:GetAttribute("SpeedMultiplier")
	return if type(value) == "number" and value > 0 then value else 1
end

local function knownStamina(): number
	local model = character()
	return (model and model:GetAttribute("Stamina")) or 0
end

local function nextSeq(): number
	seq = (seq + 1) % 1000000
	return seq
end

local function send(payload: { [string]: any })
	Remotes.Get("Action"):FireServer(payload)
end

-- The state we predict for ourselves, for movement speed.
local function predictedState(): string?
	local now = os.clock()
	if now < windupEndsAt then
		return "Windup"
	elseif now < busyUntil then
		return "Recovery"
	elseif localBlock then
		return "Blocking"
	end
	return nil
end

local function stunnedByServer(): boolean
	local state = serverState()
	return CombatStates.Down[state] or state == "HitStun" or state == "GuardBroken"
end

local function throwPunch(move: string)
	local model = character()
	if model == nil then
		return
	end
	local def = CombatConfig.Moves[move]
	if knownStamina() < def.StaminaCost then
		HudController:Toast(REJECTION_MESSAGES.Stamina, "Warning")
		return
	end
	local body = InputController:IsHeld("Body")
	local id = nextSeq()
	send({ t = "Punch", m = move, b = body, s = id })
	pending[id] = os.clock()

	local speed = speedMultiplier()
	local windup = def.Windup / speed
	local recovery = def.Recovery / speed
	local now = os.clock()
	windupEndsAt = now + windup
	busyUntil = now + windup + recovery
	AnimationController:PlayMove(model, move, body, windup, recovery)
end

local function doSlip()
	local model = character()
	if model == nil then
		return
	end
	local slip = CombatConfig.Slip
	if knownStamina() < slip.StaminaCost then
		HudController:Toast(REJECTION_MESSAGES.Stamina, "Warning")
		return
	end
	local direction = InputController:GetSlipDirection()
	local id = nextSeq()
	send({ t = "Slip", d = direction, s = id })
	pending[id] = os.clock()
	local now = os.clock()
	windupEndsAt = 0
	busyUntil = now + slip.Duration + slip.Recovery
	AnimationController:PlaySlip(model, direction)
	MovementController:ApplySlip(direction)
end

local function attempt(kind: string, move: string?)
	if stunnedByServer() then
		return
	end
	local now = os.clock()
	if now < busyUntil then
		-- Remember it if it's close enough to when we'll be free.
		if busyUntil - now <= CombatConfig.InputBufferSeconds then
			buffered = { Kind = kind, Move = move, At = now }
		end
		return
	end
	if kind == "Punch" then
		throwPunch(move :: string)
	else
		doSlip()
	end
end

local function onAction(action: string, pressed: boolean)
	if action == "LockOn" then
		if pressed then
			LockOnController:Toggle()
		end
		return
	end
	if action == "Block" then
		localBlock = pressed
		AnimationController:SetLocalBlock(pressed)
		send({ t = "Block", h = pressed })
		return
	end
	if not pressed then
		return
	end

	if CombatConfig.Moves[action] then
		if serverState() == "KnockedDown" then
			if mashLimiter:Allow("self") then
				send({ t = "Mash" })
				HudController:PulseMash()
			end
			return
		end
		attempt("Punch", action)
	elseif action == "Slip" then
		attempt("Slip", nil)
	end
end

local function onActionResult(result)
	if type(result) ~= "table" or type(result.s) ~= "number" then
		return
	end
	if pending[result.s] == nil then
		return
	end
	pending[result.s] = nil
	local model = character()
	if model and result.r ~= "Interrupted" then
		AnimationController:CancelAction(model)
	end
	windupEndsAt = 0
	busyUntil = 0
	buffered = nil
	local message = REJECTION_MESSAGES[result.r]
	if message then
		HudController:Toast(message, "Warning")
	end
end

local function update()
	local now = os.clock()
	if buffered and now >= busyUntil then
		local press = buffered
		buffered = nil
		if now - press.At <= CombatConfig.InputBufferSeconds * 2 then
			attempt(press.Kind, press.Move)
		end
	end
	for id, sentAt in pending do
		if now - sentAt > 3 then
			pending[id] = nil
		end
	end
end

local function bindCharacter(model: Model)
	characterTrove:Clean()
	windupEndsAt, busyUntil, buffered, localBlock = 0, 0, nil, false
	local function syncZone()
		local inZone = model:GetAttribute("InCombatZone") == true
		InputController:SetEnabled(inZone)
		if not inZone and localBlock then
			localBlock = false
			AnimationController:SetLocalBlock(false)
			send({ t = "Block", h = false })
		end
	end
	characterTrove:Add(model:GetAttributeChangedSignal("InCombatZone"):Connect(syncZone))
	syncZone()
end

function CombatController:Start()
	MovementController:SetStateProvider(predictedState)
	InputController.Action:Connect(onAction)
	Remotes.Get("ActionResult").OnClientEvent:Connect(onActionResult)
	RunService.Heartbeat:Connect(update)

	LocalPlayer.CharacterAdded:Connect(bindCharacter)
	if LocalPlayer.Character then
		bindCharacter(LocalPlayer.Character)
	end
end

return CombatController
