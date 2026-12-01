--!strict
--[[
	Spring
	======
	A stable damped spring used for camera sway, GUI pop animations, the
	finisher camera and the dummy's spring-back.

	It integrates with a FIXED sub-step (1/120s) which keeps it stable no
	matter the frame rate, then samples the result. Springs are advanced once
	per frame with :update(dt).

		local spring = Spring.new(0)
		spring.target = 10
		spring:update(dt)
		print(spring.position)

	Rojo: ReplicatedStorage/Shared/Spring.lua -> ModuleScript "Spring"
]]

local Spring = {}
Spring.__index = Spring

local SUB_STEP = 1 / 120

export type Spring = typeof(setmetatable(
	{} :: {
		position: number,
		velocity: number,
		target: number,
		stiffness: number,
		damping: number,
	},
	Spring
))

--[[
	Creates a spring at `initial` with optional stiffness/damping.
]]
function Spring.new(initial: number?, options: { stiffness: number?, damping: number? }?): Spring
	return setmetatable({
		position = initial or 0,
		velocity = 0,
		target = initial or 0,
		stiffness = options and options.stiffness or 90,
		damping = options and options.damping or 12,
	}, Spring)
end

--[[
	Advances the spring by dt seconds using fixed sub-steps.
]]
function Spring:update(dt: number): Spring
	-- Clamp so a long hitch can never explode the spring.
	dt = math.clamp(dt, 0, 0.1)

	local remaining = dt

	while remaining > 0 do
		local step = math.min(SUB_STEP, remaining)
		remaining -= step

		-- a = k * (target - x) - c * v
		local displacement = self.target - self.position
		local acceleration = self.stiffness * displacement - self.damping * self.velocity

		self.velocity += acceleration * step
		self.position += self.velocity * step
	end

	return self
end

--[[
	Snaps to a value with no velocity (use on respawn / teardown).
]]
function Spring:reset(value: number?): Spring
	self.position = value or self.target
	self.velocity = 0
	return self
end

--[[
	Adds velocity directly, for a jolt on impact.
]]
function Spring:impulse(velocity: number): Spring
	self.velocity += velocity
	return self
end

--[[
	True when the spring has effectively settled.
]]
function Spring:isResting(epsilon: number?): boolean
	local e = epsilon or 0.001
	return math.abs(self.target - self.position) < e and math.abs(self.velocity) < e
end

--[[
	Returns "value exists" springs preconfigured for common feels.
]]
function Spring.snappy(initial: number?): Spring
	return Spring.new(initial, { stiffness = 220, damping = 18 })
end

function Spring.bouncy(initial: number?): Spring
	return Spring.new(initial, { stiffness = 260, damping = 14 })
end

function Spring.soft(initial: number?): Spring
	return Spring.new(initial, { stiffness = 55, damping = 9 })
end

--[[
	Vector3 spring: wraps three scalar springs.
]]
export type Vector3Spring = {
	x: Spring,
	y: Spring,
	z: Spring,
	position: Vector3,
	target: Vector3,
	update: (self: Vector3Spring, dt: number) -> Vector3Spring,
	reset: (self: Vector3Spring, value: Vector3?) -> Vector3Spring,
}

local Vector3SpringImpl = {}
Vector3SpringImpl.__index = Vector3SpringImpl

function Vector3SpringImpl:update(dt: number)
	self.x:update(dt)
	self.y:update(dt)
	self.z:update(dt)

	self.position = Vector3.new(self.x.position, self.y.position, self.z.position)
	return self
end

function Vector3SpringImpl:reset(value: Vector3?)
	local v = value or self.target
	self.target = v
	self.x:reset(v.X)
	self.y:reset(v.Y)
	self.z:reset(v.Z)
	self.position = v
	return self
end

function Spring.newVector3(initial: Vector3?, options: { stiffness: number?, damping: number? }?): Vector3Spring
	local value = initial or Vector3.zero

	local spring = setmetatable({
		x = Spring.new(value.X, options),
		y = Spring.new(value.Y, options),
		z = Spring.new(value.Z, options),
		position = value,
		target = value,
	}, Vector3SpringImpl) :: any

	-- Setting .target updates the three axes.
	setmetatable(spring, {
		__index = Vector3SpringImpl,
		__newindex = function(self, key, newValue)
			if key == "target" then
				rawset(self, "target", newValue)
				rawget(self, "x").target = newValue.X
				rawget(self, "y").target = newValue.Y
				rawget(self, "z").target = newValue.Z
			else
				rawset(self, key, newValue)
			end
		end,
	})

	return spring
end

return Spring
