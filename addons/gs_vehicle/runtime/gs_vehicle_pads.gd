extends Node

## Vehicle spawn pads: a map's [code]vehicle_pads[/code], kept filled through a
## [GSVehicleSpawner].
##
## A pad is [code]{id, vehicle, pos: [x, y, z], yaw (degrees), team ("" = anyone),
## respawn_sec, abandon_sec, enabled, min_players, max_players (0 = no limit), category}[/code]
## (docs/pads.md). [code]vehicle[/code] may be [code]random[/code]: a catalogue type that fits
## [code]category[/code] and the spot, picked when the pad is put in force. A pad whose player
## range [member players_fn] has been outside for [constant HOLD_SEC] is emptied, never of a
## vehicle somebody is in. It puts a new vehicle out
## [code]respawn_sec[/code] after the last one is gone, takes back an empty one that has been
## [constant AWAY] metres from the pad, or upside down, for [code]abandon_sec[/code]
## (0 = never), and with a team set only that team gets in. A pad somebody or another vehicle
## is standing on waits until it is clear.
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
## twice a second, never every tick. A vehicle still driven when its pad moves or goes stays
## with its driver, and is taken back once it has stood empty. No `class_name`: preload this by path.

const CHECK_SEC := 0.5
## Metres from its pad at which an empty vehicle counts as abandoned.
const AWAY := 5.0
const RESPAWN_SEC := 30.0
const ABANDON_SEC := 60.0
const FORMAT := "gs-vehicle-pads"
const USER_ROOT := "user://world_edits"
## The space over a pad, turned with it, that has to be free of players and vehicles.
const CLEAR_SIZE := Vector3(3.0, 2.0, 5.0)
const CLEAR_HEIGHT := 1.1
## A pad's `vehicle` for "any type that fits".
const RANDOM := "random"
const CATEGORIES: Array[String] = ["", "land", "water", "air", "any"]
## Catalogue categories that only work on water, and that fly; any other is a land vehicle.
const WATER_KINDS: Array[String] = ["water", "boat"]
const AIR_KINDS: Array[String] = ["air", "plane", "jet", "helicopter", "heli"]
## Seconds the player count has to stay across a pad's limit before the pad changes its mind.
const HOLD_SEC := 10.0
## Before the instance id in the pad id of one of [method strays].
const STRAY_PREFIX := "stray:"
const NATIVE_CLASS := &"GSSimVehiclePads"
## Overrides that keep the look at the pads in script.
const HOOKS: PackedStringArray = ["_wanted", "_vehicle", "_step_strays"]

var spawner: GSVehicleSpawner = null

## Callable(rider_id: StringName) -> String: the rider's team. Unset lets anyone in.
var team_of: Callable = Callable()

## Callable() -> bool: whether sides are in play. False (a free-for-all) lets anyone into any
## pad's vehicle and puts no team on new ones. Unset means they are.
var teams_on: Callable = Callable()

## Callable() -> int: the players a pad's `min_players`/`max_players` count. Unset ignores both.
var players_fn: Callable = Callable()

## Callable(pos: Vector3) -> bool: whether a pad there is on water. Unset knows of no water.
var water_fn: Callable = Callable()

## Picks `random` pads' types.
var rng := RandomNumberGenerator.new()

var enabled := false

## Goes up with every [method apply], so a host that mirrors the pads knows to look again.
var revision := 0

## Pad id -> {pad, type, vehicle (instance id, 0 = none), wait, away, on, turn}.
var _pads: Dictionary = {}

## Instance id -> {away, limit}: vehicles somebody was in when their pad moved or went.
var _strays: Dictionary = {}

var _timer: Timer = null
var _hooked: GSVehicleSpawner = null
var _next_check: Callable = Callable()
## Looks at every pad in one call; null without a GameSpice Sim that can.
var _native: RefCounted = null


func _init() -> void:
	rng.randomize()
	var stock: Script = load("res://addons/gs_vehicle/runtime/gs_vehicle_pads.gd")
	if ClassDB.class_exists(NATIVE_CLASS) and not GSNativeHooks.overridden(self, stock, HOOKS, "vehicle pads"):
		_native = ClassDB.instantiate(NATIVE_CLASS) as RefCounted
		var _set: Variant = _native.call(&"configure", HOLD_SEC, AWAY, ABANDON_SEC)


