@tool
class_name GSVehicleSpawner
extends "gs_vehicle_lookup.gd"

## Spawns, drives, seats and removes vehicles. The node a game with vehicles adds.
##
## [b]Server-authoritative, and a vehicle is not predicted.[/b] The same decision
## GameSpice Props and GameSpice NPC make, and here it costs the most: it is the [i]driver's own
## input[/i] going round trip, which is exactly what prediction exists to hide.
##
## It was considered properly and rejected anyway. A vehicle is a rigid body with a
## contact solver under it; the solver's iteration order, island membership and the last
## bits of every float differ between two machines, so two runs of the same drive
## diverge in a second or two. A predicted vehicle is therefore a corrected vehicle, and
## a correction on something a player is steering reads far worse than latency does:
## latency is a delay, and a correction is the vehicle moving somewhere the player did
## not put it.
##
## [b]What IS honest is smoothing.[/b] A driver's client can interpolate the replicated
## transform toward where it is going, which hides the snapshot rate without inventing
## any physics. That is the game's to do in its renderer, and it is why
## [GSVehicleNetSync] marks the transform interpolated.
##
## [codeblock]
## var vehicles := GSVehicleSpawner.new()
## vehicles.catalogue = catalogue
## vehicles.world_ref = GSNodeRef.of_path(^"../World")
## vehicles.authoritative = true
## add_child(vehicles)
##
## var jeep := vehicles.spawn(&"jeep", at, &"alice")
## vehicles.ride.enter(jeep, &"alice", alice_node)
##
## # Every simulated tick:
## vehicles.set_command(jeep.instance_id, &"alice", command)
## vehicles.tick(delta)
## [/codeblock]

const CHANNEL := "vehicle"
## Below this forward speed, in m/s, an empty vehicle on wheels is braked.
const PARK_SPEED := 2.0

signal spawned(vehicle: GSVehicleInstance)

## A vehicle left the world. [param reason] is one of the REASON_* constants.
signal removed(vehicle: GSVehicleInstance, reason: StringName)

## It was destroyed. Fired before [signal removed], while the node still exists.
signal destroyed(vehicle: GSVehicleInstance, by: StringName)

signal refused(owner_id: StringName, vehicle_id: StringName, reason: String)

const REASON_DESTROYED := &"destroyed"
const REASON_LEFT := &"left"
const REASON_CLEANUP := &"cleanup"
const REASON_ADMIN := &"admin"

## Set in [member GSVehicleInstance.meta] on a vehicle whose node came from
## [method adopt] rather than from [method spawn].
const META_ADOPTED := &"gs_vehicle_adopted"

@export_group("Content")

@export var catalogue: GSVehicleCatalogue = null

@export_group("Limits")

## Most vehicles in the world at once, counted in [member GSVehicleDef.cost].
## 0 = unlimited.
@export_range(0, 1000, 1) var world_budget: int = 40

## Most one player may have out at once. 0 = unlimited.
@export_range(0, 100, 1) var per_player_budget: int = 4

## Seconds between one player's spawns. 0 = no wait.
@export_range(0.0, 60.0, 0.1) var spawn_interval: float = 1.0

## Whether a player's vehicles are removed when they leave.
##
## [b]Off by default, and the opposite of GameSpice Props'.[/b] A prop is a thing somebody
## built and a vehicle is a thing somebody parked, usually with other people in it —
## removing it when the driver disconnects deletes the car three passengers are riding
## in. A server that wants the other behaviour turns this on.
@export var clean_up_on_leave: bool = false

@export_group("Wiring")

## Where spawned vehicles are added. Defaults to this node.
@export var world_ref: GSNodeRef = null

@export_group("Role")

## Whether this spawner may actually create vehicles. False on a client.
@export var authoritative: bool = false

## Owner id -> simulated seconds when they last spawned one.
var _last_spawn: Dictionary = {}

var _world: Node = null

var spawn_count: int = 0
var refusal_count: int = 0
var destroy_count: int = 0


func _init() -> void:
	# Built in `_init` rather than in `_ready`, because a host wires `on_seated` onto it
	# straight after `new()` and before `add_child` — which is the order every example
	# in this family is written in, and a null there is a crash in the host's own setup.
	ride = GSVehicleRide.new()
	_fleet = _batch.make_fleet(self)


func _ready() -> void:
	if Engine.is_editor_hint():
		return

	if catalogue == null:
		GSLog.warn(CHANNEL, "the vehicle spawner has no catalogue", {})


