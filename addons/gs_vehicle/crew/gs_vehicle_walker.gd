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
## The walks are gs-sim's GSSimVehicleWalker where that is in; a script that extends this one keeps the script
## path, so an override of any step of it is the one that runs.

const NATIVE_CLASS := &"GSSimVehicleWalker"

## Seconds between routes, and before asking again when the host had no time for a search.
const REPATH := 3.0
const RETRY := 0.1
## A corner this near, metres, has been reached.
const REACHED := 0.8
## Metres up or down within which it counts: a corner on the floor above has not been.
const REACHED_HEIGHT := 1.5
## A new route once the vehicle has moved this far.
const MOVED := 4.0

## Callable(from, to) -> PackedVector3Array, empty for no way there, or null for "not this tick".
var path: Callable = Callable()

## Off to run the script twin.
static var native := true

var _walks: Dictionary[int, Walk] = {}
var _solver: Object = null


class Walk:
	var points := PackedVector3Array()
	var index := 0
	var wait := 0.0
	var goal := Vector3.INF


func _init() -> void:
	if ClassDB.class_exists(NATIVE_CLASS) and (get_script() as Script).get_base_script() == null:
		_solver = ClassDB.instantiate(NATIVE_CLASS)


## Where [param bot], at [param from] and on its way to [param to], walks towards now.
# hot-script: only for the few bots on their way to a vehicle.
# native-twin: GSSimVehicleWalker.next
func next(bot: int, from: Vector3, to: Vector3, delta: float) -> Vector3:
	if native and _solver != null:
		return _solver.call(&"next", bot, from, to, delta, path)  # perf-lint: allow dynamic_call one native call a walking bot
	var walk: Walk = _walks.get(bot)
	if walk == null:
		walk = Walk.new()  # perf-lint: allow alloc once a walk
		_walks[bot] = walk
	walk.wait -= delta
	var moved := not walk.goal.is_finite() or walk.goal.distance_squared_to(to) > MOVED * MOVED
	if path.is_valid() and (walk.wait <= 0.0 or (moved and walk.wait < REPATH - 0.5)):
		var found: Variant = path.call(from, to)  # perf-lint: allow dynamic_call the host's nav, once in REPATH a bot
		if found is PackedVector3Array:
			walk.points = found
			walk.index = 0
			walk.wait = REPATH
			walk.goal = to
		else:
			walk.wait = RETRY
	while walk.index < walk.points.size() and _is_at(from, walk.points[walk.index]):
		walk.index += 1
	return walk.points[walk.index] if walk.index < walk.points.size() else to


func forget(bot: int) -> void:
	_walks.erase(bot)
	if _solver != null:
		_solver.call(&"forget", bot)  # perf-lint: allow dynamic_call when a bot stops walking


func clear() -> void:
	_walks.clear()
	if _solver != null:
		_solver.call(&"clear")  # perf-lint: allow dynamic_call on a map change


static func _is_at(from: Vector3, corner: Vector3) -> bool:
	return absf(from.y - corner.y) < REACHED_HEIGHT \
		and Vector2(from.x - corner.x, from.z - corner.z).length_squared() < REACHED * REACHED
