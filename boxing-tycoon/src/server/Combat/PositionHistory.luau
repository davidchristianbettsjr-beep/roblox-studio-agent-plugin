--[[
	Recent root-part CFrames for one fighter, sampled every server frame, so
	lag compensation can ask "where was this fighter at time t?". Samples
	older than `maxAge` seconds are dropped. Between two samples the answer
	is interpolated.
]]

local PositionHistory = {}
PositionHistory.__index = PositionHistory

export type PositionHistory = typeof(setmetatable(
	{} :: { _times: { number }, _frames: { CFrame }, _maxAge: number },
	PositionHistory
))

function PositionHistory.new(maxAge: number): PositionHistory
	return setmetatable({ _times = {}, _frames = {}, _maxAge = maxAge }, PositionHistory)
end

function PositionHistory.Push(self: PositionHistory, time: number, cframe: CFrame)
	local times, frames = self._times, self._frames
	table.insert(times, time)
	table.insert(frames, cframe)
	-- Drop old samples, but always keep at least two.
	local cutoff = time - self._maxAge
	local drop = 0
	for index = 1, #times - 2 do
		if times[index] < cutoff then
			drop = index
		else
			break
		end
	end
	if drop > 0 then
		table.move(times, drop + 1, #times, 1)
		table.move(frames, drop + 1, #frames, 1)
		for _ = 1, drop do
			table.remove(times)
			table.remove(frames)
		end
	end
end

function PositionHistory.Latest(self: PositionHistory): CFrame?
	return self._frames[#self._frames]
end

-- The CFrame at `time`, clamped to the oldest/newest sample.
function PositionHistory.Sample(self: PositionHistory, time: number): CFrame?
	local times, frames = self._times, self._frames
	local count = #times
	if count == 0 then
		return nil
	end
	if time >= times[count] then
		return frames[count]
	end
	if time <= times[1] then
		return frames[1]
	end
	-- Newest-first search: lag compensation asks about the recent past.
	for index = count - 1, 1, -1 do
		local t0 = times[index]
		if t0 <= time then
			local t1 = times[index + 1]
			local alpha = if t1 > t0 then (time - t0) / (t1 - t0) else 0
			return frames[index]:Lerp(frames[index + 1], alpha)
		end
	end
	return frames[1]
end

function PositionHistory.Clear(self: PositionHistory)
	table.clear(self._times)
	table.clear(self._frames)
end

return PositionHistory
