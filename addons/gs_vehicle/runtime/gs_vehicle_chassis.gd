class_name GSVehicleChassis
extends RefCounted

## How a vehicle turns a command into motion. The subclass point for a kind that
## behaves differently — a boat, a hovercraft, something tracked.
##
## [b]A [RefCounted] beside the body, not a script on it[/b], for [GSNpcBrain]'s
## reason: the body is the definition's scene and belongs to whoever made it, and a
## chassis that had to be the scene's root script would mean one scene per handling
## model. It also means one scene serves several catalogue entries at different weights,
## which is the cheap way to ship vehicles.
##
## [b]A delivered chassis extends this by PATH, never by name.[/b] A script inside a
## mounted GameSpice Cloud pack cannot resolve a [code]class_name[/code] —
## [code]extends "res://addons/gs_vehicle/runtime/gs_vehicle_chassis.gd"[/code] works
## in a build and in a pack, and [code]extends GSVehicleChassis[/code] works in a build
## only.
##
## [b]This runs on the server only.[/b] See [GSVehicleSpawner] for why a vehicle is
## not predicted.

## The vehicle this drives. Set before [method _setup].
var vehicle: GSVehicleInstance = null

## Handling. Never null: [method GSVehicleDef.tuning] falls back to the defaults.
var tunables: GSVehicleTunables = null

## Where the steering actually is, in radians. Moves toward the command at the
## tunables' rate rather than jumping, which is what stops a keyboard being a switch.
var steering: float = 0.0

const CHASSIS_HOOKS: PackedStringArray = ["drive", "_advance_steering", "_drive", "engine_force_for", "step_seconds", "_set_rear_grip"]
const TUNABLES_HOOKS: PackedStringArray = ["steering_limit_at", "steering_limit", "steering_rate", "steering_return"]
const VEHICLE_HOOKS: PackedStringArray = ["forward_speed", "velocity", "body", "is_alive"]

var _rig: RefCounted = null
var _rig_tunables: GSVehicleTunables = null
var _rig_node: Node = null
## The rig a chassis with its own hooks writes through, see [method _push_rig].
var _push: RefCounted = null
var _push_tunables: GSVehicleTunables = null
var _push_node: Node = null


# --- Called by the spawner ----------------------------------------------------

func bind(p_vehicle: GSVehicleInstance, p_tunables: GSVehicleTunables) -> GSResult:
	vehicle = p_vehicle
	tunables = p_tunables

	if vehicle == null or not vehicle.is_alive():
		return GSResult.fail(GSError.CODE_INVALID, "No vehicle to drive.")

	apply_body()

	return _setup()


## Writes the tunables onto the body. Called once, before [method _setup].
##
## [b]Onto the body, never left to whatever the scene was saved with.[/b] This is
## GameSpice Props' mass bug, which cost a night: a catalogue that says 900 kg over a scene
## saved at 20 kg gives a vehicle a physics gun refuses for being too heavy and a
## gravity gun throws like a beach ball, with nothing erroring either way.
func apply_body() -> void:
	var rigid := vehicle.body()

	if rigid == null:
		return

	rigid.mass = tunables.mass
	rigid.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	rigid.linear_damp = tunables.linear_damp

	if tunables.centre_of_mass_drop > 0.0:
		# The difference between a car and a thing that rolls over at every corner. A
		# rigid body's default centre of mass is its origin, which on a vehicle scene is
		# usually at the axle line or above it.
		rigid.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		rigid.center_of_mass = Vector3(0.0, -tunables.centre_of_mass_drop, 0.0)


## Half the size of the body's collision shape, which mounts and hull points come from.
# hot-script: runs once, at setup.
func _body_extent(body: RigidBody3D) -> Vector3:
	return _body_box(body).size * 0.5


## The box round the body's first measurable collision shape, in the body's own space.
# hot-script: runs once, at setup.
func _body_box(body: RigidBody3D) -> AABB:
	return box_of(body)


## [method _body_box] for anybody: [method GSVehicleInstance.hull] keeps the answer.
# hot-script: runs once a vehicle.
static func box_of(body: RigidBody3D) -> AABB:
	for child in body.get_children():
		var shape := child as CollisionShape3D

		if shape == null or shape.shape == null:
			continue

		var box := shape.shape as BoxShape3D

		if box != null:
			return AABB(shape.position - box.size * 0.5, box.size)

		var sphere := shape.shape as SphereShape3D

		if sphere != null:
			return AABB(shape.position - Vector3.ONE * sphere.radius, Vector3.ONE * sphere.radius * 2.0)

		var points := PackedVector3Array()
		var convex := shape.shape as ConvexPolygonShape3D
		var capsule := shape.shape as CapsuleShape3D
		var cylinder := shape.shape as CylinderShape3D

		if convex != null:
			points = convex.points
		elif capsule != null:
			var half := Vector3(capsule.radius, capsule.height * 0.5, capsule.radius)
			points = PackedVector3Array([-half, half])  # perf-lint: allow alloc runs once, at setup
		elif cylinder != null:
			var half := Vector3(cylinder.radius, cylinder.height * 0.5, cylinder.radius)
			points = PackedVector3Array([-half, half])  # perf-lint: allow alloc runs once, at setup

		if points.is_empty():
			continue

		# A capsule or a cylinder is usually laid along the vehicle, so its turn counts.
		var turned := AABB(shape.transform * points[0], Vector3.ZERO)
		for point in points:
			turned = turned.expand(shape.transform * point)
		return turned

	# A hull nothing could measure. One metre is wrong for almost everything and is
	# wrong in a way that is visible immediately, which beats a number that happens to
	# work for the fixture and fails on the first real vehicle.
	return AABB(-Vector3.ONE, Vector3.ONE * 2.0)


