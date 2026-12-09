--[[
	FeedbackController: makes the server's verdicts visible and audible.

	Listens to CombatFx (sent only to players near the action) and plays:
	other fighters' punches and slips, hit sparks, damage numbers,
	callouts ("SLIPPED!", "COUNTER!", "KNOCKDOWN!"), sounds, camera shake
	when you land or take a hit, hit reactions, and your combo counter.

	Effects are local, short-lived and capped, so a busy fight can't pile
	up parts. Players can turn damage numbers off and scale camera shake in
	their saved Settings.
]]

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FeedbackConfig = require(Shared.Config.Feedback)
local UIConfig = require(Shared.Config.UI)
local Remotes = require(Shared.Net.Remotes)

local ClientRoot = script.Parent.Parent
local Create = require(ClientRoot.UI.Create)
local AnimationController = require(script.Parent.AnimationController)
local DataController = require(script.Parent.DataController)
local HudController = require(script.Parent.HudController)

local LocalPlayer = Players.LocalPlayer

local FeedbackController = {}

local activeSparks = 0
local shakeTrauma = 0
local effectsFolder: Folder? = nil

local function getFolder(): Folder
	if effectsFolder and effectsFolder.Parent then
		return effectsFolder
	end
	local folder = Instance.new("Folder")
	folder.Name = "LocalCombatEffects"
	folder.Parent = workspace
	effectsFolder = folder
	return folder
end

local function isLocal(model: Instance?): boolean
	return model ~= nil and model == LocalPlayer.Character
end

local function headOf(model: Model?): Vector3?
	if model == nil then
		return nil
	end
	local head = model:FindFirstChild("Head") :: BasePart?
	if head then
		return head.Position + Vector3.new(0, 1.5, 0)
	end
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	return if root then root.Position + Vector3.new(0, 3, 0) else nil
end

local function shake(amount: number)
	local scale = DataController:Get({ "Settings", "CameraShake" })
	if type(scale) ~= "number" then
		scale = 1
	end
	shakeTrauma = math.min(math.max(shakeTrauma, amount * scale), 5)
end

local function playSound(key: string, position: Vector3?)
	local id = FeedbackConfig.Sounds[key]
	if id == nil or id == "" then
		return
	end
	local attachment = Instance.new("Attachment")
	attachment.WorldPosition = position or Vector3.zero
	attachment.Parent = workspace.Terrain
	local sound = Instance.new("Sound")
	sound.SoundId = id
	sound.Volume = FeedbackConfig.SoundVolume
	sound.Parent = attachment
	sound:Play()
	Debris:AddItem(attachment, 4)
end

local function spark(position: Vector3, style: { Size: number, Color: Color3 })
	if activeSparks >= FeedbackConfig.HitSpark.MaxActive then
		return
	end
	activeSparks += 1
	local part = Create("Part", {
		Name = "HitSpark",
		Shape = Enum.PartType.Ball,
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
		Color = style.Color,
		Size = Vector3.one * style.Size * 0.4,
		Position = position,
		Parent = getFolder(),
	})
	local tween = TweenService:Create(part, TweenInfo.new(FeedbackConfig.HitSpark.Lifetime), {
		Size = Vector3.one * style.Size,
		Transparency = 1,
	})
	tween.Completed:Connect(function()
		part:Destroy()
		activeSparks -= 1
	end)
	tween:Play()
end

