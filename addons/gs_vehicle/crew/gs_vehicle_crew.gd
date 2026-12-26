extends RefCounted

## Bots in vehicles: which one to get into and which seat, driving it where the game says,
## and pointing its guns. The game supplies the world through the seams below, seats bots with
## [code]GSVehicleRide[/code] and applies what [method think] returns.
##
## [codeblock]
## var crew := preload("res://addons/gs_vehicle/crew/gs_vehicle_crew.gd").new()
## crew.path = func(from, to) -> PackedVector3Array: return nav.route(from, to)
## crew.goal = func(bot: StringName) -> Variant: return objective_of(bot)      # Vector3 or null
## crew.target = func(bot, from: Vector3) -> Variant: return enemy_point(bot)  # Vector3 or null
## var want := crew.board(bot_pos, team, vehicles.live_vehicles(), may_drive)  # {vehicle, seat}
## var act := crew.think(bot, vehicle, seat_id, delta)   # {command, aim, fire, leave}
## [/codeblock]
##
## Off by default in the sense that nothing here runs unless the game calls it: no node, no
## timer. No `class_name`: preload this by path.

const Driver := preload("../runtime/gs_vehicle_driver.gd")
const Command := preload("../core/gs_vehicle_command.gd")
const Pilot := preload("gs_vehicle_pilot.gd")

## Metres a bot will walk to a vehicle: a player's, and an empty one.
const HELP_RANGE := 30.0
const TAKE_RANGE := 20.0
## Goals nearer than this are walked.
const DRIVE_MIN := 25.0
## Seconds between new routes.
const REPATH := 4.0
## And before asking again when [member path] answered null.
const RETRY := 0.25
## Aim error, radians, inside which a gunner fires.
const ON_TARGET := 0.06
## Seconds between a pilot's looks around.
const LOOK := 0.1
const NATIVE_CLASS := &"GSSimVehicleCrew"

## Off to run the script twin of the aim.
static var native := true

## Callable(from, to) -> PackedVector3Array, empty for "drive straight", or null for "not this tick".
var path: Callable = Callable()
var goal: Callable = Callable()
var target: Callable = Callable()
## Callable(rider_id) -> bool: whether that rider is a person, whose vehicle bots prefer.
var is_person: Callable = Callable()
## Callable(vehicle) -> bool: whether it flies.
var flies: Callable = Callable()

## Instance id -> {driver, wait, ground}, and a pilot's {pilot, heli, look}.
var _driving: Dictionary = {}


## Yaw and pitch (radians, yaw 0 = -Z) that look from [param from] at [param to].
static func angles(from: Vector3, to: Vector3) -> Vector2:
	var line := to - from
	return Vector2(atan2(-line.x, -line.z), atan2(line.y, Vector2(line.x, line.z).length()))


## The free seat a bot would take: a gun first, then any other, the driver's only when
## [param may_drive] (and first when nobody is in yet). &"" for none.
static func pick_seat(vehicle: Object, may_drive: bool) -> StringName:
	var drives := &""
	var guns := &""
	var rides := &""
	for seat in vehicle.def.seats:
		if vehicle.is_seat_taken(seat.id):
			continue
		if seat.drives:
			drives = seat.id if drives == &"" else drives
		elif seat.may_fire:
			guns = seat.id if guns == &"" else guns
		else:
			rides = seat.id if rides == &"" else rides
	if may_drive and drives != &"" and vehicle.is_empty():
		return drives
	if guns != &"":
		return guns
	if rides != &"":
		return rides
	return drives if may_drive else &""


