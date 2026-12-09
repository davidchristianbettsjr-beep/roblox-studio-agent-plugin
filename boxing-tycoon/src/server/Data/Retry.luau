--[[
	Calls a function that might fail (a DataStore request), retrying with
	exponential backoff: BaseDelay, BaseDelay * 2, BaseDelay * 4, ... capped
	at MaxDelay, with a little random jitter so many servers retrying at
	once don't all retry at the same moment.

	    local ok, result = Retry.Call(function()
	        return store:UpdateAsync(key, transform)
	    end, { Attempts = 5, BaseDelay = 1, MaxDelay = 8 })
]]

export type Options = {
	Attempts: number,
	BaseDelay: number,
	MaxDelay: number,
	Wait: ((seconds: number) -> ())?,
	OnRetry: ((attempt: number, err: any) -> ())?,
	Random: (() -> number)?,
}

local Retry = {}

function Retry.DelayFor(attempt: number, baseDelay: number, maxDelay: number, jitter: number?): number
	local delay = math.min(maxDelay, baseDelay * 2 ^ (attempt - 1))
	return delay * (1 + 0.25 * (jitter or 0))
end

-- Returns true plus fn's results, or false plus the last error.
function Retry.Call(fn: () -> ...any, options: Options): (boolean, ...any)
	local wait = options.Wait or task.wait
	local random = options.Random or math.random
	local lastError: any = nil

	for attempt = 1, options.Attempts do
		local results = table.pack(pcall(fn))
		if results[1] then
			return table.unpack(results, 1, results.n)
		end
		lastError = results[2]
		if attempt < options.Attempts then
			if options.OnRetry then
				options.OnRetry(attempt, lastError)
			end
			wait(Retry.DelayFor(attempt, options.BaseDelay, options.MaxDelay, random()))
		end
	end

	return false, lastError
end

return Retry