## One simulated tick: every vehicle applies the command it is holding.
##
## Called by the game's simulation at the game's fixed rate, exactly as GameSpice NPC's
## spawner and GameSpice Match are — so handling does not change with the frame rate and a
## headless suite can drive a thousand ticks in no time at all.
func tick(delta: float) -> void:
	if not authoritative:
		return

	_now += delta
	_stepping = true
	_run_deferred()

	# A copy, because a chassis may destroy its own vehicle — running out of fuel, or
	# an explosion — and removing from the dictionary being iterated skips every other
	# one.
	var ids: Array = _vehicles.keys()

	# The stock ones in one native call; it answers with the ones that are the script's.
	if _fleet != null and _batch.is_native():
		ids = _fleet.tick(_vehicles, delta)

	for id: int in ids:
		var found: Variant = _vehicles.get(id)

		if not (found is GSVehicleInstance):
			continue

		var vehicle: GSVehicleInstance = found

		if not vehicle.is_alive() or vehicle.chassis == null:
			continue

		_batch.drive(vehicle.chassis as GSVehicleChassis, _command_for(vehicle, delta), delta)

	_batch.flush(delta)
	_stepping = false


## The command [param vehicle] is driven by this tick; null for nobody's.
# hot-script: picks one command per vehicle; the drive it feeds is native
func _command_for(vehicle: GSVehicleInstance, delta: float) -> GSVehicleCommand:
	# A vehicle with nobody driving it still gets a tick: it has to coast, roll down
	# hills and be stopped by its own brakes. Skipping empty vehicles is what gives a
	# parked car that ignores gravity on a slope.
	if vehicle.driver() != &"":
		return vehicle.command

	# An autopilot only drives what nobody is driving. A person in the seat wins,
	# because a passenger climbing into a convoy lorry taking it over is the only
	# behaviour that does not need explaining to a player.
	if vehicle.autopilot != null:
		return vehicle.autopilot.drive(vehicle, delta)

	# Nobody aboard and all but still: the foot brake holds it, or a motorcycle left on
	# a slope rolls until it finds the sea. One still moving coasts.
	if (vehicle.chassis as GSVehicleChassis).parks_on_brake() and absf(vehicle.forward_speed()) < PARK_SPEED:
		return _parked

	return null


## Hands a vehicle the driver's latest input.
##
## Refused when [param rider_id] is not the one driving, on the server, on every
## command — a client is a program the player can edit, and a passenger who could send
## a throttle would be driving from the back seat.
func set_command(
	instance_id: int, rider_id: StringName, command: GSVehicleCommand
) -> GSResult:
	var vehicle := get_vehicle(instance_id)

	if vehicle == null or not vehicle.is_alive():
		return GSResult.fail(GSError.CODE_STATE, "That vehicle is not there.")

	if vehicle.driver() != rider_id:
		return GSResult.fail(
			GSError.CODE_FORBIDDEN, "You are not driving that vehicle."
		)

	vehicle.command = command

	if command != null and command.exit_requested:
		# Acted on here rather than left to the game, because the exit rules and the
		# placement sweep are this addon's and a game that had to remember to check
		# `exit_requested` is a game where one code path forgets.
		command.exit_requested = false

		# The placement sweep is a space query, which may only run in the physics step;
		# a request arrives between ticks, so it waits for the next one. The refusal, if
		# any, comes from the ride's `refused` signal as it always did.
		if not _stepping:
			_deferred.append({"kind": &"exit", "id": instance_id, "rider": rider_id})
			return GSResult.success(null)

		return ride.exit(vehicle, rider_id)

	return GSResult.success(null)


