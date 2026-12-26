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
## A pilot's height above where they took off.
const CRUISE := 90.0
## A helicopter's: lower, and the metres out from which it circles a target with its left door to it.
const HOVER := 45.0
const ORBIT := 70.0

## Callable(from, to) -> PackedVector3Array, empty for "drive straight", or null for "not this tick".
var path: Callable = Callable()
var goal: Callable = Callable()
var target: Callable = Callable()
## Callable(rider_id) -> bool: whether that rider is a person, whose vehicle bots prefer.
var is_person: Callable = Callable()
## Callable(vehicle) -> bool: whether it flies.
var flies: Callable = Callable()

## Instance id -> {driver, wait, ground}.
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
	if _driving.has(vehicle.instance_id):
		_driving[vehicle.instance_id]["step"] = delta
	if seat == null:
		return out

	var at: Variant = null
	if seat.may_aim or seat.may_fire or seat.drives:
		at = target.call(bot, vehicle.position()) if target.is_valid() else null
		if at is Vector3:
			out["aim"] = angles(vehicle.position() + Vector3.UP * 2.0, at)
			out["fire"] = seat.may_fire and _bears(vehicle, seat_id, out["aim"])

	if not seat.drives:
		return out

	var to: Variant = goal.call(bot) if goal.is_valid() else null
	var command := Command.new()
	out["command"] = command

	if flies.is_valid() and bool(flies.call(vehicle)):
		if (vehicle.node as Object).has_method(&"rotor"):
			_hover(vehicle, at if at is Vector3 else to, at is Vector3, command)
		else:
			_fly(vehicle, to, out, command)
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


## A helicopter: the collective holds [constant HOVER] above where it lifted off, the nose goes down to get somewhere, and
## near a target it circles so that the left door bears. With nowhere to go it hovers.
func _hover(vehicle: Object, to: Variant, hostile: bool, command: Command) -> void:
	var state: Dictionary = _state(vehicle)
	var basis: Basis = (vehicle.node as Node3D).global_transform.basis.orthonormalized()
	var forward := -basis.z
	var here: Vector3 = vehicle.position()
	var height := here.y - float(state["ground"])
	var rise := (here.y - float(state.get("last", here.y))) / maxf(float(state.get("step", 0.0)), 0.001)
	state["last"] = here.y
	command.throttle = clampf((HOVER - height) * 0.08 - rise * 0.25, -1.0, 1.0)
	if height < HOVER * 0.5:
		# Straight up until clear of what stands around the pad.
		command.throttle = 1.0
		return

	var heading := atan2(-forward.x, -forward.z)
	var want := heading
	var nose := 0.0
	if to is Vector3:
		var away := Vector2(to.x - here.x, to.z - here.z).length()
		var bearing := angles(here, to).x
		if away > ORBIT * 1.3:
			want = bearing
			nose = -0.25
		elif hostile:
			want = bearing - PI * 0.5
			nose = -0.08
		elif away > 5.0:
			want = bearing
	var turn := angle_difference(heading, want)
	command.set(&"pitch", clampf((nose - asin(clampf(forward.y, -1.0, 1.0))) * 2.0, -1.0, 1.0))
	command.set(&"roll", clampf(basis.x.y - clampf(turn, -1.0, 1.0) * 0.25, -1.0, 1.0))
	command.set(&"yaw", clampf(-turn, -1.0, 1.0))


## Full power, climb to [constant CRUISE], bank towards the target or the goal. The flight
## fields are set by name, so a command without them flies nowhere rather than failing.
func _fly(vehicle: Object, to: Variant, out: Dictionary, command: Command) -> void:
	var state: Dictionary = _state(vehicle)
	var basis: Basis = (vehicle.node as Node3D).global_transform.basis.orthonormalized()
	var forward := -basis.z
	var here: Vector3 = vehicle.position()
	command.throttle = 1.0

	var want := Vector2(atan2(-forward.x, -forward.z), 0.0)
	if to is Vector3:
		want.x = angles(here, to).x
	if out["aim"] is Vector2:
		want = out["aim"]
		out["fire"] = bool(out["fire"]) and forward.angle_to(Basis.from_euler(Vector3(want.y, want.x, 0.0)) * Vector3.FORWARD) < ON_TARGET * 2.0

	var height := here.y - float(state["ground"])
	var climb := want.y
	if height < CRUISE * 0.5:
		climb = 0.35
	elif out["aim"] == null:
		climb = clampf((CRUISE - height) * 0.005, -0.25, 0.25)

	var turn := angle_difference(atan2(-forward.x, -forward.z), want.x)
	var bank := clampf(-turn, -1.0, 1.0) if height > CRUISE * 0.3 else 0.0
	command.set(&"pitch", clampf((climb - asin(clampf(forward.y, -1.0, 1.0))) * 2.0, -1.0, 1.0))
	# Positive roll is right wing down; basis.x.y is the right wing's height.
	command.set(&"roll", clampf(bank + basis.x.y, -1.0, 1.0))
	command.set(&"yaw", clampf(-turn, -1.0, 1.0) * 0.3)
