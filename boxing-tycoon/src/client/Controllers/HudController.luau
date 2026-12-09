--[[
	HudController: the fight HUD, built in code from Config/UI.

	  top-left      HP, stamina (STA) and knockdown meter (KD) bars, each
	                labeled, plus who you're locked onto
	  center        get-up count and mash prompt while you're down; K.O.
	  top-center    short messages ("Too tired!", server notices)
	  right         combo counter
	  bottom        control hints for your current input (keyboard,
	                gamepad or touch) and your lifetime punch stats, which
	                are saved data, so they're how you check saving works

	The fight panel only shows inside a combat zone. Everything reads
	replicated attributes on your character; nothing here affects gameplay.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CombatConfig = require(Shared.Config.Combat)
local ControlsConfig = require(Shared.Config.Controls)
local Remotes = require(Shared.Net.Remotes)
local UIConfig = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local ClientRoot = script.Parent.Parent
local Create = require(ClientRoot.UI.Create)
local DataController = require(script.Parent.DataController)
local InputController = require(script.Parent.InputController)
local LockOnController = require(script.Parent.LockOnController)

local LocalPlayer = Players.LocalPlayer

local HudController = {}

local palette = UIConfig.Palettes[UIConfig.DefaultPalette]
local hud = UIConfig.Hud
local refs: { [string]: any } = {}
local characterTrove = Trove.new()
local toastToken = 0
local comboToken = 0

local PRETTY_INPUT = {
	MouseButton1 = "LMB",
	MouseButton2 = "RMB",
	MouseButton3 = "MMB",
	LeftShift = "Shift",
	Space = "Space",
}

local function pretty(name: string): string
	if PRETTY_INPUT[name] then
		return PRETTY_INPUT[name]
	end
	if name:sub(1, 6) == "Button" then
		return name:sub(7)
	end
	return name
end

local function hintText(kind: string): string
	if kind == "Touch" then
		return "Tap punches  ·  hold BODY + punch for body shots  ·  hold BLOCK  ·  SLIP + stick direction"
	end
	local scheme = if kind == "Gamepad" then ControlsConfig.Gamepad else ControlsConfig.Keyboard
	local parts = {}
	for _, action in ControlsConfig.Actions do
		local first = scheme[action] and scheme[action][1]
		if first then
			local label = action
			if action == "Body" then
				label = "+punch: Body"
			elseif action == "Slip" then
				label = "Slip (+move dir)"
			end
			table.insert(parts, `{pretty(first)} {label}`)
		end
	end
	return table.concat(parts, "  ·  ")
end

local function label(props: { [string]: any }): TextLabel
	local defaults = {
		BackgroundTransparency = 1,
		Font = UIConfig.Font,
		TextColor3 = palette.Text,
		TextStrokeTransparency = 0.5,
		TextScaled = false,
		TextSize = 16,
	}
	for key, value in props do
		defaults[key] = value
	end
	return Create("TextLabel", defaults)
end

local function makeBar(name: string, text: string, color: Color3, height: number, order: number)
	local fill = Create("Frame", {
		Name = "Fill",
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
	}, {
		Create("UICorner", { CornerRadius = UDim.new(0, 4) }),
	})
	local caption = label({
		Name = "Caption",
		Text = text,
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromOffset(6, 0),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextSize = math.max(11, height - 4),
		ZIndex = 2,
	})
	local bar = Create("Frame", {
		Name = name,
		LayoutOrder = order,
		BackgroundColor3 = palette.Background,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(hud.BarWidth, height),
	}, {
		Create("UICorner", { CornerRadius = UDim.new(0, 4) }),
		Create("UIStroke", { Color = palette.Text, Transparency = 0.7, Thickness = 1 }),
		fill,
		caption,
	})
	return bar, fill, caption
end

local function setFill(fill: Frame, fraction: number)
	local clamped = math.clamp(fraction, 0, 1)
	TweenService:Create(fill, TweenInfo.new(0.12), { Size = UDim2.fromScale(clamped, 1) }):Play()
end

local function build()
	local gui = Create("ScreenGui", {
		Name = "BoxingHud",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = LocalPlayer:WaitForChild("PlayerGui"),
	})
	refs.Gui = gui

	local healthBar, healthFill, healthCaption = makeBar("Health", "HP", palette.Health, hud.BarHeight, 1)
	local staminaBar, staminaFill, staminaCaption = makeBar("Stamina", "STA", palette.Stamina, hud.BarHeight, 2)
	local knockdownBar, knockdownFill, knockdownCaption = makeBar("Knockdown", "KD", palette.Knockdown, 12, 3)
	refs.HealthFill, refs.HealthCaption = healthFill, healthCaption
	refs.StaminaBar, refs.StaminaFill, refs.StaminaCaption = staminaBar, staminaFill, staminaCaption
	refs.KnockdownFill, refs.KnockdownCaption = knockdownFill, knockdownCaption
	refs.LockLabel = label({
		Name = "Lock",
		LayoutOrder = 4,
		Size = UDim2.fromOffset(hud.BarWidth, 18),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
	})

	refs.FightPanel = Create("Frame", {
		Name = "FightPanel",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.fromOffset(hud.BarWidth, 90),
		Visible = false,
		Parent = gui,
	}, {
		Create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }),
		healthBar,
		staminaBar,
		knockdownBar,
		refs.LockLabel,
	})

	-- Get-up overlay.
	local mashFill = Create("Frame", {
		Name = "Fill",
		BackgroundColor3 = palette.Accent,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
	})
	refs.MashFill = mashFill
	refs.CountLabel = label({ Name = "Count", Text = "", TextSize = 72, Size = UDim2.new(1, 0, 0, 80) })
	refs.MashLabel = label({
		Name = "Prompt",
		Text = "MASH PUNCH TO GET UP!",
		TextSize = 24,
		TextColor3 = palette.Accent,
		Position = UDim2.fromOffset(0, 84),
		Size = UDim2.new(1, 0, 0, 30),
	})
	refs.DownOverlay = Create("Frame", {
		Name = "DownOverlay",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.4),
		Size = UDim2.fromOffset(360, 150),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = gui,
	}, {
		refs.CountLabel,
		refs.MashLabel,
		Create("Frame", {
			Name = "Progress",
			Position = UDim2.fromOffset(30, 122),
			Size = UDim2.new(1, -60, 0, 14),
			BackgroundColor3 = palette.Background,
			BackgroundTransparency = 0.2,
			BorderSizePixel = 0,
		}, {
			Create("UICorner", { CornerRadius = UDim.new(0, 6) }),
			mashFill,
		}),
	})

	refs.KOLabel = label({
		Name = "KO",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.4),
		Size = UDim2.fromOffset(400, 100),
		Text = "K.O.",
		TextSize = 96,
		TextColor3 = palette.Warning,
		Visible = false,
		Parent = gui,
	})

	refs.Toast = label({
		Name = "Toast",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 70),
		Size = UDim2.fromOffset(600, 30),
		TextSize = 22,
		Text = "",
		Visible = false,
		Parent = gui,
	})

	refs.Combo = label({
		Name = "Combo",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -40, 0.42, 0),
		Size = UDim2.fromOffset(260, 50),
		TextSize = 34,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = palette.Accent,
		Text = "",
		Visible = false,
		Parent = gui,
	})

	refs.Hints = label({
		Name = "Hints",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.new(1, -40, 0, 20),
		TextSize = 14,
		TextTransparency = 0.15,
		Text = "",
		Visible = false,
		Parent = gui,
	})

	refs.Stats = label({
		Name = "LifetimeStats",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -32),
		Size = UDim2.fromOffset(320, 18),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
		Parent = gui,
	})
