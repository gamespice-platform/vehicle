extends Node

## Vehicle spawn pads: a map's [code]vehicle_pads[/code], kept filled through a
## [GSVehicleSpawner].
##
## A pad is [code]{id, vehicle, pos: [x, y, z], yaw (degrees), team ("" = anyone),
## respawn_sec, abandon_sec, enabled}[/code]. It puts a new vehicle out
## [code]respawn_sec[/code] after the last one is gone, takes back an empty one that has been
## [constant AWAY] metres from the pad for [code]abandon_sec[/code] (0 = never), and with a
## team set only that team gets in.
##
## [codeblock]
## var pads := preload("res://addons/gs_vehicle/runtime/gs_vehicle_pads.gd").new()
## pads.spawner = vehicles           # already authoritative, and ticked by the game
## pads.team_of = func(rider: StringName) -> String: return match_state.team_of(rider)
## add_child(pads)
## pads.apply(pads.read_world(world_json_path))
## pads.set_enabled(true)
## [/codeblock]
##
## Off by default. Disabled it has no timer and no vehicles; enabled it looks at its pads
## twice a second, never every tick. No `class_name`: preload this by path.

const CHECK_SEC := 0.5
## Metres from its pad at which an empty vehicle counts as abandoned.
const AWAY := 5.0
const RESPAWN_SEC := 30.0
const ABANDON_SEC := 60.0
const FORMAT := "gs-vehicle-pads"
const USER_ROOT := "user://world_edits"

var spawner: GSVehicleSpawner = null

## Callable(rider_id: StringName) -> String: the rider's team. Unset lets anyone in.
var team_of: Callable = Callable()

var enabled := false

## Pad id -> {pad, vehicle (instance id, 0 = none), wait, away}.
var _pads: Dictionary = {}

var _timer: Timer = null
var _hooked: GSVehicleSpawner = null
var _next_check: Callable = Callable()


## Puts [param list] in force over whatever was there. A pad that moved, turned or changed
## vehicle is refilled, unless somebody is sitting in its vehicle: they keep it. A pad that
## is gone or switched off takes its empty vehicle with it.
func apply(list: Array) -> void:
	var next: Dictionary = {}

	for raw in list:
		var pad := normalize(raw)

		if pad.is_empty():
			continue

		var id: String = pad["id"]
		var state: Dictionary = _pads.get(id, {"vehicle": 0, "wait": 0.0, "away": 0.0})
		var old: Dictionary = state.get("pad", {})
		var moved: bool = not old.is_empty() and (old["vehicle"] != pad["vehicle"]
			or old["pos"] != pad["pos"] or old["yaw"] != pad["yaw"])
		state["pad"] = pad

		if state["vehicle"] != 0 and (moved or not pad["enabled"]):
			_let_go(state)
		if moved:
			state["wait"] = 0.0

		var vehicle := _vehicle(state)
		if vehicle != null:
			vehicle.meta[&"team"] = pad["team"]

		next[id] = state

	for id in _pads:
		if not next.has(id):
			_let_go(_pads[id])

	_pads = next
	_refresh()


## All pads on or off. Off removes their vehicles, riders and all.
func set_enabled(on: bool) -> void:
	if on == enabled:
		return

	enabled = on

	if not on:
		for state: Dictionary in _pads.values():
			var id: int = state["vehicle"]
			state["vehicle"] = 0
			state["wait"] = 0.0
			if id != 0 and spawner != null:
				spawner.remove(id)

	_refresh()


func pads() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for state: Dictionary in _pads.values():
		out.append((state["pad"] as Dictionary).duplicate())
	return out


## The vehicle pad [param pad_id] has out, or null.
func vehicle_of(pad_id: String) -> GSVehicleInstance:
	return _vehicle(_pads[pad_id]) if _pads.has(pad_id) else null


## Why [param rider_id] may not get into [param vehicle], or "".
func refusal(rider_id: StringName, vehicle: GSVehicleInstance) -> String:
	var team := str(vehicle.meta.get(&"team", ""))

	if not team.is_empty() and team_of.is_valid() and str(team_of.call(rider_id)) != team:
		return "That vehicle belongs to the other team."

	return str(_next_check.call(rider_id, vehicle)) if _next_check.is_valid() else ""


## One look at every pad, [param delta] seconds after the last. The timer calls it.
# hot-script: a few map pads looked at twice a second or on an event, never per tick
func step(delta: float) -> void:
	if not enabled or spawner == null or not spawner.authoritative:
		return

	for state: Dictionary in _pads.values():
		var pad: Dictionary = state["pad"]

		if not pad["enabled"]:
			continue

		if state["vehicle"] == 0:
			state["wait"] = float(state["wait"]) - delta
			if state["wait"] <= 0.0:
				_fill(state)
			continue

		var vehicle := _vehicle(state)

		if vehicle == null or not vehicle.is_alive():
			# Its body was freed behind the spawner's back.
			var gone: int = state["vehicle"]
			_emptied(state)
			spawner.remove(gone)
			continue

		if pad["abandon_sec"] <= 0.0 or not vehicle.is_empty() or vehicle.position().distance_to(pad["pos"]) <= AWAY:
			state["away"] = 0.0
			continue

		state["away"] = float(state["away"]) + delta

		if state["away"] >= pad["abandon_sec"]:
			_let_go(state)
			# Refilled at the next look, once the old body has left the space.
			state["wait"] = 0.0


