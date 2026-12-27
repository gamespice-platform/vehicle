extends RefCounted

## One bot pilot: where to look, and the stick that flies the aircraft somewhere without flying into anything. Made by
## [code]crew/gs_vehicle_crew.gd[/code] per vehicle, which casts what [method looks] asks for.
##
## [codeblock]
## var pilot := preload("res://addons/gs_vehicle/crew/gs_vehicle_pilot.gd").new()
## pilot.begin(true, vehicle.position().y)                    # a helicopter, from this height
## pilot.found(metres_clear_along(pilot.looks(frame, velocity)))   # ten times a second or so
## var stick := pilot.fly(frame, goal, GOAL, delta)           # throttle, pitch, roll, yaw, gun bears
## [/codeblock]
##
## No `class_name`: preload this by path.
##
## The flying is gs-sim's GSSimVehiclePilot: without it the stick stays centred.

const NATIVE_CLASS := &"GSSimVehiclePilot"

## What [method fly] is told about its destination: nowhere, somewhere to be, an enemy.
const NOWHERE := 0
const GOAL := 1
const ENEMY := 2

var _solver: Object = null


func _init() -> void:
	if ClassDB.class_exists(NATIVE_CLASS):
		_solver = ClassDB.instantiate(NATIVE_CLASS)


func begin(heli: bool, ground: float) -> void:
	if _solver != null:
		_solver.call(&"begin", heli, ground)


## The ends of the five lines to look along from [param at]: ahead, ahead to the left and right, down and up.
# native-twin: GSSimVehiclePilot.looks
func looks(at: Transform3D, velocity: Vector3) -> PackedVector3Array:
	if _solver == null:
		return PackedVector3Array()
	return _solver.call(&"looks", at, velocity)  # perf-lint: allow dynamic_call ten times a second for a bot pilot


## The metres clear along each of [method looks]' lines, INF where nothing was met.
# native-twin: GSSimVehiclePilot.found
func found(clear: PackedFloat64Array) -> void:
	if _solver != null:
		_solver.call(&"found", clear)  # perf-lint: allow dynamic_call ten times a second for a bot pilot


## This tick's throttle, pitch, roll and yaw, and 1 where a gun along the nose bears on [param to].
# native-twin: GSSimVehiclePilot.fly
func fly(at: Transform3D, to: Vector3, mode: int, delta: float) -> PackedFloat64Array:
	if _solver == null:
		return PackedFloat64Array([0.0, 0.0, 0.0, 0.0, 0.0])
	return _solver.call(&"fly", at, to, mode, delta)  # perf-lint: allow dynamic_call one native call a bot pilot
