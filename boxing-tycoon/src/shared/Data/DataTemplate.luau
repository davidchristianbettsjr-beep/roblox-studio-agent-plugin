--[[
	The shape of a brand-new player's saved data.

	Adding a field here is enough for it to appear for existing players too:
	DataUtil.Reconcile fills in anything missing when data loads. Renaming,
	moving or changing the meaning of a field needs a migration instead
	(server/Data/Migrations), and a bump of the schema version there.

	Later milestones add attributes, inventory, gym plot, ranked stats and
	challenges here.
]]

return {
	Cash = 0,
	XP = 0,
	Level = 1,

	Stats = {
		PunchesThrown = 0,
		PunchesLanded = 0,
		BodyShotsLanded = 0,
		KnockdownsScored = 0,
		TimesKnockedDown = 0,
		PlaySeconds = 0,
	},

	Settings = {
		CameraShake = 1, -- 0..1
		DamageNumbers = true,
		Palette = "Default",
		AutoLockOn = true,
	},

	FirstJoinTime = 0, -- os.time() of the first session
	LastJoinTime = 0,
	SessionCount = 0,
}