## Spawns one vehicle. Null on refusal, with [signal refused] emitted.
func spawn(
	vehicle_id: StringName,
	at: Vector3,
	owner_id: StringName = &"",
	orientation: Basis = Basis.IDENTITY,
	entitlements: Callable = Callable()
) -> GSVehicleInstance:
	if not authoritative:
		_refuse(owner_id, vehicle_id, "This client may not spawn vehicles.")
		return null

	if catalogue == null:
		_refuse(owner_id, vehicle_id, "This server has no vehicle catalogue.")
		return null

	var def := catalogue.get_vehicle(vehicle_id)

	if def == null or not def.enabled:
		_refuse(owner_id, vehicle_id, "No such vehicle.")
		return null

	if def.entitlement != &"" and entitlements.is_valid():
		if not bool(entitlements.call(def.entitlement)):
			_refuse(owner_id, vehicle_id, "You do not have that vehicle.")
			return null

	var allowed := may_spawn(def, owner_id)

	if not allowed.ok:
		_refuse(owner_id, vehicle_id, allowed.error.message)
		return null

	if not ResourceLoader.exists(def.scene_path):
		# Distinguished from "no such vehicle" because the two need different fixes:
		# this one is a pack that is not mounted.
		_refuse(owner_id, vehicle_id, "That vehicle's content is not loaded here.")
		return null

	var scene: Resource = load(def.scene_path)

	if not (scene is PackedScene):
		_refuse(owner_id, vehicle_id, "That vehicle's scene is not a PackedScene.")
		return null

	var resolved := _resolve_world()

	if not resolved.ok:
		_refuse(owner_id, vehicle_id, resolved.error.message)
		return null

	var node := (scene as PackedScene).instantiate()

	if not (node is Node3D):
		node.queue_free()
		_refuse(owner_id, vehicle_id, "That vehicle's scene is not a Node3D.")
		return null

	var body := node as Node3D
	body.global_transform = Transform3D(orientation, at)

	(resolved.value as Node).add_child(body)

	return _register(body, def, owner_id)


## Takes over a body somebody else created, and makes it a vehicle.
##
## [b]For a game whose things are already spawned by something else.[/b] game-playlot
## is the case this exists for: everything in that world is a [code]GSPropInstance[/code]
## so that it counts against a budget, can be undone, goes when its owner leaves, and can
## be picked up by a physics gun — and a car a gravity gun cannot punt is not a sandbox
## car. Its prop spawner has already loaded the scene and put the body in the world by
## the time anything knows the definition, so [method spawn] cannot be the entry point
## there without a second body being created and thrown away.
##
## Everything after the instantiate is identical, which is why [method spawn] is written
## in terms of this rather than the two being kept in step by hand.
##
## [b]The budget and the cooldown are still checked.[/b] A host with its own budget is
## welcome to have one — playlot does — but a vehicle registered here still occupies
## a seat in this spawner's world count, and skipping [method may_spawn] would make
## [member world_budget] a number that silently means nothing on exactly the deployment
## this method exists for.
##
## The node is NOT reparented and NOT moved: whoever created it has already decided
## where it goes. Null on refusal, with [signal refused] emitted.
func adopt(
	body: Node3D,
	vehicle_id: StringName,
	owner_id: StringName = &"",
	entitlements: Callable = Callable()
) -> GSVehicleInstance:
	if not authoritative:
		_refuse(owner_id, vehicle_id, "This client may not spawn vehicles.")
		return null

	if body == null or not is_instance_valid(body):
		_refuse(owner_id, vehicle_id, "There is no body to adopt.")
		return null

	if catalogue == null:
		_refuse(owner_id, vehicle_id, "This server has no vehicle catalogue.")
		return null

	var def := catalogue.get_vehicle(vehicle_id)

	if def == null or not def.enabled:
		_refuse(owner_id, vehicle_id, "No such vehicle.")
		return null

	if def.entitlement != &"" and entitlements.is_valid():
		if not bool(entitlements.call(def.entitlement)):
			_refuse(owner_id, vehicle_id, "You do not have that vehicle.")
			return null

	var allowed := may_spawn(def, owner_id)

	if not allowed.ok:
		_refuse(owner_id, vehicle_id, allowed.error.message)
		return null

	# Refused rather than registered twice: two chassis would write engine force onto one
	# rigid body every tick, a car with twice the power its tunables say.
	if _vehicles.has(body.get_instance_id()):
		_refuse(owner_id, vehicle_id, "That body is already a vehicle.")
		return null

	var vehicle := _register(body, def, owner_id)

	if vehicle != null:
		# Recorded so [method remove] does not free a node this spawner did not create: the
		# host owns its lifetime, and freeing from both ends leaves listeners a dead node.
		vehicle.meta[META_ADOPTED] = true

	return vehicle


