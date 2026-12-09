--[[
	Animation assets.

	Each entry takes an uploaded animation's id ("rbxassetid://123") and the
	time in seconds where the punch connects (ImpactTime). The game speeds
	each punch animation up or down so its impact frame matches the punch's
	Windup in Config/Combat, so you can retime punches without re-animating.

	Leave Id empty to use the built-in procedural pose instead (see
	Config/ProceduralPoses). That fallback is what Milestone 1 ships with so
	the game is playable before any animation is imported.
	docs/ASSET_PIPELINE.md explains how to author and import animations.
]]

local Animations = {}

Animations.UseProceduralFallback = true

Animations.Assets = {
	-- Looping stance poses
	Guard = { Id = "", Looped = true },
	Block = { Id = "", Looped = true },

	-- Punches (head and body versions)
	Jab = { Id = "", ImpactTime = 0.12 },
	Cross = { Id = "", ImpactTime = 0.2 },
	Hook = { Id = "", ImpactTime = 0.25 },
	Uppercut = { Id = "", ImpactTime = 0.3 },
	JabBody = { Id = "", ImpactTime = 0.12 },
	CrossBody = { Id = "", ImpactTime = 0.2 },
	HookBody = { Id = "", ImpactTime = 0.25 },
	UppercutBody = { Id = "", ImpactTime = 0.3 },

	-- Defense
	SlipLeft = { Id = "" },
	SlipRight = { Id = "" },
	SlipBack = { Id = "" },
	Duck = { Id = "" },

	-- Reactions
	HitHead = { Id = "" },
	HitBody = { Id = "" },
	KnockedDown = { Id = "", Looped = true },
	GetUp = { Id = "" },
}

-- Fade times for asset animations, in seconds.
Animations.FadeIn = 0.05
Animations.FadeOut = 0.12

return Animations
