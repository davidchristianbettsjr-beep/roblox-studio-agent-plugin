--[[
	MovementService: decides where each player may fight and how fast they
	may move, and checks they don't move faster.

	Roblox lets each client simulate its own character, so the client
	applies speeds (client/Controllers/MovementController). The server's
	job is to:
	  - work out whether a player is in a combat zone (authoritative; the
	    client can't claim to be in the ring) and publish it, plus the
	    baseline speeds, as character attributes:
	      InCombatZone, BaseWalkSpeed, BaseJumpHeight
	  - sample positions and flag anyone covering more ground than their
	    speed allows (Config/Movement.SpeedCheck).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MovementConfig = require(Shared.Config.Movement)
local Signal = require(Shared.Util.Signal)

local ServerRoot = script.Parent.Parent
local Zones = require(ServerRoot.World.Zones)
local Suspicion = require(ServerRoot.Security.Suspicion)
local CharacterService = require(script.Parent.CharacterService)

local MovementService = {}

-- (player, inZone: boolean)
MovementService.ZoneChanged = Signal.new()

type Tracked = {
	Character: Model,
	Humanoid: Humanoid,
	Root: BasePart,
	InZone: boolean,
	LastSamplePosition: Vector3?,
	LastSampleTime: number,
	LastValidCFrame: CFrame?,
	Violations: number,
}

local tracked: { [Player]: Tracked } = {}

local function applyZoneAttributes(entry: Tracked)
	local speeds = if entry.InZone then MovementConfig.Stance else MovementConfig.Default
	entry.Character:SetAttribute("InCombatZone", entry.InZone)
	entry.Character:SetAttribute("BaseWalkSpeed", speeds.WalkSpeed)
	entry.Character:SetAttribute("BaseJumpHeight", speeds.JumpHeight)
end

local function onCharacterReady(player: Player, character: Model, humanoid: Humanoid, root: BasePart)
	local entry: Tracked = {
		Character = character,
		Humanoid = humanoid,
		Root = root,
		InZone = Zones.Find(root.Position) ~= nil,
		LastSamplePosition = nil,
		LastSampleTime = 0,
		LastValidCFrame = nil,
		Violations = 0,
	}
	tracked[player] = entry
	applyZoneAttributes(entry)
	MovementService.ZoneChanged:Fire(player, entry.InZone)
end

local function onCharacterRemoving(player: Player, character: Model)
	local entry = tracked[player]
	if entry and entry.Character == character then
		tracked[player] = nil
	end
end

local function zoneLoop()
	while true do
		task.wait(MovementConfig.ZoneCheckInterval)
		for player, entry in tracked do
			if entry.Root.Parent ~= nil then
				local inZone = Zones.Find(entry.Root.Position) ~= nil
				if inZone ~= entry.InZone then
					entry.InZone = inZone
					applyZoneAttributes(entry)
					MovementService.ZoneChanged:Fire(player, inZone)
				end
			end
		end
	end
end

local function horizontalDistance(a: Vector3, b: Vector3): number
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function speedCheckLoop()
	local config = MovementConfig.SpeedCheck
	-- The fastest anyone may legitimately walk, whichever zone they're in.
	local maxSpeed = math.max(MovementConfig.Default.WalkSpeed, MovementConfig.Stance.WalkSpeed)
	while true do
		task.wait(config.Interval)
		local now = os.clock()
		for player, entry in tracked do
			local root = entry.Root
			if root.Parent ~= nil then
				local position = root.Position
				local last = entry.LastSamplePosition
				if last then
					local elapsed = now - entry.LastSampleTime
					local allowed = maxSpeed * config.Tolerance * elapsed + config.BurstAllowanceStuds
					local moved = horizontalDistance(position, last)
					if moved > allowed then
						entry.Violations += 1
						if entry.Violations >= config.ViolationsBeforeFlag then
							Suspicion.Add(
								player,
								"Movement",
								20,
								`moved {math.floor(moved)} studs in {string.format("%.2f", elapsed)}s (allowed {math.floor(
									allowed
								)})`
							)
							if config.RubberBand and entry.LastValidCFrame then
								entry.Character:PivotTo(entry.LastValidCFrame)
								position = entry.LastValidCFrame.Position
							end
						end
					else
						entry.Violations = 0
						entry.LastValidCFrame = root.CFrame
					end
				end
				entry.LastSamplePosition = position
				entry.LastSampleTime = now
			end
		end
	end
end

-- Call after the server moves a player on purpose (spawning into an arena,
-- teleporting to their gym) so the jump isn't flagged.
function MovementService:NotifyTeleport(player: Player)
	local entry = tracked[player]
	if entry then
		entry.LastSamplePosition = nil
		entry.LastValidCFrame = nil
		entry.Violations = 0
	end
end

function MovementService:IsInCombatZone(player: Player): boolean
	local entry = tracked[player]
	return entry ~= nil and entry.InZone
end

function MovementService:Init()
	CharacterService.CharacterReady:Connect(onCharacterReady)
	CharacterService.CharacterRemoving:Connect(onCharacterRemoving)
	Players.PlayerRemoving:Connect(function(player)
		tracked[player] = nil
	end)
end

function MovementService:Start()
	task.spawn(zoneLoop)
	if MovementConfig.SpeedCheck.Enabled then
		task.spawn(speedCheckLoop)
	end
end

return MovementService
