--[[
	InputController: turns keys, mouse buttons, gamepad buttons and touch
	buttons into game actions (Config/Controls), so the rest of the client
	only ever deals with "Jab pressed" or "Block released".

	Bindings are only active inside a combat zone, so outside the ring the
	same keys keep doing whatever they normally do in Roblox.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ControlsConfig = require(Shared.Config.Controls)
local Signal = require(Shared.Util.Signal)

local LocalPlayer = Players.LocalPlayer
local ACTION_PREFIX = "Boxing_"

local InputController = {}

-- (action: string, pressed: boolean)
InputController.Action = Signal.new()
-- ("Keyboard" | "Gamepad" | "Touch")
InputController.InputKindChanged = Signal.new()

local enabled = false
local held: { [string]: boolean } = {}
local inputKind = "Keyboard"

local function resolve(name: string): (Enum.KeyCode | Enum.UserInputType)?
	local okKey, keyCode = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	if okKey and keyCode then
		return keyCode
	end
	local okType, inputType = pcall(function()
		return (Enum.UserInputType :: any)[name]
	end)
	if okType and inputType then
		return inputType
	end
	return nil
end

local function inputsFor(action: string): { any }
	local inputs = {}
	for _, scheme in { ControlsConfig.Keyboard, ControlsConfig.Gamepad } do
		for _, name in scheme[action] or {} do
			local input = resolve(name)
			if input then
				table.insert(inputs, input)
			end
		end
	end
	return inputs
end

local function kindFor(inputType: Enum.UserInputType): string?
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif inputType.Name:sub(1, 7) == "Gamepad" then
		return "Gamepad"
	elseif
		inputType == Enum.UserInputType.Keyboard
		or inputType == Enum.UserInputType.MouseButton1
		or inputType == Enum.UserInputType.MouseMovement
	then
		return "Keyboard"
	end
	return nil
end

-- Report a press or release. Used by bindings and by on-screen touch buttons.
function InputController:Press(action: string, pressed: boolean)
	if not enabled and pressed then
		return
	end
	if (held[action] or false) == pressed then
		return
	end
	held[action] = pressed
	InputController.Action:Fire(action, pressed)
end

function InputController:IsHeld(action: string): boolean
	return held[action] == true
end

function InputController:GetInputKind(): string
	return inputKind
end

function InputController:IsEnabled(): boolean
	return enabled
end

local function onBoundAction(actionName: string, state: Enum.UserInputState, _input: InputObject)
	local action = actionName:sub(#ACTION_PREFIX + 1)
	if state == Enum.UserInputState.Begin then
		InputController:Press(action, true)
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		InputController:Press(action, false)
	end
	return Enum.ContextActionResult.Sink
end

function InputController:SetEnabled(on: boolean)
	if on == enabled then
		return
	end
	enabled = on
	for _, action in ControlsConfig.Actions do
		local name = ACTION_PREFIX .. action
		if on then
			ContextActionService:BindActionAtPriority(
				name,
				onBoundAction,
				false,
				ControlsConfig.ActionPriority,
				table.unpack(inputsFor(action))
			)
		else
			ContextActionService:UnbindAction(name)
			if held[action] then
				held[action] = false
				InputController.Action:Fire(action, false)
			end
		end
	end
end

--[[
	Slip direction from movement input, relative to where you face:
	sideways = Left/Right, backward = Back, none or forward = Duck.
]]
function InputController:GetSlipDirection(): string
	local character = LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if humanoid == nil or root == nil then
		return "Duck"
	end
	local move = humanoid.MoveDirection
	if move.Magnitude < 0.3 then
		return "Duck"
	end
	local relative = root.CFrame:VectorToObjectSpace(move)
	if math.abs(relative.X) > math.abs(relative.Z) then
		return if relative.X > 0 then "Right" else "Left"
	end
	return if relative.Z > 0 then "Back" else "Duck"
end

function InputController:Start()
	local function updateKind(inputType: Enum.UserInputType)
		local kind = kindFor(inputType)
		if kind and kind ~= inputKind then
			inputKind = kind
			InputController.InputKindChanged:Fire(kind)
		end
	end
	updateKind(UserInputService:GetLastInputType())
	UserInputService.LastInputTypeChanged:Connect(updateKind)
end

return InputController
