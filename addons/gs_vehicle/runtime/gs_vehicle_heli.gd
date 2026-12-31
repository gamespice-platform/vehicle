extends "res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd"

## A helicopter: a rotor that spools up with a pilot aboard, the collective on the throttle, the cyclic on pitch and
## roll, the pedals on yaw, four sprung points under two skids, and crash damage. [member GSVehicleTunables.engine_force]
## caps the rotor's thrust (0: no cap). With nobody at the controls the rotor runs down and it comes down with it.

## Extra thrust at full collective up, as a share of the weight, and the share given up at full down.
var climb: float = 0.45
var sink: float = 0.4
## Damping along the rotor's axis, 1/s; sets the climb and sink rates.
var heave_damping: float = 0.7
## Forward drag per kilogram per (m/s)^2; sets the top speed. Sideways is six times it.
var forward_drag: float = 0.0012
## Rotor speed gained and lost per second, of 1.
var spool_up: float = 0.3
var spool_down: float = 0.12
var pitch_rate_deg: float = 45.0
var roll_rate_deg: float = 70.0
var yaw_rate_deg: float = 55.0
var max_tilt_deg: float = 60.0
## How hard it rights itself with the cyclic let go, 1/s.
var stability: float = 0.6
## 1 while somebody has the controls: the engine runs.
var _crew_on: float = 0.0


func _init() -> void:
	crash_speed = 7.0
	crash_damage = 25.0


## Rotor speed, 0..1.
func rotor() -> float:
	return _state[0]


func _kind() -> int:
	return 4


func _stock_script() -> Script:
	return load("res://addons/gs_vehicle/runtime/gs_vehicle_heli.gd")


func _layout() -> void:
	var x := _extent.x * 0.8
	var z := _extent.z * 0.3
	_mounts = PackedVector3Array([Vector3(-x, 0.0, -z), Vector3(x, 0.0, -z), Vector3(-x, 0.0, z), Vector3(x, 0.0, z)])
	_sides = PackedFloat64Array([-1.0, 1.0, -1.0, 1.0])