## Puts [param list] in force over whatever was there. A pad that moved, turned or changed
## vehicle is refilled, unless somebody is sitting in its vehicle: they keep it. A pad that
## is gone or switched off takes its empty vehicle with it.
func apply(list: Array) -> void:
	revision += 1
	var next: Dictionary = {}

	for raw in list:
		var pad := normalize(raw)

		if pad.is_empty():
			continue

		var id: String = pad["id"]

		if next.has(id):
			GSLog.warn("vehicle", "two vehicle pads use one id; the first is kept", {"id": id})
			continue

		var state: Dictionary = _pads.get(id, {"type": "", "vehicle": 0, "wait": 0.0, "away": 0.0, "on": null, "turn": 0.0})
		var old: Dictionary = state.get("pad", {})
		var moved: bool = not old.is_empty() and (old["vehicle"] != pad["vehicle"]
			or old["pos"] != pad["pos"] or old["yaw"] != pad["yaw"] or old["category"] != pad["category"])
		state["pad"] = pad
		# A random pad keeps its pick until it is edited, so a host's mirrors stay true.
		if old.is_empty() or moved or str(state["type"]).is_empty():
			state["type"] = _pick(pad)
		if not old.is_empty() and (old["min_players"] != pad["min_players"] or old["max_players"] != pad["max_players"]):
			state["on"] = null

		if state["vehicle"] != 0 and (moved or not pad["enabled"]):
			_let_go(state)
		if moved:
			state["wait"] = 0.0

		var vehicle := _vehicle(state)
		if vehicle != null:
			vehicle.meta[&"team"] = _side(pad)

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
			state["on"] = null
			if id != 0 and spawner != null:
				spawner.remove(id)
		for id: int in _strays.keys():
			if spawner != null:
				spawner.remove(id)
		_strays.clear()

	_refresh()


func pads() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for state: Dictionary in _pads.values():
		var pad: Dictionary = (state["pad"] as Dictionary).duplicate()
		# `vehicle` is what the pad puts out, so a host never has to know about random.
		if pad["vehicle"] == RANDOM and not str(state["type"]).is_empty():
			pad["vehicle"] = state["type"]
			pad["random"] = true
		out.append(pad)
	return out


## The vehicles whose pad moved or went while somebody rode in them, as {id, vehicle}: a host
## that mirrors [method pads] mirrors these too, or its players lose the vehicle they sit in.
## [method vehicle_of] takes the id. New ones only come with a new [member revision].
# hot-script: runs once for each pad edit, never per tick
func strays() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: int in _strays:
		var vehicle := spawner.get_vehicle(id) if spawner != null else null
		if vehicle != null:
			out.append({"id": STRAY_PREFIX + str(id), "vehicle": String(vehicle.def.id)})
	return out


