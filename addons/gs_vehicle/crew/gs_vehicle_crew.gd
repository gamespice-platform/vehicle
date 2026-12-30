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

## Metres a bot will walk to a vehicle: a player's, and an empty one.
const HELP_RANGE := 30.0
const TAKE_RANGE := 20.0
## Goals nearer than this are walked.
const DRIVE_MIN := 25.0
## Aim error, radians, inside which a gunner fires.
const ON_TARGET := 0.06

## Callable(from, to) -> PackedVector3Array, empty for "drive straight", or null for "not this tick".
var path: Callable = Callable()
var goal: Callable = Callable()
var target: Callable = Callable()
## Callable(rider_id) -> bool: whether that rider is a person, whose vehicle bots prefer.
var is_person: Callable = Callable()
## Callable(vehicle) -> bool: whether it flies.
var flies: Callable = Callable()

## Instance id -> its bot's GSSimVehicleMind, made by [method think].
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
## aim: Vector2 or null, fire: bool, leave: bool}. Without GameSpice Sim a bot does nothing.
# native-twin: GSSimVehicleMind.think
func think(bot: StringName, vehicle: Object, seat_id: StringName, delta: float) -> Dictionary:
	return ClassDB.class_call_static(&"GSSimVehicleMind", &"think", self, bot, vehicle, seat_id, delta) if ClassDB.class_exists(&"GSSimVehicleMind") else {"command": null, "aim": null, "fire": false, "leave": false}


func forget(instance_id: int) -> void:
	_driving.erase(instance_id)


func clear() -> void:
	_driving.clear()
