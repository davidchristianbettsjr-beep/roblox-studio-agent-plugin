--[[
	TouchControlsController: on-screen fight buttons for phones and tablets
	(layout in Config/Controls.Touch). Shown only on touch devices, only in
	a combat zone, and only while touch is the input you're using, so a
	tablet with a keyboard attached doesn't get buttons over the action.

	Buttons react on InputBegan/InputEnded rather than Activated so that
	holds (Block, Body) and multi-touch (move with the thumbstick while
	punching) work.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ControlsConfig = require(Shared.Config.Controls)
local UIConfig = require(Shared.Config.UI)
local Trove = require(Shared.Util.Trove)

local ClientRoot = script.Parent.Parent
local Create = require(ClientRoot.UI.Create)
local InputController = require(script.Parent.InputController)

local LocalPlayer = Players.LocalPlayer

local TouchControlsController = {}

local gui: ScreenGui? = nil
local buttons: { [string]: TextButton } = {}
local characterTrove = Trove.new()

local function shouldShow(): boolean
	local character = LocalPlayer.Character
	return UserInputService.TouchEnabled
		and InputController:GetInputKind() == "Touch"
		and character ~= nil
		and character:GetAttribute("InCombatZone") == true
end

local function refreshVisible()
	if gui then
		gui.Enabled = shouldShow()
	end
end

local function build()
	local palette = UIConfig.Palettes[UIConfig.DefaultPalette]
	local touch = ControlsConfig.Touch
	local screen = Create("ScreenGui", {
		Name = "BoxingTouchControls",
		ResetOnSpawn = false,
		Enabled = false,
		Parent = LocalPlayer:WaitForChild("PlayerGui"),
	})
	local container = Create("Frame", {
		Name = "Buttons",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = screen,
	}, {
		Create("UIScale", { Name = "Scale", Scale = 1 }),
	})

	for _, spec in touch.Buttons do
		local hold = ControlsConfig.HoldActions[spec.Action] == true
		local button = Create("TextButton", {
			Name = spec.Action,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, spec.Offset[1], 1, spec.Offset[2]),
			Size = UDim2.fromOffset(touch.ButtonSize, touch.ButtonSize),
			BackgroundColor3 = palette.Background,
			BackgroundTransparency = 0.35,
			AutoButtonColor = false,
			Font = UIConfig.Font,
			Text = spec.Label,
			TextColor3 = palette.Text,
			TextSize = 14,
			Parent = container,
		}, {
			Create("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
			Create("UIStroke", {
				Color = if hold then palette.Stamina else palette.Accent,
				Thickness = 2,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		buttons[spec.Action] = button

		local activeInput: InputObject? = nil
		button.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch and activeInput == nil then
				activeInput = input
				button.BackgroundTransparency = 0.05
				InputController:Press(spec.Action, true)
				if not hold then
					-- Taps release immediately; the action already fired.
					InputController:Press(spec.Action, false)
				end
			end
		end)
		button.InputEnded:Connect(function(input)
			if input == activeInput then
				activeInput = nil
				button.BackgroundTransparency = 0.35
				if hold then
					InputController:Press(spec.Action, false)
				end
			end
		end)
	end

	local function rescale()
		local camera = workspace.CurrentCamera
		local scale = container:FindFirstChild("Scale") :: UIScale
		if camera and camera.ViewportSize.Y < 500 then
			scale.Scale = touch.SmallScreenScale
		else
			scale.Scale = 1
		end
	end
	rescale()
	if workspace.CurrentCamera then
		workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
	end

	gui = screen
end

function TouchControlsController:Start()
	if not UserInputService.TouchEnabled then
		return
	end
	build()
	InputController.InputKindChanged:Connect(refreshVisible)
	local function bind(character: Model)
		characterTrove:Clean()
		characterTrove:Add(character:GetAttributeChangedSignal("InCombatZone"):Connect(refreshVisible))
		refreshVisible()
	end
	LocalPlayer.CharacterAdded:Connect(bind)
	if LocalPlayer.Character then
		bind(LocalPlayer.Character)
	end
end

return TouchControlsController
