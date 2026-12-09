--[[
	Hit effects, camera shake, damage numbers and sounds. Purely cosmetic:
	all of this runs on the client after the server has decided what
	happened.
]]

local Feedback = {}

-- Camera shake strength (degrees of jitter) by event. Players can scale
-- shake down in Settings (saved per player).
Feedback.CameraShake = {
	LandHit = 0.25,
	LandCounter = 0.6,
	TakeHit = 0.9,
	TakeBlocked = 0.35,
	Knockdown = 2.2,
	DecayPerSecond = 7, -- higher stops shaking sooner
}

Feedback.DamageNumbers = {
	Lifetime = 0.8,
	RiseStuds = 2.5,
	CounterScale = 1.35, -- counter hits show bigger numbers
}

-- Spark size in studs and color per outcome.
Feedback.HitSpark = {
	Lifetime = 0.18,
	MaxActive = 24,
	Hit = { Size = 1.1, Color = Color3.fromRGB(255, 240, 200) },
	Counter = { Size = 1.8, Color = Color3.fromRGB(255, 190, 60) },
	Blocked = { Size = 0.9, Color = Color3.fromRGB(140, 200, 255) },
	BodyThroughBlock = { Size = 1, Color = Color3.fromRGB(255, 200, 150) },
}

-- Sound ids ("rbxassetid://...") for each event. Empty means silent.
-- Every sound must be licensed for commercial use: see docs/ASSET_PIPELINE.md.
Feedback.Sounds = {
	Whoosh = "",
	HitLight = "",
	HitHeavy = "",
	Block = "",
	Slip = "",
	Knockdown = "",
	CountTick = "",
	KO = "",
}

Feedback.SoundVolume = 0.6

-- Words that pop up over fighters.
Feedback.Callouts = {
	Evaded = "SLIPPED!",
	Counter = "COUNTER!",
	GuardBreak = "GUARD BROKEN!",
	Knockdown = "KNOCKDOWN!",
	KO = "K.O.!",
}

return Feedback