## One simulated tick of driving.
func drive(command: GSVehicleCommand, delta: float) -> void:
	if vehicle == null or not vehicle.is_alive() or tunables == null:
		return

	var cmd := command if command != null else GSVehicleCommand.new()
	cmd.sanitise()

	_advance_steering(cmd.steer, delta)
	_drive(cmd, delta)


## Moves the steering toward what was asked for, at the tunables' rate.
##
## Shared rather than left to each chassis, because the falloff with speed is a
## property of driving rather than of a wheel: a hovercraft that steered at full
## authority at 30 m/s is as unmanageable as a car that did.
func _advance_steering(wanted: float, delta: float) -> void:
	var limit := tunables.steering_limit_at(vehicle.forward_speed())
	var target := wanted * limit

	if absf(wanted) < 0.01:
		# Returning to centre is its own rate and is usually faster than steering into
		# a corner: a vehicle whose wheels crept back to centre understeers out of every
		# corner exit and reads as having no self-centring at all.
		steering = move_toward(steering, 0.0, tunables.steering_return() * delta)
		return

	steering = move_toward(steering, target, tunables.steering_rate() * delta)

	# Clamped after the move as well as before it, because the limit SHRINKS as the
	# vehicle speeds up: a wheel already at full lock when the throttle goes down would
	# otherwise stay there, above the limit for that speed, until the driver let go.
	steering = clampf(steering, -limit, limit)


# --- Subclass interface -------------------------------------------------------

## Whether only the foot brake keeps this vehicle still with nobody aboard.
# hot-script: a constant per chassis class
func parks_on_brake() -> bool:
	return false


## Called once, after the body is in the world and the tunables are on it.
func _setup() -> GSResult:
	return GSResult.success(null)


## Called every simulated tick with a sanitised command.
func _drive(_command: GSVehicleCommand, _delta: float) -> void:
	pass


## This vehicle as [GSVehicleBatch] drives it natively, or null to keep it on [method drive]. Built on first use and
## again when the body or the tunables are swapped.
func native_rig() -> RefCounted:
	if vehicle == null or tunables == null or not vehicle.is_alive():
		return null
	if _rig_tunables != tunables or _rig_node != vehicle.node:
		_rig_tunables = tunables
		_rig_node = vehicle.node
		_rig = null if _overridden() else _make_rig()
	return _rig


## The rig the stock [method _drive] writes the body through when a hook of this chassis is overridden, or null without
## GameSpice Sim. Built on first use and again when the body or the tunables are swapped.
func _push_rig() -> RefCounted:
	if _push_tunables != tunables or _push_node != vehicle.node:
		_push_tunables = tunables
		_push_node = vehicle.node
		_push = _make_rig()
	return _push


func _overridden() -> bool:
	var system := "vehicle drive"
	return (
		GSNativeHooks.overridden(self, _stock_script(), CHASSIS_HOOKS, system)
		or GSNativeHooks.overridden(tunables, GSVehicleTunables, TUNABLES_HOOKS, system)
		or GSNativeHooks.overridden(vehicle, GSVehicleInstance, VEHICLE_HOOKS, system)
	)


## The class whose steps the native rig repeats.
func _stock_script() -> Script:
	return GSVehicleChassis


## The native rig of a stock chassis; null for a kind GameSpice Sim does not know.
func _make_rig() -> RefCounted:
	return null


## Appends the eight numbers GSSimVehicles.drive reads for this vehicle.
func _add_inputs(command: GSVehicleCommand, to: PackedFloat64Array) -> void:
	var _a := to.append(command.throttle)
	var _b := to.append(command.steer)
	var _c := to.append(command.brake)
	var _d := to.append(1.0 if command.handbrake else 0.0)
	var _e := to.append(steering)
	var _f := to.append(0.0)
	var _g := to.append(0.0)
	var _h := to.append(0.0)


# --- Helpers ------------------------------------------------------------------

## The engine force a throttle of [param throttle] is worth right now.
##
## Zero above the top speed, so a vehicle coasts rather than accelerating for ever.
## [b]Measured along the vehicle's own forward, not on the speed[/b]: a vehicle sliding
## sideways at 40 m/s is not travelling forward at all, and one that judged this on
## `speed()` would refuse to accelerate out of a slide, which is exactly when a driver
## needs it.
func engine_force_for(throttle: float) -> float:
	var forward := vehicle.forward_speed()

	if throttle > 0.0:
		if forward >= tunables.top_speed:
			return 0.0

		return tunables.engine_force * throttle

	if throttle < 0.0:
		if -forward >= tunables.top_speed * tunables.reverse_fraction:
			return 0.0

		return tunables.engine_force * tunables.reverse_fraction * throttle

	return 0.0


func describe() -> Dictionary:
	return {
		"chassis": get_script().resource_path.get_file() if get_script() != null else "?",
		"steering": "%.1f deg" % rad_to_deg(steering),
		"speed": "%.1f m/s" % (vehicle.forward_speed() if vehicle != null else 0.0),
	}