end

local function refreshStats()
	local landed = DataController:Get({ "Stats", "PunchesLanded" }) or 0
	local thrown = DataController:Get({ "Stats", "PunchesThrown" }) or 0
	local knockdowns = DataController:Get({ "Stats", "KnockdownsScored" }) or 0
	refs.Stats.Text = `Lifetime: {landed} landed / {thrown} thrown · {knockdowns} knockdowns`
end

local function refreshHints()
	refs.Hints.Text = hintText(InputController:GetInputKind())
end

local function refreshFromCharacter(character: Model)
	local inZone = character:GetAttribute("InCombatZone") == true
	refs.FightPanel.Visible = inZone
	refs.Hints.Visible = inZone

	local health = character:GetAttribute("Health") or 0
	local maxHealth = character:GetAttribute("MaxHealth") or CombatConfig.BaseStats.MaxHealth
	local stamina = character:GetAttribute("Stamina") or 0
	local maxStamina = character:GetAttribute("MaxStamina") or CombatConfig.BaseStats.MaxStamina
	local knockdown = character:GetAttribute("KnockdownMeter") or 0

	setFill(refs.HealthFill, health / maxHealth)
	refs.HealthCaption.Text = `HP {math.floor(health)}/{math.floor(maxHealth)}`
	setFill(refs.StaminaFill, stamina / maxStamina)
	refs.StaminaCaption.Text = `STA {math.floor(stamina)}`
	local low = stamina / maxStamina < hud.LowStaminaFraction
	refs.StaminaCaption.TextColor3 = if low then palette.Warning else palette.Text
	setFill(refs.KnockdownFill, knockdown / CombatConfig.Knockdown.Threshold)
	refs.KnockdownCaption.Text = "KD"

	local state = character:GetAttribute("CombatState")
	local down = state == "KnockedDown"
	refs.DownOverlay.Visible = down
	refs.KOLabel.Visible = state == "KO"
	if down then
		local count = character:GetAttribute("DownCount") or 0
		refs.CountLabel.Text = if count > 0 then tostring(count) else ""
		setFill(refs.MashFill, character:GetAttribute("GetUpProgress") or 0)
	end