## The half of a spawn that is not "make the node": bookkeeping, chassis, announcement.
func _register(
	body: Node3D, def: GSVehicleDef, owner_id: StringName
) -> GSVehicleInstance:
	var vehicle := GSVehicleInstance.new()
	vehicle.def = def
	vehicle.node = body
	vehicle.instance_id = body.get_instance_id()
	vehicle.owner_id = owner_id
	vehicle.spawned_at = _now
	vehicle.health = def.max_health

	_vehicles[vehicle.instance_id] = vehicle

	if not _by_owner.has(owner_id):
		_by_owner[owner_id] = []

	(_by_owner[owner_id] as Array).append(vehicle.instance_id)

	_last_spawn[owner_id] = _now
	spawn_count += 1

	var built := attach_chassis(vehicle)

	if not built.ok:
		# The vehicle still exists, for GameSpice NPC's reason: deleting it would hide which
		# scene was wrong. A car that will not drive is a thing an operator can see and
		# name, and the warning beside it says what to fix.
		GSLog.warn(CHANNEL, "a vehicle spawned without a chassis", {
			"vehicle": String(def.id),
			"why": built.error.message,
		})

	spawned.emit(vehicle)

	return vehicle


## Whether [param owner_id] may spawn one more of [param def] right now.
func may_spawn(def: GSVehicleDef, owner_id: StringName = &"") -> GSResult:
	if spawn_interval > 0.0 and _last_spawn.has(owner_id):
		var elapsed := _now - float(_last_spawn[owner_id])

		if elapsed < spawn_interval:
			return GSResult.fail(
				GSError.CODE_RATE_LIMITED,
				"Slow down.",
				"%.2f s of %.2f s" % [elapsed, spawn_interval]
			)

	if world_budget > 0 and world_cost() + def.cost > world_budget:
		return GSResult.fail(
			GSError.CODE_QUOTA,
			"The server is at its vehicle limit.",
			"%d of %d" % [world_cost(), world_budget]
		)

	if per_player_budget > 0:
		var mine := owner_cost(owner_id)

		if mine + def.cost > per_player_budget:
			return GSResult.fail(
				GSError.CODE_QUOTA,
				"You are at your vehicle limit.",
				"%d of %d" % [mine, per_player_budget]
			)

	return GSResult.success(null)


## Builds and binds the chassis a definition asks for, loaded by path when it names one (a
## `class_name` cannot be resolved inside a mounted pack, see [GSVehicleChassis]).
func attach_chassis(vehicle: GSVehicleInstance) -> GSResult:
	if vehicle == null or vehicle.def == null:
		return GSResult.fail(GSError.CODE_INVALID, "No vehicle to build a chassis for.")

	var def := vehicle.def
	var chassis: GSVehicleChassis = null

	if def.chassis_script_path != "":
		if not ResourceLoader.exists(def.chassis_script_path):
			return GSResult.fail(
				GSError.CODE_IO, "That chassis script is not here.",
				def.chassis_script_path
			)

		var script: Resource = load(def.chassis_script_path)

		if not (script is GDScript):
			return GSResult.fail(
				GSError.CODE_INVALID, "That chassis is not a GDScript.",
				def.chassis_script_path
			)

		var made: Variant = (script as GDScript).new()

		if not (made is GSVehicleChassis):
			return GSResult.fail(
				GSError.CODE_INVALID,
				"A chassis must extend gs_vehicle_chassis.gd.",
				def.chassis_script_path
			)

		chassis = made
	else:
		match def.kind:
			GSVehicleDef.Kind.WHEELED:
				chassis = GSVehicleWheeled.new()
			GSVehicleDef.Kind.HOVER:
				chassis = GSVehicleHover.new()
			GSVehicleDef.Kind.CUSTOM:
				# Driven by the game entirely. GameSpice Vehicle keeps the seats and the
				# bookkeeping and touches nothing else, which is the whole meaning of
				# the kind — so this is a success with no chassis, not a failure.
				return GSResult.success(null)

	var bound := chassis.bind(vehicle, def.tuning())

	if not bound.ok:
		return bound

	vehicle.chassis = chassis

	# A chassis that can crash says so; only the spawner may take health off. The id, never the vehicle, is captured.
	if chassis.has_signal(&"impacted"):
		var id := vehicle.instance_id
		chassis.connect(&"impacted", func(_speed: float, amount: float) -> void: damage(id, amount, &"crash"))

	return GSResult.success(chassis)


func _refuse(owner_id: StringName, vehicle_id: StringName, reason: String) -> void:
	refusal_count += 1
	refused.emit(owner_id, vehicle_id, reason)


## Hurts a vehicle. Returns how much health it actually lost.
##
## A definition with `max_health` of 0 is indestructible and takes none — which is a
## real answer a sandbox wants, not an oversight.
func damage(instance_id: int, amount: float, by: StringName = &"") -> float:
	var vehicle := get_vehicle(instance_id)

	if not authoritative or vehicle == null or not vehicle.is_alive():
		return 0.0

	if not vehicle.is_destructible() or amount <= 0.0:
		return 0.0

	var before := vehicle.health
	vehicle.health = maxf(vehicle.health - amount, 0.0)

	if vehicle.health <= 0.0:
		destroy(instance_id, by)

	return before - vehicle.health


