extends "res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd"

## A motorcycle on two sprung wheels. It leans into a corner by as much as its speed and turn ask for, lifts the front
## while [member GSVehicleCommand.stunt] is held, flies off a ramp and is pitched in the air by
## [member GSVehicleCommand.pitch]. The rider and pillion are the definition's seats.

var grip: float = 1.15
var wheelie_deg: float = 32.0
var max_lean_deg: float = 48.0
## Degrees per second of pitch in the air.
var air_pitch_rate_deg: float = 120.0


func _kind() -> int:
	return 1


# hot-script: a constant per chassis class
func parks_on_brake() -> bool:
	return true


func _stock_script() -> Script:
	return load("res://addons/gs_vehicle/runtime/gs_vehicle_bike.gd")


func _layout() -> void:
	_mounts = PackedVector3Array([Vector3(0.0, 0.0, -_extent.z * 0.9), Vector3(0.0, 0.0, _extent.z * 0.9)])
	_sides = PackedFloat64Array([1.0, -1.0])


func _ray_length() -> float:
	return _extent.y + tunables.suspension_travel


func _params(command: GSVehicleCommand, _delta: float) -> PackedFloat64Array:
	return PackedFloat64Array([
		engine_force_for(command.throttle), tunables.brake_force, steering, _extent.z * 1.8, _ray_length(),
		tunables.suspension_travel * 0.5, grip, deg_to_rad(wheelie_deg), deg_to_rad(max_lean_deg),
		deg_to_rad(air_pitch_rate_deg), _extent.z * 0.9,
	])


func _solve(input: PackedFloat64Array) -> PackedFloat64Array:
	return _native.bike(input) if is_native() else PackedFloat64Array()  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
