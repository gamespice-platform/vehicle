extends "res://addons/gs_vehicle/runtime/gs_vehicle_chassis.gd"

## The base of the chassis that push a [RigidBody3D] themselves (tracked, bike, boat, jet). It reads the body, casts
## the wheel rays, solves the forces and applies them, all in one Rust call ([code]GSSimVehicleCraft[/code]). A subclass
## overrides [method _params], [method _rows], [method _solve], [method _ray_length], [method _water] or
## [method _drive]; Rust calls that one hook and keeps the rest of the tick.
##
## [code]def.meta.chassis[/code] sets any of a chassis' own numbers by name.

## A crash: the body's speed changed by more than gravity explains. The spawner takes [param amount] off its health.
signal impacted(speed_change: float, amount: float)

## What the wheel rays can stand on.
var ground_mask: int = 1

## A change of speed in one step above this is a crash, in m/s; 0 never is.
var crash_speed: float = 0.0

## Health lost per m/s above [member crash_speed].
var crash_damage: float = 12.0

var _state := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _mounts := PackedVector3Array()
var _sides := PackedFloat64Array()
var _extent := Vector3.ONE
## The middle of the collision shape in the body's own space; the wheels and hull points hang from it.
var _centre := Vector3.ZERO
var _native: GSSimVehicleCraft = null
## The mass the body's inertia was last worked out for.
var _inertia_mass := 0.0
var _gravity := 9.8


## The drop is from the middle of the collision shape: a craft's wheels and hull points hang from it too.
# hot-script: runs once, at setup.
func apply_body() -> void:
	super.apply_body()
	var body := vehicle.body()
	if body != null and tunables.centre_of_mass_drop > 0.0:
		body.center_of_mass += _body_box(body).get_center()


func _setup() -> GSResult:
	var body := vehicle.body() if vehicle != null else null
	if body == null:
		return GSResult.fail(GSError.CODE_INVALID, "This chassis needs a RigidBody3D at the root of its scene.")

	if vehicle.def != null and vehicle.def.meta.get("chassis") is Dictionary:
		var numbers: Dictionary = vehicle.def.meta["chassis"]
		for key in numbers:
			if key in self and (numbers[key] is float or numbers[key] is int):
				set(StringName(key), int(numbers[key]) if get(key) is int else float(numbers[key]))

	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var hull := _body_box(body)
	_extent = hull.size * 0.5
	_centre = hull.get_center()
	if body.center_of_mass_mode == RigidBody3D.CENTER_OF_MASS_MODE_AUTO:
		# In auto the property reads zero wherever the shape is, and every torque here needs the real one.
		body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		body.center_of_mass = _centre
	GSSimVehicleCraft.fit_inertia(self, body)
	body.can_sleep = false
	_layout()
	for i in _mounts.size():
		_mounts[i] += _centre

	_native = GSSimVehicleCraft.new()
	_native.kind = _kind()

	return GSResult.success(self)


## The chassis' number in [code]GSSimVehicleCraft[/code]; -1 is one Rust does not know, solved by its own [method _solve].
# hot-script: a constant the chassis names itself by.
func _kind() -> int:
	return -1


## Fills [member _mounts] and [member _sides] from [member _extent], about the middle of the collision shape.
func _layout() -> void:
	pass


## The wing a jet needs to fly at its stall speed; 0 for anything without one.
func wing_area() -> float:
	return GSSimVehicleCraft.wing(self)


## Whether the arithmetic runs in Rust now.
# hot-script: one comparison.
func is_native() -> bool:
	return _native != null


## The chassis' own numbers, up to 16, in [method _solve]'s order.
func _params(command: GSVehicleCommand, _delta: float) -> PackedFloat64Array:
	return GSSimVehicleCraft.params(self, command.throttle)


## The rows of wheel rays or hull points.
func _rows(body: RigidBody3D, _at: Transform3D) -> PackedFloat64Array:
	return GSSimVehicleCraft.rows(self, body)


## How far a wheel ray reaches.
func _ray_length() -> float:
	return GSSimVehicleCraft.ray(self)


## A boat's water, a [Callable] or a flat height; null for a chassis on wheels.
func _water() -> Variant:
	return GSSimVehicleCraft.surface(self)


## Forces from the input; see [code]gs_vehicle_physics.gd[/code].
func _solve(input: PackedFloat64Array) -> PackedFloat64Array:
	return GSSimVehicleCraft.solve(self, input)


## Everything after the steering.
func _drive(command: GSVehicleCommand, delta: float) -> void:
	GSSimVehicleCraft.drive(self, command, delta)
