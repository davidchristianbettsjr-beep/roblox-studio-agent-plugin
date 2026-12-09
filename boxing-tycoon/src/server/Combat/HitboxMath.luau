--[[
	Hitbox geometry, done with plain math instead of physics queries.

	A punch's hitbox is a box in front of the attacker, seen from above:
	`Range` studs forward and `HalfWidth` studs to each side. Every fighter
	is a vertical cylinder of radius TargetRadius. A punch hits when that
	cylinder overlaps the box (box grown by the radius, center tested).

	Why not spatial queries (GetPartBoundsInBox)? They test the current
	physics state, but lag compensation needs to test where the target
	*was* a moment ago, which only exists in our position history. Plain
	math also costs almost nothing and is deterministic, so it's
	unit-tested in tests/specs/HitboxMath.spec.luau.
]]

local HitboxMath = {}

-- The CFrame with pitch and roll removed (characters can tilt slightly).
function HitboxMath.Flatten(cframe: CFrame): CFrame
	local look = cframe.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-4 then
		return CFrame.new(cframe.Position)
	end
	return CFrame.lookAt(cframe.Position, cframe.Position + flat.Unit)
end

--[[
	Returns whether `targetPosition` is inside the punch hitbox, and how far
	in front of the attacker it is (used to pick the closest target).
]]
function HitboxMath.Test(
	attackerCFrame: CFrame,
	targetPosition: Vector3,
	range: number,
	halfWidth: number,
	targetRadius: number,
	maxVertical: number
): (boolean, number)
	local relative = HitboxMath.Flatten(attackerCFrame):PointToObjectSpace(targetPosition)
	local forward = -relative.Z
	if forward <= 0 then
		return false, forward
	end
	if forward > range + targetRadius then
		return false, forward
	end
	if math.abs(relative.X) > halfWidth + targetRadius then
		return false, forward
	end
	if math.abs(relative.Y) > maxVertical then
		return false, forward
	end
	return true, forward
end

-- Whether a fighter at `defenderCFrame` is facing `attackerPosition` within
-- an arc of `arcDegrees` (used for blocks: no blocking punches from behind).
function HitboxMath.IsFacing(defenderCFrame: CFrame, attackerPosition: Vector3, arcDegrees: number): boolean
	local look = defenderCFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	local toAttacker = attackerPosition - defenderCFrame.Position
	local flatTo = Vector3.new(toAttacker.X, 0, toAttacker.Z)
	if flatLook.Magnitude < 1e-4 or flatTo.Magnitude < 1e-4 then
		return true
	end
	local cosine = flatLook.Unit:Dot(flatTo.Unit)
	return cosine >= math.cos(math.rad(arcDegrees / 2))
end

-- Where to show the impact: on the target's side facing the attacker, at
-- head or body height.
function HitboxMath.ImpactPosition(
	attackerPosition: Vector3,
	targetPosition: Vector3,
	height: number,
	targetRadius: number
): Vector3
	local toAttacker = attackerPosition - targetPosition
	local flat = Vector3.new(toAttacker.X, 0, toAttacker.Z)
	local offset = if flat.Magnitude > 1e-4 then flat.Unit * targetRadius * 0.8 else Vector3.zero
	return targetPosition + Vector3.new(0, height, 0) + offset
end

return HitboxMath