## [param raw] with every field present, [code]pos[/code] as a Vector3; {} without an id and
## a vehicle.
static func normalize(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}

	var d: Dictionary = raw
	var id := str(d.get("id", ""))
	var vehicle := str(d.get("vehicle", ""))
	var at: Variant = d.get("pos", null)

	if id.is_empty() or vehicle.is_empty() or not (at is Vector3 or (at is Array and (at as Array).size() == 3)):
		return {}

	var pos: Vector3 = at if at is Vector3 else Vector3(float(at[0]), float(at[1]), float(at[2]))

	return {
		"id": id,
		"vehicle": vehicle,
		"pos": pos,
		"yaw": float(d.get("yaw", 0.0)),
		"team": str(d.get("team", "")),
		"respawn_sec": maxf(float(d.get("respawn_sec", RESPAWN_SEC)), 0.0),
		"abandon_sec": maxf(float(d.get("abandon_sec", ABANDON_SEC)), 0.0),
		"enabled": bool(d.get("enabled", true)),
	}


## The pads of the world json at [param world_path]: its [code]<id>.pads.json[/code] (what
## the map editor saves) when there is one, else its own [code]vehicle_pads[/code].
static func read_world(world_path: String) -> Array:
	var beside := world_path.get_basename() + ".pads.json"
	var user := "%s/%s/%s" % [USER_ROOT, world_path.get_file().get_basename(), beside.get_file()]

	for path: String in [user if world_path.begins_with("res://") else "", beside, world_path]:
		if path.is_empty() or not FileAccess.file_exists(path):
			continue

		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))

		if data is Dictionary and (data as Dictionary).get("vehicle_pads") is Array:
			return data["vehicle_pads"]

		if path != world_path:
			GSLog.warn("vehicle", "a vehicle pads file does not read", {"path": path})

	return []


func _exit_tree() -> void:
	if _hooked != null and is_instance_valid(_hooked):
		_hooked.removed.disconnect(_on_removed)
		if _hooked.ride.entry_check == refusal:
			_hooked.ride.entry_check = _next_check
	_hooked = null


func _ready() -> void:
	_refresh()


func _refresh() -> void:
	if spawner != null and _hooked == null:
		_hooked = spawner
		spawner.removed.connect(_on_removed)
		_next_check = spawner.ride.entry_check
		spawner.ride.entry_check = refusal

	var wanted := enabled and not _pads.is_empty() and is_inside_tree()

	if wanted and _timer == null:
		_timer = Timer.new()
		_timer.wait_time = CHECK_SEC
		_timer.timeout.connect(step.bind(CHECK_SEC))
		add_child(_timer)
		_timer.start()
		step.call_deferred(0.0)
	elif not wanted and _timer != null:
		_timer.queue_free()
		_timer = null


# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _fill(state: Dictionary) -> void:
	var pad: Dictionary = state["pad"]
	# One owner per pad: the spawner's per-player budget is not the map's.
	var vehicle := spawner.spawn(StringName(pad["vehicle"]), pad["pos"], StringName("pad:%s" % pad["id"]),
		Basis(Vector3.UP, deg_to_rad(pad["yaw"])))

	if vehicle == null:
		# Refused (budget, content not here): the spawner said why. Try again later, not at once.
		state["wait"] = maxf(pad["respawn_sec"], 5.0)
		return

	vehicle.meta[&"team"] = pad["team"]
	state["vehicle"] = vehicle.instance_id
	state["away"] = 0.0


# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _vehicle(state: Dictionary) -> GSVehicleInstance:
	return spawner.get_vehicle(state["vehicle"]) if spawner != null and state["vehicle"] != 0 else null


## Forgets the pad's vehicle and removes it, unless somebody is in it.
# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _let_go(state: Dictionary) -> void:
	var vehicle := _vehicle(state)
	state["vehicle"] = 0
	state["away"] = 0.0

	if vehicle != null and vehicle.is_empty():
		spawner.remove(vehicle.instance_id)


# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _emptied(state: Dictionary) -> void:
	state["vehicle"] = 0
	state["away"] = 0.0
	state["wait"] = (state["pad"] as Dictionary)["respawn_sec"]


## Destroyed, cleaned up or removed by an admin.
func _on_removed(vehicle: GSVehicleInstance, _reason: StringName) -> void:
	for state: Dictionary in _pads.values():
		if state["vehicle"] == vehicle.instance_id:
			_emptied(state)