## The vehicle and seat worth walking to from [param at], or {}. A person's vehicle beats a
## bot's, a bot's beats an empty one; nearer beats farther. [param may_ride] covers vehicles
## with somebody in, [param may_drive] taking an empty one.
func board(at: Vector3, team: String, vehicles: Array, may_drive: bool, may_ride: bool = true) -> Dictionary:
	var best := {}
	var score := INF
	for vehicle in vehicles:
		if not vehicle.is_alive():
			continue
		var side := str(vehicle.meta.get(&"team", ""))
		if not side.is_empty() and side != team:
			continue
		var empty: bool = vehicle.is_empty()
		if empty and not may_drive or not empty and not may_ride:
			continue
		var distance := at.distance_to(vehicle.position())
		if distance > (TAKE_RANGE if empty else HELP_RANGE):
			continue
		var seat := pick_seat(vehicle, may_drive)
		if seat == &"":
			continue
		var rank := 2000.0 if empty else 1000.0
		if not empty and is_person.is_valid():
			for rider: StringName in vehicle.occupants.values():
				if bool(is_person.call(rider)):
					rank = 0.0
		if rank + distance < score:
			score = rank + distance
			best = {"vehicle": vehicle, "seat": seat}
	return best


## One decision for [param bot] in [param seat_id]. {command (driver only, else null),
## aim: Vector2 or null, fire: bool, leave: bool}.
func think(bot: StringName, vehicle: Object, seat_id: StringName, delta: float) -> Dictionary:
	var out := {"command": null, "aim": null, "fire": false, "leave": false}
	var seat: Object = vehicle.def.get_seat(seat_id)
	if seat == null:
		return out

	var at: Variant = null
	if seat.may_aim or seat.may_fire or seat.drives:
		at = target.call(bot, vehicle.position()) if target.is_valid() else null
		if at is Vector3:
			_look(vehicle, seat_id, seat.may_fire, at, out)

	if not seat.drives:
		return out

	var to: Variant = goal.call(bot) if goal.is_valid() else null
	var command := Command.new()
	out["command"] = command

	if flies.is_valid() and bool(flies.call(vehicle)):
		_fly(vehicle, at if at is Vector3 else to, at is Vector3, delta, out, command)
		return out

	var state: Dictionary = _state(vehicle)
	var driver: Driver = state["driver"]
	state["wait"] = float(state["wait"]) - delta

	if to is Vector3 and state["wait"] <= 0.0:
		state["wait"] = REPATH
		var route: Variant = path.call(vehicle.position(), to) if path.is_valid() else PackedVector3Array()
		if route == null:
			state["wait"] = RETRY
		elif route.is_empty():
			driver.set_target(to)
		else:
			driver.set_route(route)

	if not driver.has_route() or driver.is_arrived():
		command.brake = 1.0
		# A transport empties where it was going; a gun platform stays and fights.
		out["leave"] = driver.is_arrived() and not _armed_driver(vehicle) and out["aim"] == null
		return out

	out["command"] = driver.drive(vehicle, delta)
	return out


func forget(instance_id: int) -> void:
	_driving.erase(instance_id)


func clear() -> void:
	_driving.clear()


func _state(vehicle: Object) -> Dictionary:
	if not _driving.has(vehicle.instance_id):
		_driving[vehicle.instance_id] = {"driver": Driver.new(), "wait": 0.0, "ground": vehicle.position().y}
	return _driving[vehicle.instance_id]


static func _armed_driver(vehicle: Object) -> bool:
	for seat in vehicle.def.seats:
		if seat.drives:
			return seat.may_fire
	return false


## Whether a gun with an arc can point there at all, so a bot does not fire into the stop of its mount.
static func _bears(vehicle: Object, seat_id: StringName, aim: Vector2) -> bool:
	for mount: Dictionary in vehicle.def.meta.get("mounts", []):
		if StringName(str(mount.get("seat", ""))) != seat_id or not mount.has("yaw_center_deg"):
			continue
		var world := Basis.from_euler(Vector3(aim.y, aim.x, 0.0)) * Vector3.FORWARD
		var local: Vector3 = (vehicle.node as Node3D).global_basis.orthonormalized().inverse() * world
		var off := angle_difference(deg_to_rad(float(mount["yaw_center_deg"])), atan2(-local.x, -local.z))
		if absf(off) > deg_to_rad(float(mount.get("yaw_limit_deg", 180.0))):
			return false
	return true


