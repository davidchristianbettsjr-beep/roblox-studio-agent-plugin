--[[
	The only way server code listens to remotes. Every request passes three
	gates before game code sees it:

	  1. Rate limit: a token bucket per player (Config/Network.RateLimits).
	  2. Parse: a function turns the raw arguments into a trusted table, or
	     returns nil if anything is the wrong type, out of range or unknown.
	  3. Handler: only ever sees parsed values.

	Dropped and malformed requests add to the player's suspicion score.
	Exploiters can fire remotes with any arguments at any rate, so nothing a
	client sends is trusted until it has been parsed here.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local NetworkConfig = require(Shared.Config.Network)
local RateLimiter = require(Shared.Util.RateLimiter)
local Suspicion = require(script.Parent.Parent.Security.Suspicion)

local RemoteGuard = {}

local limiters: { any } = {}

Players.PlayerRemoving:Connect(function(player)
	for _, limiter in limiters do
		limiter:Remove(player)
	end
	Suspicion.Forget(player)
end)

local function makeLimiter(name: string)
	local limits = NetworkConfig.RateLimits[name]
	assert(limits, `Config/Network.RateLimits has no entry for remote "{name}"`)
	local limiter = RateLimiter.new(limits.PerSecond, limits.Burst)
	table.insert(limiters, limiter)
	return limiter
end

local function admit(player: Player, name: string, limiter, parse, ...): any
	if not limiter:Allow(player) then
		Suspicion.Add(player, "RateLimit", NetworkConfig.Suspicion.DroppedRequestWeight, name)
		return nil
	end
	local ok, parsed = pcall(parse, ...)
	if not ok or parsed == nil then
		Suspicion.Add(player, "Malformed", NetworkConfig.Suspicion.MalformedRequestWeight, name)
		return nil
	end
	return parsed
end

-- Listen to a RemoteEvent. `parse(...)` returns the trusted payload or nil.
function RemoteGuard.OnEvent(remote: RemoteEvent, parse: (...any) -> any, handler: (Player, any) -> ())
	local limiter = makeLimiter(remote.Name)
	remote.OnServerEvent:Connect(function(player, ...)
		local parsed = admit(player, remote.Name, limiter, parse, ...)
		if parsed ~= nil then
			handler(player, parsed)
		end
	end)
end

-- Answer a RemoteFunction. Rejected requests return nil.
function RemoteGuard.OnInvoke(remote: RemoteFunction, parse: (...any) -> any, handler: (Player, any) -> any)
	local limiter = makeLimiter(remote.Name)
	remote.OnServerInvoke = function(player, ...)
		local parsed = admit(player, remote.Name, limiter, parse, ...)
		if parsed == nil then
			return nil
		end
		return handler(player, parsed)
	end
end

-- Parser for remotes that take no arguments.
function RemoteGuard.NoArgs(): any
	return true
end

return RemoteGuard
