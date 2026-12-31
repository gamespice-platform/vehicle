class_name GSVehicleWheeled
extends GSVehicleChassis

## A car. Godot's [VehicleBody3D] with this addon's tunables written onto its wheels.
##
## [b]Godot's raycast vehicle is used rather than replaced, and that was a decision.[/b]
## [VehicleBody3D] is Bullet's raycast vehicle: a ray per wheel, a spring along it, and
## a friction model at the contact point. Writing that again in GDScript would be the
## same algorithm, several hundred lines slower, running on the main thread — and it is
## the part that is already correct. What is [i]not[/i] already there is the half this
## class is: the wheel properties are exported per wheel in a scene, so a definition
## that wanted a heavier version of the same car would need a second scene, and a server
## retuning grip would need a rebuild. Turning [GSVehicleTunables] into wheel
## properties at spawn is what makes handling data.
##
## [b]It needs a [VehicleBody3D] root with [VehicleWheel3D] children.[/b] Refused
## loudly rather than limped through: a plain [RigidBody3D] driven by
## `apply_central_force` looks like a working vehicle for about four seconds and then
## behaves like a sliding crate, which is the sort of wrongness an operator reports as
## "the handling feels off" a week later.

## How many times its share of the weight a wheel can push back, for landings and corners.
const SUSPENSION_LOADS := 4.0

## The wheels, in the order they were found. Cached, because walking the children of a
## body every tick for four nodes is work done sixty times a second for no reason.
var _wheels: Array[VehicleWheel3D] = []

## Wheels that steer — Godot's own `use_as_steering` flag says which.
var _steering_wheels: Array[VehicleWheel3D] = []

## Wheels that drive.
var _driven_wheels: Array[VehicleWheel3D] = []

## Wheels the handbrake acts on: the ones that neither steer nor drive, or the rear
## half when a game marked every wheel as both.
var _handbrake_wheels: Array[VehicleWheel3D] = []

## Whether the handbrake wheels are on their handbrake grip now, so the grip is written
## only on the tick the handbrake goes on or comes off.
var _rear_grip_held := false

## A wheel's own share of the grip (wheel -> fraction; absent is 1). What a burst tyre or a hub
## on the road leaves ([GSVehicleBreakage]); multiplied into every grip this class writes, so a
## change of weather or the handbrake does not give a burst tyre its grip back.
var _wheel_grip: Dictionary = {}


func _setup() -> GSResult:
	var body := vehicle.node as VehicleBody3D

	if body == null:
		return GSResult.fail(
			GSError.CODE_INVALID,
			"A wheeled vehicle needs a VehicleBody3D at the root of its scene.",
			String(vehicle.def.id) if vehicle.def != null else "?"
		)

	for child in body.get_children():
		var wheel := child as VehicleWheel3D

		if wheel == null:
			continue

		_wheels.append(wheel)

		if wheel.use_as_steering:
			_steering_wheels.append(wheel)

		if wheel.use_as_traction:
			_driven_wheels.append(wheel)

	if _wheels.is_empty():
		return GSResult.fail(
			GSError.CODE_INVALID,
			"A wheeled vehicle needs at least one VehicleWheel3D under its body.",
			String(vehicle.def.id) if vehicle.def != null else "?"
		)

	_pick_handbrake_wheels()
	_strengthen_suspension()
	_apply_wheel_tunables()

	return GSResult.success(self)


## The handbrake acts on the wheels that do not steer, and on the rear half otherwise.
##
## [b]Not on every wheel, which is what a first pass writes.[/b] A handbrake that locks
## the front is a vehicle that stops dead and cannot be turned into a slide, which is
## the only thing a handbrake is for in a game. The fallback exists because a scene
## whose wheels are all marked as steering and traction is common and should still get
## something sensible rather than nothing.
func _pick_handbrake_wheels() -> void:
	for wheel in _wheels:
		if not wheel.use_as_steering:
			_handbrake_wheels.append(wheel)

	if not _handbrake_wheels.is_empty():
		return

	# Sorted by their own Z, because the vehicle's forward is -Z: the largest Z is
	# furthest back. Positions rather than order in the scene, which nobody guarantees.
	var by_depth := _wheels.duplicate()
	by_depth.sort_custom(func(a: VehicleWheel3D, b: VehicleWheel3D) -> bool:
		return a.position.z > b.position.z)

	for i in maxi(by_depth.size() / 2, 1):
		_handbrake_wheels.append(by_depth[i])


## The engine's cap is 6000 N a wheel, less than a quarter of a 2.6 t car: it sinks onto its hull.
## Only ever raised: a cap the scene authored above the share of the weight is its handling.
# hot-script: once a vehicle, when it is set up
func _strengthen_suspension() -> void:
	var share := tunables.mass * 9.8 * SUSPENSION_LOADS / _wheels.size()
	for wheel in _wheels:
		wheel.suspension_max_force = maxf(wheel.suspension_max_force, share)


func _apply_wheel_tunables() -> void:
	GSSimVehicleRig.apply_wheels(self)


## The wheels, in child order: the order [GSVehicleDamage]'s wheels are numbered in.
func wheels() -> Array[VehicleWheel3D]:
	return _wheels


## Sets [param wheel]'s own share of the grip (1 is whole) and writes the grip again.
func set_wheel_grip(wheel: VehicleWheel3D, fraction: float) -> void:
	if is_equal_approx(fraction, 1.0):
		_wheel_grip.erase(wheel)
	else:
		_wheel_grip[wheel] = maxf(fraction, 0.0)
	_apply_wheel_tunables()


func wheel_grip(wheel: VehicleWheel3D) -> float:
	return float(_wheel_grip.get(wheel, 1.0))


## The rear wheels' grip with the handbrake held or not
## ([member GSVehicleTunables.handbrake_grip_fraction]).
func _set_rear_grip(held: bool) -> void:
	GSSimVehicleRig.rear_grip(self, held)


# hot-script: a constant per chassis class
func parks_on_brake() -> bool:
	return true


## The wheels, in Godot's own signs and impulses: gs-sim's [code]vehicle/chassis.rs[/code] says why.
func _drive(command: GSVehicleCommand, delta: float) -> void:
	GSSimVehiclePush.push(self, command, delta)


func _stock_script() -> Script:
	return GSVehicleWheeled


func _make_rig() -> RefCounted:
	var body := vehicle.node as VehicleBody3D
	if body == null:
		return null
	var held := PackedByteArray()
	for wheel in _wheels:
		held.append(1 if _handbrake_wheels.has(wheel) else 0)
	var rig := GSNativeHooks.make(GSVehicleBatch.RIG_CLASS, "a car does not drive")
	return rig if rig != null and rig.set_wheeled(body, tunables, _wheels, held, _driven_wheels.size()) else null


## The length of one physics step, in seconds, which is what turns a force into the
## impulse Godot's wheel wants. The body's own figure rather than the delta [method drive]
## was handed: a game may tick its vehicles at its own rate, and the brake is applied
## once per PHYSICS step whatever that rate is (and with [member Engine.time_scale]).
func step_seconds() -> float:
	return GSSimVehiclePush.step_seconds(vehicle.node as Node)


func describe() -> Dictionary:
	var out := super.describe()
	out["wheels"] = _wheels.size()
	out["driven"] = _driven_wheels.size()
	out["handbrake"] = _handbrake_wheels.size()
	return out