## Where to aim from [param vehicle] at [param at], and whether the seat's gun reaches there.
# native-twin: GSSimVehicleCrew.look
func _look(vehicle: Object, seat_id: StringName, may_fire: bool, at: Vector3, out: Dictionary) -> void:
	var from: Vector3 = vehicle.position() + Vector3.UP * 2.0
	if not native or not ClassDB.class_exists(NATIVE_CLASS) or (get_script() as Script).get_base_script() != null:
		out["aim"] = angles(from, at)
		out["fire"] = may_fire and _bears(vehicle, seat_id, out["aim"])
		return
	var arcs := PackedFloat64Array()
	for mount: Dictionary in vehicle.def.meta.get("mounts", []):
		if StringName(str(mount.get("seat", ""))) != seat_id or not mount.has("yaw_center_deg"):
			continue
		arcs.append(float(mount["yaw_center_deg"]))
		arcs.append(float(mount.get("yaw_limit_deg", 180.0)))
	var basis := Basis.IDENTITY if arcs.is_empty() else (vehicle.node as Node3D).global_basis
	var seen: PackedFloat64Array = ClassDB.class_call_static(NATIVE_CLASS, &"look", from, at, basis, arcs)  # perf-lint: allow dynamic_call one native call an aiming bot
	out["aim"] = Vector2(seen[0], seen[1])
	out["fire"] = may_fire and seen[2] > 0.0


## The pilot's stick ([code]gs_vehicle_pilot.gd[/code]): to [param to], or round and at it when [param hostile]. The flight
## fields are set by name, so a command without them flies nowhere rather than failing.
func _fly(vehicle: Object, to: Variant, hostile: bool, delta: float, out: Dictionary, command: Command) -> void:
	var state: Dictionary = _state(vehicle)
	if not state.has("pilot"):
		var made := Pilot.new()
		state["heli"] = (vehicle.chassis as Object).has_method(&"rotor")
		made.begin(state["heli"], state["ground"])
		state["pilot"] = made
		state["look"] = 0.0
	var pilot: Pilot = state["pilot"]
	var at: Transform3D = (vehicle.node as Node3D).global_transform.orthonormalized()
	at.origin = vehicle.position()
	state["look"] = float(state["look"]) - delta
	if state["look"] <= 0.0:
		state["look"] = LOOK
		pilot.found(_clear(vehicle, at.origin, pilot.looks(at, (vehicle.body() as RigidBody3D).linear_velocity)))
	var mode := Pilot.NOWHERE
	if to is Vector3:
		mode = Pilot.ENEMY if hostile else Pilot.GOAL
	var stick := pilot.fly(at, to if to is Vector3 else at.origin, mode, delta)
	command.throttle = stick[0]
	command.set(&"pitch", stick[1])
	command.set(&"roll", stick[2])
	command.set(&"yaw", stick[3])
	if not state["heli"]:
		out["fire"] = bool(out["fire"]) and stick[4] > 0.0


## The metres to what the aircraft itself would hit on the way to each of [param ends], INF for nothing.
static func _clear(vehicle: Object, from: Vector3, ends: PackedVector3Array) -> PackedFloat64Array:
	var body: RigidBody3D = vehicle.body()
	var ray := PhysicsRayQueryParameters3D.create(from, from, body.collision_mask)
	var past: Array[RID] = [body.get_rid()]
	for other: PhysicsBody3D in body.get_collision_exceptions():
		past.append(other.get_rid())
	ray.exclude = past
	var space := body.get_world_3d().direct_space_state
	var out := PackedFloat64Array()
	for end: Vector3 in ends:
		ray.to = end
		var hit := space.intersect_ray(ray)
		out.append(INF if hit.is_empty() else from.distance_to(hit["position"]))
	return out
