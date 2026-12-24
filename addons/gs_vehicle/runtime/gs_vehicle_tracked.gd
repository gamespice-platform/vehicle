extends "res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd"

## A tank: two tracks on sprung road wheels, each servoed to its own speed, so it pivots on the spot. Turning against
## the tracks' sideways grip is why [member GSVehicleTunables.engine_force] must be over about 0.4 x weight.

## Road wheels per side.
var road_wheels: float = 5.0
## Turning on the spot, degrees per second.
var turn_rate_deg: float = 40.0
var grip_along: float = 1.0
var grip_across: float = 0.55


func _kind() -> int:
	return 0


func _stock_script() -> Script:
	return load("res://addons/gs_vehicle/runtime/gs_vehicle_tracked.gd")


func _layout() -> void:
	_mounts.clear()
	_sides.clear()
	var count := maxi(int(road_wheels), 2)
	for side: float in [-1.0, 1.0]:
		for i in count:
			var z := lerpf(-0.85, 0.85, float(i) / float(count - 1)) * _extent.z
			_mounts.append(Vector3(side * _extent.x * 0.85, 0.0, z))
			_sides.append(side)


func _ray_length() -> float:
	return _extent.y + tunables.suspension_travel


func _params(_command: GSVehicleCommand, _delta: float) -> PackedFloat64Array:
	return PackedFloat64Array([
		_extent.x * 0.85, tunables.top_speed, tunables.reverse_fraction, tunables.engine_force, tunables.brake_force,
		deg_to_rad(turn_rate_deg), _ray_length(), tunables.suspension_travel * 0.5, grip_along, grip_across, _state[0],
	])


func _solve(input: PackedFloat64Array) -> PackedFloat64Array:
	return _native.tracked(input) if is_native() else Physics.tracked(input)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
