extends "res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd"

## A jet: a throttle lever that stays where it is put (throttle moves it), pitch, roll and yaw as rates, an
## afterburner, lift and drag from the angle of attack with a stall, three sprung wheels for taxi, takeoff and landing,
## and crash damage. [member GSVehicleTunables.engine_force] is the dry thrust.

## The slowest it flies level, m/s; the wing is sized from it.
var stall_speed: float = 70.0
var stall_angle_deg: float = 17.0
## Full control authority from this speed up.
var corner_speed: float = 120.0
var boost_multiple: float = 1.6
var pitch_rate_deg: float = 60.0
var roll_rate_deg: float = 180.0
var yaw_rate_deg: float = 20.0
var nose_wheel_deg: float = 30.0
var zero_lift_drag: float = 0.025
## Lever travel per second.
var lever_rate: float = 0.6


func _init() -> void:
	crash_speed = 9.0


## Nobody aboard: the lever comes back to idle instead of staying where the pilot left it.
func drive(command: GSVehicleCommand, delta: float) -> void:
	if command == null:
		command = GSVehicleCommand.new()
		command.throttle = -1.0
	super.drive(command, delta)


## The throttle lever, 0..1.
func lever() -> float:
	return _state[0]


func _kind() -> int:
	return 3


func _stock_script() -> Script:
	return load("res://addons/gs_vehicle/runtime/gs_vehicle_jet.gd")


func _layout() -> void:
	var x := _extent.x * 0.35
	_mounts = PackedVector3Array([Vector3(0.0, 0.0, -_extent.z * 0.7), Vector3(-x, 0.0, _extent.z * 0.06), Vector3(x, 0.0, _extent.z * 0.06)])
	_sides = PackedFloat64Array([1.0, 0.0, 0.0])


func _ray_length() -> float:
	return _extent.y + tunables.suspension_travel


func wing_area() -> float:
	var cl := 0.15 + 4.5 * deg_to_rad(stall_angle_deg)
	return tunables.mass * _gravity / (0.6125 * stall_speed * stall_speed * cl)


func _params(_command: GSVehicleCommand, _delta: float) -> PackedFloat64Array:
	return PackedFloat64Array([
		_state[0], tunables.engine_force, boost_multiple, wing_area(), deg_to_rad(pitch_rate_deg),
		deg_to_rad(roll_rate_deg), deg_to_rad(yaw_rate_deg), corner_speed, deg_to_rad(stall_angle_deg), _ray_length(),
		tunables.suspension_travel * 0.5, tunables.brake_force, deg_to_rad(nose_wheel_deg), zero_lift_drag, lever_rate,
	])


func _solve(input: PackedFloat64Array) -> PackedFloat64Array:
	return _native.jet(input) if is_native() else PackedFloat64Array()  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
