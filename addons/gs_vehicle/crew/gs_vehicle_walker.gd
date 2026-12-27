extends RefCounted

## Walks bots to a vehicle along the host's own nav: a route per bot, asked for rarely, and the
## point to walk at now. Without a route it is the straight line.
##
## [codeblock]
## var walker := preload("res://addons/gs_vehicle/crew/gs_vehicle_walker.gd").new()
## walker.path = func(from, to) -> Variant: return nav.route(from, to)   # null: ask again soon
## var towards := walker.next(bot_id, bot_position, vehicle.position(), delta)
## [/codeblock]
##
## No `class_name`: preload this by path.
##
## The walks are gs-sim's GSSimVehicleWalker: without it a bot walks the straight line.

const NATIVE_CLASS := &"GSSimVehicleWalker"

## Callable(from, to) -> PackedVector3Array, empty for no way there, or null for "not this tick".
var path: Callable = Callable()

var _solver: Object = null


func _init() -> void:
	if ClassDB.class_exists(NATIVE_CLASS):
		_solver = ClassDB.instantiate(NATIVE_CLASS)


## Where [param bot], at [param from] and on its way to [param to], walks towards now.
# native-twin: GSSimVehicleWalker.next
func next(bot: int, from: Vector3, to: Vector3, delta: float) -> Vector3:
	if _solver == null:
		return to
	return _solver.call(&"next", bot, from, to, delta, path)  # perf-lint: allow dynamic_call one native call a walking bot


func forget(bot: int) -> void:
	if _solver != null:
		_solver.call(&"forget", bot)  # perf-lint: allow dynamic_call when a bot stops walking


func clear() -> void:
	if _solver != null:
		_solver.call(&"clear")  # perf-lint: allow dynamic_call on a map change