end

local function bindCharacter(character: Model)
	characterTrove:Clean()
	for _, name in
		{
			"InCombatZone",
			"Health",
			"MaxHealth",
			"Stamina",
			"MaxStamina",
			"KnockdownMeter",
			"CombatState",
			"DownCount",
			"GetUpProgress",
		}
	do
		characterTrove:Add(character:GetAttributeChangedSignal(name):Connect(function()
			refreshFromCharacter(character)
		end))
	end
	refreshFromCharacter(character)
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

function HudController:Toast(text: string, kind: string?)
	toastToken += 1
	local token = toastToken
	local toast = refs.Toast
	toast.Text = text
	toast.TextColor3 = if kind == "Warning" then palette.Warning else palette.Text
	toast.Visible = true
	task.delay(hud.ToastSeconds, function()
		if toastToken == token then
			toast.Visible = false
		end
	end)
end

function HudController:ShowCombo(count: number)
	if count < hud.ComboMinimumToShow then
		return
	end
	comboToken += 1
	local token = comboToken
	refs.Combo.Text = `{count} HIT COMBO`
	refs.Combo.Visible = true
	task.delay(CombatConfig.Combo.Window + 0.4, function()
		if comboToken == token then
			refs.Combo.Visible = false
		end
	end)
end

-- A little bump on the mash prompt each press.
function HudController:PulseMash()
	local prompt = refs.MashLabel
	prompt.TextSize = 28
	TweenService:Create(prompt, TweenInfo.new(0.12), { TextSize = 24 }):Play()
end

function HudController:Start()
	local paletteName = DataController:Get({ "Settings", "Palette" })
	palette = UIConfig.Palettes[paletteName] or palette
	build()
	refreshStats()
	refreshHints()

	DataController.Loaded:Connect(refreshStats)
	DataController.Changed:Connect(function(path)
		if path[1] == "Stats" then
			refreshStats()
		end
	end)
	InputController.InputKindChanged:Connect(refreshHints)
	LockOnController.TargetChanged:Connect(function(target)
		refs.LockLabel.Text = if target then `Locked: {target.Name}` else ""
	end)

	Remotes.Get("Notify").OnClientEvent:Connect(function(message)
		if type(message) == "table" and type(message.Text) == "string" then
			HudController:Toast(message.Text, message.Kind)
		end
	end)

	LocalPlayer.CharacterAdded:Connect(bindCharacter)
	if LocalPlayer.Character then
		bindCharacter(LocalPlayer.Character)
	end
end

return HudController