## Destroys a vehicle, putting everybody in it on the ground first.
##
## With riders aboard and outside the physics step the work waits for the next tick (the
## evacuation sweeps the space); the return value still says it will happen.
func destroy(instance_id: int, by: StringName = &"") -> bool:
	var vehicle := get_vehicle(instance_id)

	if vehicle == null or not vehicle.alive:
		return false

	if not _stepping and not vehicle.is_empty():
		if _is_queued(&"destroy", instance_id):
			return true

		_deferred.append({"kind": &"destroy", "id": instance_id, "by": by})
		return true

	return _destroy_now(vehicle, instance_id, by)


func _destroy_now(vehicle: GSVehicleInstance, instance_id: int, by: StringName) -> bool:
	vehicle.health = 0.0
	destroy_count += 1

	# Everybody out BEFORE the node is freed, and forced, because there may be no room
	# to stand — a vehicle usually explodes somewhere awkward. A rider left in a freed
	# vehicle is a player whose node is parented to nothing: invisible, unkillable, and
	# unable to enter another vehicle for the rest of the round, with no error anywhere.
	_evacuate(vehicle)

	destroyed.emit(vehicle, by)

	return remove(instance_id, REASON_DESTROYED)


func _evacuate(vehicle: GSVehicleInstance) -> void:
	# Copied, because `exit` erases from `occupants` and iterating a dictionary while
	# erasing from it skips entries.
	var riders: Array = vehicle.occupants.values().duplicate()

	for rider in riders:
		ride.exit(vehicle, StringName(rider), true)


## True while [method tick] runs, which is the only time the exit sweep may query the space.
var _stepping := false

var _batch := GSVehicleBatch.new()
var _fleet: RefCounted = null
var _parked := GSVehicleCommand.make(0.0, 0.0, 1.0)

## Exits, destructions and removals that arrived between ticks, in arrival order.
var _deferred: Array[Dictionary] = []


## How many requests wait for the next tick.
func pending_count() -> int:
	return _deferred.size()


func _is_queued(kind: StringName, instance_id: int) -> bool:
	for entry in _deferred:
		if entry["kind"] == kind and entry["id"] == instance_id:
			return true

	return false


func _run_deferred() -> void:
	if _deferred.is_empty():
		return  # the usual tick: nothing queued, so no fresh queue either
	var work := _deferred
	_deferred = []

	for entry in work:
		var instance_id: int = entry["id"]
		var vehicle := get_vehicle(instance_id)

		if vehicle == null or not vehicle.is_alive():
			continue

		match entry["kind"]:
			&"exit":
				var _res := ride.exit(vehicle, StringName(entry["rider"]))
			&"destroy":
				var _done := _destroy_now(vehicle, instance_id, StringName(entry["by"]))
			&"remove":
				var _gone := _remove_now(vehicle, instance_id, StringName(entry["reason"]))


func remove(instance_id: int, reason: StringName = REASON_ADMIN) -> bool:
	if not authoritative:
		return false

	var found: Variant = _vehicles.get(instance_id)

	if not (found is GSVehicleInstance):
		return false

	var vehicle: GSVehicleInstance = found

	if not _stepping and not vehicle.is_empty():
		if not _is_queued(&"remove", instance_id):
			_deferred.append({"kind": &"remove", "id": instance_id, "reason": reason})

		return true

	return _remove_now(vehicle, instance_id, reason)


func _remove_now(vehicle: GSVehicleInstance, instance_id: int, reason: StringName) -> bool:

	if not vehicle.is_empty():
		_evacuate(vehicle)

	_vehicles.erase(instance_id)

	if _by_owner.has(vehicle.owner_id):
		(_by_owner[vehicle.owner_id] as Array).erase(instance_id)

	# Announced BEFORE the node is freed, so a listener holding a reference can let go
	# while it still exists.
	removed.emit(vehicle, reason)

	# Marked dead immediately, which is not the same as freeing the node: `queue_free`
	# is deferred and `is_instance_valid` stays true for the rest of the frame.
	vehicle.alive = false
	_unbind(vehicle)

	if vehicle.node != null and is_instance_valid(vehicle.node) and not is_adopted(vehicle):
		vehicle.node.queue_free()

	return true


