--[[
	HUD look. The default palette is Okabe-Ito, which stays distinguishable
	for the common kinds of color blindness. Every bar is also labeled, so
	nothing relies on color alone. The settings screen (Milestone 6) lets
	players switch palettes.
]]

local UI = {}

UI.Palettes = {
	Default = {
		Health = Color3.fromRGB(213, 94, 0), -- vermillion
		Stamina = Color3.fromRGB(86, 180, 233), -- sky blue
		Knockdown = Color3.fromRGB(240, 228, 66), -- yellow
		Background = Color3.fromRGB(20, 22, 28),
		Text = Color3.fromRGB(245, 245, 245),
		Accent = Color3.fromRGB(230, 159, 0), -- orange
		Warning = Color3.fromRGB(204, 121, 167), -- reddish purple
	},
	HighContrast = {
		Health = Color3.fromRGB(255, 255, 255),
		Stamina = Color3.fromRGB(0, 200, 255),
		Knockdown = Color3.fromRGB(255, 255, 0),
		Background = Color3.fromRGB(0, 0, 0),
		Text = Color3.fromRGB(255, 255, 255),
		Accent = Color3.fromRGB(255, 200, 0),
		Warning = Color3.fromRGB(255, 90, 90),
	},
}

UI.DefaultPalette = "Default"

UI.Hud = {
	BarWidth = 260, -- pixels
	BarHeight = 18,
	LowStaminaFraction = 0.25, -- stamina bar pulses below this
	ToastSeconds = 1.6,
	ComboMinimumToShow = 2,
}

UI.Nameplate = {
	MaxDistance = 60, -- studs
	Width = 140, -- pixels
}

UI.Font = Enum.Font.GothamBold

return UI
