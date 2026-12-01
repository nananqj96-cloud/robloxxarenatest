--!strict
--[[
	Spring
	======
	A tiny, dependency-free damped spring used by the viewmodel for camera
	sway, walk bob, strafe tilt and the jelly squash/stretch.

	It integrates a spring at a *fixed* sub-step (default 1/120s) which keeps
	it stable even if the frame rate dips, then samples the result. Springs
	are driven with `:update(dt)` once per frame.

	Usage:

		local spring = Spring.new(0)          -- start value
		spring.target = 10                    -- where we want to be
		spring.stiffness = 90
		spring.damping = 12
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
	Creates a new spring.

	@param initial  starting position
	@param options  optional { stiffness, damping }
]]
function Spring.new(initial: number?, options: { stiffness: number?, damping: number? }?): Spring
	local self = setmetatable({
		position = initial or 0,
		velocity = 0,
		target = initial or 0,
		stiffness = options and options.stiffness or 90,
		damping = options and options.damping or 12,
	}, Spring)

	return self
end

--[[
	Advances the spring by dt seconds using fixed sub-steps.

	@param dt  delta time in seconds (clamped for safety)
]]
function Spring:update(dt: number): Spring
	-- Guard against huge dt after a hitch, which would explode the spring.
	dt = math.clamp(dt, 0, 0.1)

	local remaining = dt

	while remaining > 0 do
		local step = math.min(SUB_STEP, remaining)
		remaining -= step

		-- Classic critically-damped-ish spring:
		--   a = k * (target - x) - c * v
		local displacement = self.target - self.position
		local acceleration = self.stiffness * displacement - self.damping * self.velocity

		self.velocity += acceleration * step
		self.position += self.velocity * step
	end

	return self
end

--[[
	Snaps the spring to a value with no velocity, e.g. on respawn.
]]
function Spring:reset(value: number?): Spring
	self.position = value or self.target
	self.velocity = 0
	return self
end

--[[
	Impulse used for the jelly jiggle: adds velocity directly.
]]
function Spring:impulse(velocity: number): Spring
	self.velocity += velocity
	return self
end

--[[
	Convenience: a spring already configured for "snappy but smooth" motion.
]]
function Spring.snappy(initial: number?): Spring
	return Spring.new(initial, { stiffness = 120, damping = 11 })
end

--[[
	Convenience: a soft, floaty spring.
]]
function Spring.soft(initial: number?): Spring
	return Spring.new(initial, { stiffness = 55, damping = 9 })
end

return Spring
