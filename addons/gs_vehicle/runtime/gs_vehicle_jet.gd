extends "res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd"

## A jet: a throttle lever that stays where it is put (throttle moves it), pitch, roll and yaw as rates, an
## afterburner, lift and drag from the angle of attack with a stall, three sprung wheels for taxi, takeoff and landing,
## and crash damage. With nobody aboard the lever comes back to idle. [member GSVehicleTunables.engine_force] is the dry thrust.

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
