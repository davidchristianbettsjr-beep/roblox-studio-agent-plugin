local DummyBrain = world.Require("ServerScriptService.Server.Npc.DummyBrain")
local DummyConfig = world.Require("ReplicatedStorage.Shared.Config.TrainingDummy")
local PoseMath = world.Require("StarterPlayer.StarterPlayerScripts.Client.Animation.PoseMath")
local Signal = world.Require("ReplicatedStorage.Shared.Util.Signal")
local Trove = world.Require("ReplicatedStorage.Shared.Util.Trove")

local function never()
	return 0
end

describe("DummyBrain", function()
	local function observe(overrides)
		local observation = { Mode = "Passive", State = "Idle", BlockHeld = false, Now = 10, Dt = 0.1 }
		for key, value in overrides do
			observation[key] = value
		end
		return observation
	end

	it("does nothing in passive mode", function()
		local actions = DummyBrain.Decide(observe({}), DummyBrain.NewMemory(), DummyConfig, never)
		expect(#actions).toBe(0)
	end)

	it("raises its guard in guard mode and drops it when switched back", function()
		local memory = DummyBrain.NewMemory()
		local actions = DummyBrain.Decide(observe({ Mode = "Guard" }), memory, DummyConfig, never)
		expect(actions[1]).toEqual({ Type = "Block", Held = true })
		actions = DummyBrain.Decide(observe({ Mode = "Guard", BlockHeld = true }), memory, DummyConfig, never)
		expect(#actions).toBe(0)
		actions = DummyBrain.Decide(observe({ BlockHeld = true }), memory, DummyConfig, never)
		expect(actions[1]).toEqual({ Type = "Block", Held = false })
	end)

	it("counters a nearby player at intervals", function()
		local memory = DummyBrain.NewMemory()
		local near = DummyConfig.Counter.Range - 1
		local actions =
			DummyBrain.Decide(observe({ Mode = "Counter", TargetDistance = near }), memory, DummyConfig, never)
		expect(actions[1].Type).toBe("Punch")
		expect(actions[1].Move).toBe(DummyConfig.Counter.Move)
		actions = DummyBrain.Decide(
			observe({ Mode = "Counter", TargetDistance = near, Now = 10.1 }),
			memory,
			DummyConfig,
			never
		)
		expect(#actions).toBe(0)
		local later = 10 + DummyConfig.Counter.Interval + 0.01
		actions = DummyBrain.Decide(
			observe({ Mode = "Counter", TargetDistance = near, Now = later }),
			memory,
			DummyConfig,
			never
		)
		expect(#actions).toBe(1)
	end)

	it("doesn't counter players out of range", function()
		local far = DummyConfig.Counter.Range + 1
		local actions = DummyBrain.Decide(
			observe({ Mode = "Counter", TargetDistance = far }),
			DummyBrain.NewMemory(),
			DummyConfig,
			never
		)
		expect(#actions).toBe(0)
	end)

	it("mashes at its configured rate when knocked down", function()
		local memory = DummyBrain.NewMemory()
		local presses = 0
		for _ = 1, 20 do
			local actions = DummyBrain.Decide(observe({ State = "KnockedDown", Dt = 0.05 }), memory, DummyConfig, never)
			presses += #actions
		end
		-- One second of frames: the configured presses per second, give or take rounding.
		expect(presses).toBeNear(DummyConfig.MashPressesPerSecond, 1)
	end)
end)

describe("PoseMath", function()
	it("turns an empty spec into the identity", function()
		local cframe = PoseMath.JointCFrame({})
		expect(cframe.Position.Magnitude).toBeNear(0)
		expect(cframe.LookVector.Z).toBeNear(-1)
	end)

	it("applies offsets and rotations", function()
		local cframe = PoseMath.JointCFrame({ Offset = { 1, 2, 3 }, Turn = 90 })
		expect(cframe.Position.X).toBeNear(1)
		expect(cframe.Position.Z).toBeNear(3)
		expect(cframe.LookVector.X).toBeNear(-1)
	end)

	it("mirrors left and right", function()
		local pose = { LeftShoulder = { Turn = 30, Raise = 10 }, Waist = { Tilt = 5, Offset = { 1, 0, 0 } } }
		local mirrored = PoseMath.Mirror(pose)
		expect(mirrored.RightShoulder.Turn).toBe(-30)
		expect(mirrored.RightShoulder.Raise).toBe(10)
		expect(mirrored.LeftShoulder).toBe(nil)
		expect(mirrored.Waist.Tilt).toBe(-5)
		expect(mirrored.Waist.Offset[1]).toBe(-1)
		-- The original isn't changed.
		expect(pose.LeftShoulder.Turn).toBe(30)
	end)

	it("adjusts a punch into a body shot without changing the original", function()
		local pose = { RightShoulder = { Raise = 80 } }
		local body = PoseMath.WithBody(pose, "RightShoulder", { ShoulderRaise = -25, WaistRaise = -15, Drop = 0.7 })
		expect(body.RightShoulder.Raise).toBe(55)
		expect(body.Waist.Raise).toBe(-15)
		expect(body.Root.Offset[2]).toBeNear(-0.7)
		expect(pose.RightShoulder.Raise).toBe(80)
	end)

	it("snaps in, holds and eases out", function()
		local windup, hold, recover = 0.2, 0.1, 0.3
		expect((PoseMath.Envelope(-1, windup, hold, recover))).toBe(0)
		expect((PoseMath.Envelope(0.1, windup, hold, recover))).toBeNear(0.25)
		expect((PoseMath.Envelope(0.25, windup, hold, recover))).toBe(1)
		local easing = PoseMath.Envelope(0.45, windup, hold, recover)
		expect(easing).toBeNear(0.5)
		local weight, finished = PoseMath.Envelope(0.7, windup, hold, recover)
		expect(weight).toBe(0)
		expect(finished).toBe(true)
	end)
end)

describe("Signal and Trove", function()
	it("fires connected handlers until disconnected", function()
		local signal = Signal.new()
		local received = {}
		local connection = signal:Connect(function(value)
			table.insert(received, value)
		end)
		signal:Fire(1)
		connection:Disconnect()
		signal:Fire(2)
		expect(received).toEqual({ 1 })
		expect(connection.Connected).toBe(false)
	end)

	it("runs Once handlers a single time", function()
		local signal = Signal.new()
		local count = 0
		signal:Once(function()
			count += 1
		end)
		signal:Fire()
		signal:Fire()
		expect(count).toBe(1)
	end)

	it("cleans up functions, connections and objects", function()
		local trove = Trove.new()
		local log = {}
		trove:Add(function()
			table.insert(log, "fn")
		end)
		trove:Add({
			Disconnect = function()
				table.insert(log, "disconnect")
			end,
		})
		trove:Add({
			Destroy = function()
				table.insert(log, "destroy")
			end,
		})
		trove:Clean()
		expect(#log).toBe(3)
		trove:Clean()
		expect(#log).toBe(3)
	end)
end)