## Breaks the reference between a vehicle and the chassis driving it. BOTH ends.
##
## [b]A [GSVehicleInstance] holds its chassis and the chassis holds the vehicle, and two
## [RefCounted]s pointing at each other are never collected.[/b] GDScript frees a
## [RefCounted] when its count reaches zero and has no cycle collector, so a pair that
## refers to each other survives the spawner, the game and the scene tree — and takes its
## definition, its tunables, its seats and its last command with it. Measured in
## game-buses-from-hell: 61 leaked objects and 8 leaked resources at exit, growing by one
## world's worth every time a suite built another one, with every `remove` path looking
## correct because [member GSVehicleInstance.chassis] WAS being cleared. It is the other
## half of the pair that kept it alive.
##
## Called from [method remove] and from [method _exit_tree], because a spawner that is
## simply freed never removes anything.
func _unbind(vehicle: GSVehicleInstance) -> void:
	if vehicle == null:
		return

	if vehicle.chassis != null:
		# Through `set`, because a chassis is typed [RefCounted] here: GameSpice Vehicle's own
		# rule is that a delivered chassis extends this by PATH, so the property is not
		# reachable by name on the static type.
		vehicle.chassis.set("vehicle", null)

	vehicle.chassis = null
	# The autopilot holds no back-reference today, and clearing it is what stops that
	# being an assumption the next driver has to know about.
	vehicle.autopilot = null


## Everything still bound when the spawner goes away.
##
## A game is torn down by freeing its nodes, not by removing its vehicles one at a time:
## a round ends, a module unloads, a suite frees a world. Every one of those drops the
## spawner's own table without ever calling [method remove], which is exactly the path
## that leaked.
func _exit_tree() -> void:
	for id in _vehicles:
		var vehicle: Variant = _vehicles[id]

		if vehicle is GSVehicleInstance:
			_unbind(vehicle)


## Whether this vehicle's node was created by somebody else. See [method adopt].
static func is_adopted(vehicle: GSVehicleInstance) -> bool:
	return vehicle != null and bool(vehicle.meta.get(META_ADOPTED, false))


func clear_owner(owner_id: StringName, reason: StringName = REASON_CLEANUP) -> int:
	var found: Variant = _by_owner.get(owner_id)

	if not (found is Array):
		return 0

	# Copied before iterating: remove() mutates this array.
	var ids: Array = (found as Array).duplicate()
	var count := 0

	for id in ids:
		if remove(int(id), reason):
			count += 1

	_by_owner.erase(owner_id)
	_last_spawn.erase(owner_id)

	return count


func clear_all(reason: StringName = REASON_ADMIN) -> int:
	var ids: Array = _vehicles.keys()
	var count := 0

	for id in ids:
		if remove(int(id), reason):
			count += 1

	return count


## Called by the host when a player disconnects.
func owner_left(owner_id: StringName) -> int:
	if not clean_up_on_leave:
		# Disowned but kept, which is the default: removing a disconnected player's
		# vehicle deletes the car three passengers are riding in.
		_by_owner.erase(owner_id)
		_last_spawn.erase(owner_id)
		return 0

	return clear_owner(owner_id, REASON_LEFT)


func _resolve_world() -> GSResult:
	if world_ref == null:
		return GSResult.success(self)

	if _world != null and is_instance_valid(_world):
		return GSResult.success(_world)

	var resolved := world_ref.resolve(self)

	if not resolved.ok:
		return resolved.wrap("Could not find where to put spawned vehicles.")

	_world = resolved.value

	return GSResult.success(_world)


func describe() -> Dictionary:
	return {
		"authoritative": authoritative,
		"vehicles": _vehicles.size(),
		"cost": world_cost(),
		"budget": world_budget,
		"spawned": spawn_count,
		"destroyed": destroy_count,
		"refused": refusal_count,
		"ride": ride.describe() if ride != null else {},
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()

	out.append("vehicles     %d (%d of %d cost)" % [
		_vehicles.size(), world_cost(), world_budget
	])
	out.append("riders       %d" % (ride.rider_count() if ride != null else 0))
	out.append("spawned %d  destroyed %d  refused %d" % [
		spawn_count, destroy_count, refusal_count
	])

	for id in _vehicles:
		var vehicle: GSVehicleInstance = _vehicles[id]
		out.append("  %-16s %s, %d aboard, %.1f m/s" % [
			String(vehicle.def.id),
			String(vehicle.owner_id) if vehicle.owner_id != &"" else "map",
			vehicle.occupant_count(),
			vehicle.speed(),
		])

	return out