## The types a `random` pad chooses between: the spawner's enabled, installed catalogue vehicles
## that fit its category and its spot, so a new type needs nothing here.
# hot-script: when a random pad is put in force, never per tick
func choices(pad: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()

	if spawner == null or spawner.catalogue == null:
		return out

	var wet: bool = water_fn.is_valid() and bool(water_fn.call(pad["pos"]))
	var category: String = pad["category"]

	for def: GSVehicleDef in spawner.catalogue.vehicles:
		if def == null or not def.enabled or not ResourceLoader.exists(def.scene_path):
			continue

		var kind := domain_of(def)
		# A boat only on water, land vehicles never on it, aircraft only when asked for.
		var fits: bool
		match kind:
			"water":
				fits = wet and category in ["", "water", "any"]
			"air":
				fits = category in ["air", "any"]
			_:
				fits = category == "land" or (not wet and category in ["", "any"])

		if fits:
			out.append(String(def.id))

	return out


## "water", "air" or "land": where [param def] works.
static func domain_of(def: GSVehicleDef) -> String:
	var category := String(def.category).to_lower()

	if bool(def.meta.get("water_only", false)) or category in WATER_KINDS:
		return "water"

	return "air" if bool(def.meta.get("flies", false)) or category in AIR_KINDS else "land"


# hot-script: when a pad is put in force, never per tick
func _pick(pad: Dictionary) -> String:
	if pad["vehicle"] != RANDOM:
		return pad["vehicle"]

	var pool := choices(pad)

	if pool.is_empty():
		GSLog.warn("vehicle", "no vehicle type fits a random pad", {"id": pad["id"], "category": pad["category"]})
		return ""

	return pool[rng.randi_range(0, pool.size() - 1)]


## Whether the player count has [param state]'s pad on, [param delta] seconds after the last look.
# hot-script: a few map pads looked at twice a second, never per tick
func _wanted(state: Dictionary, delta: float) -> bool:
	var pad: Dictionary = state["pad"]
	var low: int = pad["min_players"]
	var high: int = pad["max_players"]

	if (low <= 0 and high <= 0) or not players_fn.is_valid():
		return true

	var count := int(players_fn.call())
	var fits := count >= low and (high <= 0 or count <= high)

	if state["on"] == null:
		# Nobody in yet: the first to join decides it at once, not after the hold.
		if count <= 0:
			return low <= 0
		state["on"] = fits
		state["turn"] = 0.0
	elif fits == state["on"]:
		state["turn"] = 0.0
	else:
		state["turn"] = float(state["turn"]) + delta
		if state["turn"] >= HOLD_SEC:
			state["on"] = fits
			state["turn"] = 0.0

	return state["on"]


## The vehicle pad [param pad_id] has out (or the one of [method strays] by that id), or null.
func vehicle_of(pad_id: String) -> GSVehicleInstance:
	if _pads.has(pad_id):
		return _vehicle(_pads[pad_id])
	if spawner == null or not pad_id.begins_with(STRAY_PREFIX):
		return null
	var id := pad_id.trim_prefix(STRAY_PREFIX).to_int()
	return spawner.get_vehicle(id) if _strays.has(id) else null


## Why [param rider_id] may not get into [param vehicle], or "".
# hot-script: runs once when somebody asks to get in, never per tick
func refusal(rider_id: StringName, vehicle: GSVehicleInstance) -> String:
	var team := str(vehicle.meta.get(&"team", ""))

	if not team.is_empty() and _sides() and team_of.is_valid() and str(team_of.call(rider_id)) != team:
		return "That vehicle belongs to the other team."

	return str(_next_check.call(rider_id, vehicle)) if _next_check.is_valid() else ""


# hot-script: asked when somebody gets in or a pad changes, never per tick
func _sides() -> bool:
	return not teams_on.is_valid() or bool(teams_on.call())


## The team [param pad]'s vehicle is kept for now.
# hot-script: a few map pads on a change or a refill, never per tick
func _side(pad: Dictionary) -> String:
	return pad["team"] if _sides() else ""


## One look at every pad, [param delta] seconds after the last. The timer calls it.
# hot-script: a few map pads looked at twice a second or on an event, never per tick
func step(delta: float) -> void:
	if not enabled or spawner == null or not spawner.authoritative:
		return

	if _native != null:
		for id: int in _native.strays(_strays, spawner._vehicles, delta) as PackedInt64Array:
			spawner.remove(id)
		if _strays.is_empty() and _pads.is_empty():
			_refresh()
		var states: Array = _pads.values()
		var players := int(players_fn.call()) if players_fn.is_valid() else -1
		var acts: PackedByteArray = _native.step(states, spawner._vehicles, players, delta)
		for i in acts.size():
			if acts[i] != 0:
				_on_look(acts[i], states[i])
		return

	_step_strays(delta)

	for state: Dictionary in _pads.values():
		var pad: Dictionary = state["pad"]

		if not pad["enabled"]:
			continue

		var wanted := _wanted(state, delta)

		if state["vehicle"] == 0:
			state["wait"] = float(state["wait"]) - delta
			if wanted and state["wait"] <= 0.0 and _is_clear(pad):
				_fill(state)
			continue

		var vehicle := _vehicle(state)

		if vehicle == null or not vehicle.is_alive():
			# Its body was freed behind the spawner's back.
			var gone: int = state["vehicle"]
			_emptied(state)
			spawner.remove(gone)
			continue

		var home: bool = vehicle.position().distance_to(pad["pos"]) <= AWAY and not vehicle.is_inverted()

		# Fewer (or more) players than the pad is for: an empty one on the pad goes now, one
		# left elsewhere after its usual time, one somebody is in stays theirs.
		if not wanted and vehicle.is_empty() and home:
			_let_go(state)
			state["wait"] = 0.0
			continue

		var limit: float = pad["abandon_sec"]
		if limit <= 0.0 and not wanted:
			limit = ABANDON_SEC

		if limit <= 0.0 or not vehicle.is_empty() or home:
			state["away"] = 0.0
			continue

		state["away"] = float(state["away"]) + delta

		if state["away"] >= limit:
			_let_go(state)
			# Refilled at the next look, once the old body has left the space.
			state["wait"] = 0.0


## A pad the native look has something to do for: 1 fill it once clear, 2 its vehicle is gone, 3 let its vehicle go.
func _on_look(act: int, state: Dictionary) -> void:
	match act:
		1:
			if _is_clear(state["pad"]):
				_fill(state)
		2:
			# Its body was freed behind the spawner's back.
			var gone: int = state["vehicle"]
			_emptied(state)
			spawner.remove(gone)
		3:
			_let_go(state)
			state["wait"] = 0.0


## Vehicles let go with somebody in them: removed once they have stood empty.
# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _step_strays(delta: float) -> void:
	for id: int in _strays.keys():
		var stray: Dictionary = _strays[id]
		var vehicle := spawner.get_vehicle(id)

		if vehicle == null:
			_strays.erase(id)
		elif not vehicle.is_empty():
			stray["away"] = 0.0
		else:
			stray["away"] = float(stray["away"]) + delta
			if stray["away"] >= stray["limit"]:
				_strays.erase(id)
				spawner.remove(id)

	if _strays.is_empty() and _pads.is_empty():
		_refresh()


## Whether no player and no vehicle is standing where [param pad] puts its vehicle. Physics step only.
# hot-script: only for a pad that is due a vehicle, at most twice a second
func _is_clear(pad: Dictionary) -> bool:
	var world := spawner.get_viewport().find_world_3d() if spawner.is_inside_tree() else null

	if world == null:
		return true

	var box := BoxShape3D.new()
	box.size = CLEAR_SIZE
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(pad["yaw"])), pad["pos"] + Vector3.UP * CLEAR_HEIGHT)

	for hit: Dictionary in world.direct_space_state.intersect_shape(query, 32):
		var body: Object = hit["collider"]
		if body == null or (body as Node).is_queued_for_deletion():
			continue
		if body is CharacterBody3D or spawner.get_vehicle(body.get_instance_id()) != null:
			return false

	return true