-- Floating text (damage numbers and callouts) at a world position.
local function floatText(position: Vector3, text: string, color: Color3, scale: number)
	local config = FeedbackConfig.DamageNumbers
	local attachment = Instance.new("Attachment")
	attachment.WorldPosition = position
	attachment.Parent = workspace.Terrain
	local textLabel = Create("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = UIConfig.Font,
		Text = text,
		TextColor3 = color,
		TextStrokeTransparency = 0.2,
		TextScaled = true,
	})
	local billboard = Create("BillboardGui", {
		Size = UDim2.fromOffset(math.floor(140 * scale), math.floor(36 * scale)),
		AlwaysOnTop = true,
		LightInfluence = 0,
		Adornee = attachment,
		Parent = attachment,
	}, { textLabel })
	local info = TweenInfo.new(config.Lifetime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(billboard, info, { StudsOffsetWorldSpace = Vector3.new(0, config.RiseStuds, 0) }):Play()
	TweenService:Create(textLabel, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(attachment, config.Lifetime + 0.1)
end

local function damageNumber(position: Vector3, damage: number, counter: boolean, color: Color3)
	if DataController:Get({ "Settings", "DamageNumbers" }) == false then
		return
	end
	local scale = if counter then FeedbackConfig.DamageNumbers.CounterScale else 1
	local text = if damage >= 10 then tostring(math.floor(damage + 0.5)) else string.format("%.1f", damage)
	floatText(position, text, color, scale)
end

local function onHit(fx)
	local attacker, target = fx.a, fx.t
	local position: Vector3? = fx.p
	if typeof(position) ~= "Vector3" then
		return
	end
	local outcome = fx.o
	local styles = FeedbackConfig.HitSpark
	local style = if fx.c
		then styles.Counter
		elseif outcome == "Blocked" then styles.Blocked
		elseif outcome == "BodyThroughBlock" then styles.BodyThroughBlock
		else styles.Hit
	spark(position, style)

	if outcome == "Blocked" then
		playSound("Block", position)
	else
		playSound(if fx.c or (fx.d or 0) >= 10 then "HitHeavy" else "HitLight", position)
	end
	damageNumber(position, fx.d or 0, fx.c == true, if outcome == "Blocked" then styles.Blocked.Color else style.Color)

	if fx.c then
		local head = headOf(target)
		if head then
			floatText(head + Vector3.new(0, 1, 0), FeedbackConfig.Callouts.Counter, styles.Counter.Color, 1.2)
		end
	end

	local shakes = FeedbackConfig.CameraShake
	if isLocal(attacker) then
		shake(if fx.c then shakes.LandCounter else shakes.LandHit)
		if type(fx.k) == "number" then
			HudController:ShowCombo(fx.k)
		end
	elseif isLocal(target) then
		shake(if outcome == "Blocked" then shakes.TakeBlocked else shakes.TakeHit)
	end

	if outcome == "Hit" and typeof(target) == "Instance" and target:IsA("Model") then
		AnimationController:PlayReaction(target, fx.b == true)
	end
end

local function callout(model: Instance?, key: string, color: Color3)
	if typeof(model) ~= "Instance" or not model:IsA("Model") then
		return
	end
	local head = headOf(model)
	if head then
		floatText(head + Vector3.new(0, 1, 0), FeedbackConfig.Callouts[key], color, 1.4)
	end
end

local function onFx(fx)
	if type(fx) ~= "table" then
		return
	end
	local kind = fx.e
	local palette = UIConfig.Palettes.Default
	if kind == "Move" then
		local model = fx.a
		if typeof(model) == "Instance" and model:IsA("Model") and type(fx.m) == "string" then
			AnimationController:PlayMove(model, fx.m, fx.b == true, fx.w or 0.2)
			local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
			playSound("Whoosh", root and root.Position)
		end
	elseif kind == "Slip" then
		local model = fx.a
		if typeof(model) == "Instance" and model:IsA("Model") and type(fx.d) == "string" then
			AnimationController:PlaySlip(model, fx.d)
		end
	elseif kind == "Hit" then
		onHit(fx)
	elseif kind == "Evade" then
		callout(fx.t, "Evaded", palette.Stamina)
		playSound("Slip", headOf(fx.t))
	elseif kind == "GuardBreak" then
		callout(fx.t, "GuardBreak", palette.Warning)
	elseif kind == "Knockdown" then
		callout(fx.t, "Knockdown", palette.Accent)
		playSound("Knockdown", headOf(fx.t))
		if isLocal(fx.t) or isLocal(fx.a) then
			shake(FeedbackConfig.CameraShake.Knockdown)
		end
	elseif kind == "Count" then
		playSound("CountTick", headOf(fx.t))
	elseif kind == "KO" then
		callout(fx.t, "KO", palette.Warning)
		playSound("KO", headOf(fx.t))
	end
end

local function applyShake(dt: number)
	if shakeTrauma <= 0.001 then
		shakeTrauma = 0
		return
	end
	local camera = workspace.CurrentCamera
	if camera then
		local amount = math.rad(shakeTrauma)
		camera.CFrame *= CFrame.Angles(
			(math.random() - 0.5) * amount,
			(math.random() - 0.5) * amount,
			(math.random() - 0.5) * amount * 0.5
		)
	end
	shakeTrauma *= math.exp(-FeedbackConfig.CameraShake.DecayPerSecond * dt)
end

function FeedbackController:Start()
	Remotes.Get("CombatFx").OnClientEvent:Connect(onFx)
	RunService:BindToRenderStep("BoxingCameraShake", Enum.RenderPriority.Camera.Value + 1, applyShake)
end

return FeedbackController
