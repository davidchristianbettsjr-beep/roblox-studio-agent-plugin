--[[
	Decides what a server should do when it finds a player's record while
	loading it. Pure function, unit-tested in tests/specs/SessionLock.spec.luau.

	A lock is { JobId = string, PlaceId = number, Time = os.time() }. The
	server that owns a player's session refreshes Time on every save and
	clears the lock when the player leaves.

	Decisions:
	  Acquire  no lock, or the lock is already ours: take it
	  Steal    the lock belongs to a server that has stopped refreshing it
	           (crashed), or we've waited as long as we're willing to
	  Wait     another live server holds it; try again shortly (it's usually
	           saving the player on their way out)
	  GiveUp   still locked after the last attempt and stealing is disabled
]]

export type Lock = { JobId: string, PlaceId: number?, Time: number }

export type Context = {
	JobId: string,
	Now: number,
	Attempt: number,
	MaxAttempts: number,
	StaleAfterSeconds: number,
	StealWhenAttemptsRunOut: boolean,
}

export type Decision = "Acquire" | "Steal" | "Wait" | "GiveUp"

local SessionLock = {}

function SessionLock.Decide(lock: Lock?, context: Context): Decision
	if lock == nil or lock.JobId == context.JobId then
		return "Acquire"
	end
	local age = context.Now - (lock.Time or 0)
	if age >= context.StaleAfterSeconds then
		return "Steal"
	end
	if context.Attempt >= context.MaxAttempts then
		return if context.StealWhenAttemptsRunOut then "Steal" else "GiveUp"
	end
	return "Wait"
end

return SessionLock
