extends "res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd"

## A helicopter: a rotor that spools up with a pilot aboard, the collective on the throttle, the cyclic on pitch and
## roll, the pedals on yaw, four sprung points under two skids, and crash damage. [member GSVehicleTunables.engine_force]
## caps the rotor's thrust (0: no cap).

## Extra thrust at full collective up, as a share of the weight, and the share given up at full down.
var climb: float = 0.45
var sink: float = 0.4
## Damping along the rotor's axis, 1/s; sets the climb and sink rates.
var heave_damping: float = 0.7
## Forward drag per kilogram per (m/s)^2; sets the top speed. Sideways is six times it.
var forward_drag: float = 0.0012
## Rotor speed gained and lost per second, of 1.
var spool_up: float = 0.25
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


## Nobody at the controls: the engine stops, the rotor runs down and it comes down with it.
func drive(command: GSVehicleCommand, delta: float) -> void:
	_crew_on = 0.0 if command == null else 1.0
	if command == null:
		command = GSVehicleCommand.new()
		command.throttle = -1.0
	_feel_gravity()
	super.drive(command, delta)


## The rotor lifts against what the body really falls at: a game may write another default gravity to the project
## settings after the space was made, and a helicopter lifting against that one cannot come down.
func _feel_gravity() -> void:
	var body := vehicle.body() if vehicle != null else null
	if body == null or body.gravity_scale <= 0.0:
		return
	var felt := body.get_gravity().length()
	if felt > 0.0:
		_gravity = felt / body.gravity_scale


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


func _ray_length() -> float:
	return _extent.y + tunables.suspension_travel


func _params(_command: GSVehicleCommand, _delta: float) -> PackedFloat64Array:
	return PackedFloat64Array([
		_state[0], tunables.engine_force, _crew_on, spool_up, spool_down, climb, sink, heave_damping, forward_drag,
		_ray_length(), tunables.suspension_travel * 0.5, deg_to_rad(pitch_rate_deg), deg_to_rad(roll_rate_deg),
		deg_to_rad(yaw_rate_deg), deg_to_rad(max_tilt_deg), stability,
	])


func _solve(input: PackedFloat64Array) -> PackedFloat64Array:
	return _native.heli(input) if is_native() and _native.has_method(&"heli") else Physics.heli(input)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
