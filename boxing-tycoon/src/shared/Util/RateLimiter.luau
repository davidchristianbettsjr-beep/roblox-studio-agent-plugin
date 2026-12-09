--[[
	Token-bucket rate limiter, one bucket per key (usually a Player).

	Each key may make `burst` requests at once, refilled at `perSecond`.
	The server uses it on every RemoteEvent; the client uses it to throttle
	its own mashing so honest players never hit the server's limit.

	Pure Luau with an injectable clock, so it's unit-tested outside Studio.
]]

local RateLimiter = {}
RateLimiter.__index = RateLimiter

export type RateLimiter = typeof(setmetatable(
	{} :: {
		_perSecond: number,
		_burst: number,
		_clock: () -> number,
		_buckets: { [any]: { tokens: number, last: number } },
	},
	RateLimiter
))

function RateLimiter.new(perSecond: number, burst: number, clock: (() -> number)?): RateLimiter
	assert(perSecond > 0, "perSecond must be positive")
	assert(burst >= 1, "burst must be at least 1")
	return setmetatable({
		_perSecond = perSecond,
		_burst = burst,
		_clock = clock or os.clock,
		_buckets = {},
	}, RateLimiter)
end

-- Returns true and spends a token if `key` may act now.
function RateLimiter.Allow(self: RateLimiter, key: any): boolean
	local now = self._clock()
	local bucket = self._buckets[key]
	if bucket == nil then
		bucket = { tokens = self._burst, last = now }
		self._buckets[key] = bucket
	else
		local refill = (now - bucket.last) * self._perSecond
		bucket.tokens = math.min(self._burst, bucket.tokens + refill)
		bucket.last = now
	end

	if bucket.tokens >= 1 then
		bucket.tokens -= 1
		return true
	end
	return false
end

-- Forget a key (call when a player leaves so the table doesn't grow).
function RateLimiter.Remove(self: RateLimiter, key: any)
	self._buckets[key] = nil
end

return RateLimiter