## [param raw] with every field present and of its type, [code]pos[/code] as a Vector3; {}
## without an id, a vehicle and a position. A field of the wrong type is its default.
static func normalize(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {}

	var d: Dictionary = raw
	var id := _text(d.get("id"))
	var vehicle := _text(d.get("vehicle"))
	var at: Variant = d.get("pos")
	var pos := Vector3.INF

	if at is Vector3:
		pos = at
	elif at is Array and (at as Array).size() == 3:
		pos = Vector3(_number(at[0], INF), _number(at[1], INF), _number(at[2], INF))

	if id.is_empty() or vehicle.is_empty() or not pos.is_finite():
		return {}

	var on: Variant = d.get("enabled", true)
	var category := _text(d.get("category")).to_lower()

	return {
		"id": id,
		"vehicle": vehicle,
		"pos": pos,
		"yaw": _number(d.get("yaw"), 0.0),
		"team": _text(d.get("team")),
		"respawn_sec": maxf(_number(d.get("respawn_sec"), RESPAWN_SEC), 0.0),
		"abandon_sec": maxf(_number(d.get("abandon_sec"), ABANDON_SEC), 0.0),
		"enabled": not (on is bool or on is float or on is int) or bool(on),
		"min_players": maxi(int(_number(d.get("min_players"), 0.0)), 0),
		"max_players": maxi(int(_number(d.get("max_players"), 0.0)), 0),
		"category": category if category in CATEGORIES else "",
	}


## Text, or a number as a whole one (json reads a team 2 as 2.0); "" for anything else.
static func _text(value: Variant) -> String:
	if value is float or value is int:
		return str(int(value))
	return str(value) if value is String or value is StringName else ""


static func _number(value: Variant, fallback: float) -> float:
	return float(value) if (value is float or value is int) and is_finite(float(value)) else fallback


## The pads of the world json at [param world_path]: its [code]<id>.pads.json[/code] (what
## the map editor saves) when there is one, else its own [code]vehicle_pads[/code]. An
## exported game cannot write res://, so there, and only there, the editor's copy under
## [constant USER_ROOT] comes first.
static func read_world(world_path: String) -> Array:
	var beside := world_path.get_basename() + ".pads.json"
	var paths := PackedStringArray([beside, world_path])

	if world_path.begins_with("res://") and OS.has_feature("template"):
		paths.insert(0, "%s/%s/%s" % [USER_ROOT, world_path.get_file().get_basename(), beside.get_file()])

	for path in paths:
		if not FileAccess.file_exists(path):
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
	# Put back in the tree, it hooks the spawner again.
	request_ready()


func _ready() -> void:
	_refresh()


# hot-script: runs when the pads change, or once when the last one is gone, never per tick
func _refresh() -> void:
	if spawner != null and not is_instance_valid(_hooked):
		_hooked = spawner
		spawner.removed.connect(_on_removed)
		_next_check = spawner.ride.entry_check
		spawner.ride.entry_check = refusal

	var wanted := enabled and not (_pads.is_empty() and _strays.is_empty()) and is_inside_tree()

	if wanted and _timer == null:
		_timer = Timer.new()
		_timer.wait_time = CHECK_SEC
		# _is_clear asks the physics space, which only answers inside the physics step.
		_timer.process_callback = Timer.TIMER_PROCESS_PHYSICS
		_timer.timeout.connect(step.bind(CHECK_SEC))
		add_child(_timer)
		_timer.start()
		var first := step.bind(0.0)
		if not get_tree().physics_frame.is_connected(first):
			get_tree().physics_frame.connect(first, CONNECT_ONE_SHOT)
	elif not wanted and _timer != null:
		_timer.queue_free()
		_timer = null


# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _fill(state: Dictionary) -> void:
	var pad: Dictionary = state["pad"]

	if str(state["type"]).is_empty():
		state["wait"] = maxf(pad["respawn_sec"], 5.0)
		return

	# One owner per pad: the spawner's per-player budget is not the map's.
	var vehicle := spawner.spawn(StringName(state["type"]), pad["pos"], StringName("pad:%s" % pad["id"]),
		Basis(Vector3.UP, deg_to_rad(pad["yaw"])))

	if vehicle == null:
		# Refused (budget, content not here): the spawner said why. Try again later, not at once.
		state["wait"] = maxf(pad["respawn_sec"], 5.0)
		return

	vehicle.node.global_position.y += _stand_height(vehicle)
	vehicle.meta[&"team"] = _side(pad)
	state["vehicle"] = vehicle.instance_id
	state["away"] = 0.0


## How far [param vehicle]'s origin is above its tyres or its hull's underside: a pad is the ground under
## the vehicle, and a wheel that starts in the ground never finds it.
# hot-script: once per vehicle a pad makes
func _stand_height(vehicle: GSVehicleInstance) -> float:
	var height := -vehicle.hull().position.y
	for child in vehicle.node.get_children():
		var wheel := child as VehicleWheel3D
		if wheel != null:
			height = maxf(height, wheel.wheel_radius + wheel.wheel_rest_length - wheel.position.y)
	return maxf(height, 0.0)


# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _vehicle(state: Dictionary) -> GSVehicleInstance:
	return spawner.get_vehicle(state["vehicle"]) if spawner != null and state["vehicle"] != 0 else null


## Forgets the pad's vehicle and removes it; with somebody in it, once they have left it.
# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _let_go(state: Dictionary) -> void:
	var vehicle := _vehicle(state)
	state["vehicle"] = 0
	state["away"] = 0.0

	if vehicle == null:
		return

	if vehicle.is_empty():
		spawner.remove(vehicle.instance_id)
	else:
		var limit: float = (state["pad"] as Dictionary)["abandon_sec"]
		_strays[vehicle.instance_id] = {"away": 0.0, "limit": limit if limit > 0.0 else ABANDON_SEC}


# hot-script: a few map pads looked at twice a second or on an event, never per tick
func _emptied(state: Dictionary) -> void:
	state["vehicle"] = 0
	state["away"] = 0.0
	state["wait"] = (state["pad"] as Dictionary)["respawn_sec"]


## Destroyed, cleaned up or removed by an admin.
func _on_removed(vehicle: GSVehicleInstance, _reason: StringName) -> void:
	_strays.erase(vehicle.instance_id)

	for state: Dictionary in _pads.values():
		if state["vehicle"] == vehicle.instance_id:
			_emptied(state)
