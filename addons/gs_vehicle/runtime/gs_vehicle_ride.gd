class_name GSVehicleRide
extends RefCounted

## Getting in and getting out. The half of a vehicle every game gets wrong.
##
## [b]The handover is the hard part, not the driving.[/b] A player in a vehicle is a
## player their controller must stop simulating, whose camera belongs to the vehicle,
## whose collision is the vehicle's, and who has to be put back [i]somewhere legal[/i]
## when they get out — with the vehicle possibly upside down, against a cliff, or moving
## at 30 m/s. Suspension has prior art in every engine; this does not, and it is where
## the bugs are.
##
## [b]Exit placement is a query, not a constant.[/b] A seat that carried "put them down
## here" as a fixed offset is a way through walls: park against a rock face and the
## offset is inside the rock. So a seat carries candidates in preference order, this
## sweeps a body-sized shape at each in turn, and [b]refuses the exit when none of them
## is free[/b]. Refusing is the correct answer. Every game that teleports the player
## anyway has this bug, and it is how players get outside a map.
##
## [b]What this addon does NOT know is what a rider is.[/b] Stopping a controller,
## moving a camera and hiding a mesh are the game's, and they arrive as callables. What
## this owns is the bookkeeping nobody can get right twice: who is in what, what their
## node's parent and collision were before, and where they may be put down.

## A rider got in.
signal entered(vehicle: GSVehicleInstance, rider_id: StringName, seat: GSVehicleSeat)

## A rider got out. [param at] is where they were put down.
signal exited(
	vehicle: GSVehicleInstance, rider_id: StringName, seat: GSVehicleSeat, at: Vector3
)

## An enter or exit was refused, and why. For telling the player.
##
## [b]Emitted rather than swallowed.[/b] "I pressed use and nothing happened" is the
## commonest complaint about vehicles and the reason is almost always one the player
## could have been told: the seat is taken, they are going too fast, there is a wall
## where they would have got out.
signal refused(rider_id: StringName, vehicle_id: StringName, reason: String)

## Called when a rider is seated: `func(rider_id, vehicle, seat) -> void`.
##
## Where a game stops its own controller, parents its camera and switches its input.
## GameSpice Vehicle cannot do any of that without naming GameSpice Player Controller, and naming it
## would make this addon fail to parse in a project that does not have it.
var on_seated: Callable = Callable()

## Called when a rider is put down: `func(rider_id, vehicle, seat, at) -> void`.
var on_unseated: Callable = Callable()

## Asked before anyone is seated: (rider_id, vehicle) -> String, why they may not get in, or
## "" to let them. A spawn pad's team restriction is one ([code]gs_vehicle_pads.gd[/code]).
var entry_check: Callable = Callable()

## Physics mask the exit sweep tests against.
var exit_mask: int = 1

## Whether this manager reparents rider nodes into their seats.
##
## [b]On, and a game that draws its riders differently turns it off.[/b] A first-person
## game with no visible body has nothing to reparent and would rather its player node
## stayed where it was; a third-person game needs the body to move with the vehicle, and
## reparenting is the only way that survives a vehicle rolling over.
var carry_rider_nodes: bool = true

## Rider id -> instance id of the vehicle they are in.
##
## The reverse index of [member GSVehicleInstance.occupants]. Both exist because both
## questions are asked constantly: "who is in this vehicle" when it explodes, and "what
## is this player in" on every frame of their own input.
var _rider_vehicle: Dictionary = {}

## Rider id -> what their node was before they got in, so it can be put back.
var _stowed: Dictionary = {}

var enter_count: int = 0
var exit_count: int = 0
var refusal_count: int = 0


# --- Getting in ---------------------------------------------------------------

## Puts [param rider_id] into [param vehicle]. An empty [param seat_id] takes any seat.
##
## [param rider_node] may be null for a game that does not carry rider nodes.
# hot-script: hook the native vehicle tick does this itself; the script is for an override or a seat change. Per-tick work here: WRITE IT IN RUST.
func enter(
	vehicle: GSVehicleInstance,
	rider_id: StringName,
	rider_node: Node3D = null,
	seat_id: StringName = &""
) -> GSResult:
	return GSSimVehicleRide.enter(self, vehicle, rider_id, rider_node, seat_id)


# --- Getting out --------------------------------------------------------------

## Takes [param rider_id] out of whatever they are in, if there is room to stand.
# hot-script: hook the native vehicle tick does this itself; the script is for an override or a seat change. Per-tick work here: WRITE IT IN RUST.
func exit(
	vehicle: GSVehicleInstance, rider_id: StringName, force: bool = false
) -> GSResult:
	return GSSimVehicleRide.exit(self, vehicle, rider_id, force)


## Whether anybody may get out of [param vehicle] right now.
# hot-script: hook the native vehicle tick does this itself; the script is for an override or a seat change. Per-tick work here: WRITE IT IN RUST.
func may_exit(
	vehicle: GSVehicleInstance, tunables: GSVehicleTunables = null
) -> GSResult:
	return GSSimVehicleRide.may_exit(vehicle, tunables)


## Where [param seat]'s rider would be put down, or a refusal.
##
## Sweeps the seat's candidates in order and returns the first with room. Public,
## because a game wants to grey out the "get out" prompt rather than let a player press
## it and be told no.
# hot-script: hook the native vehicle tick does this itself; the script is for an override or a seat change. Per-tick work here: WRITE IT IN RUST.
func find_exit_position(
	vehicle: GSVehicleInstance, seat: GSVehicleSeat
) -> GSResult:
	return GSSimVehicleRide.find_exit_position(self, vehicle, seat)


## The RIDs the exit sweep must ignore: the vehicle, and everybody in it.
##
## [b]Everybody in it, not only the vehicle.[/b] A rider whose collision was restored
## before the sweep would block their own exit, and a second passenger sitting where the
## first is about to stand would block theirs — which is a two-seater nobody can get out
## of, and it only happens with two people in it.
func _exclusions(vehicle: GSVehicleInstance) -> Array[RID]:
	return GSSimVehicleRide.exclusions(self, vehicle)


## Undoes the stow: puts the node back where it came from, at [param at].
func _eject(rider_id: StringName, at: Vector3) -> GSResult:
	return GSSimVehicleRide.eject(self, rider_id, at)


# --- Queries ------------------------------------------------------------------

## The instance id of what [param rider_id] is in, or 0.
func vehicle_id_of(rider_id: StringName) -> int:
	return int(_rider_vehicle.get(rider_id, 0))


func is_riding(rider_id: StringName) -> bool:
	return _rider_vehicle.has(rider_id)


func rider_count() -> int:
	return _rider_vehicle.size()


# hot-script: hook the native vehicle tick does this itself; the script is for an override or a seat change. Per-tick work here: WRITE IT IN RUST.
func _refuse(
	rider_id: StringName, vehicle_id: StringName, reason: String
) -> GSResult:
	return GSSimVehicleRide.refuse(self, rider_id, vehicle_id, reason)


func describe() -> Dictionary:
	return {
		"riding": _rider_vehicle.size(),
		"entered": enter_count,
		"exited": exit_count,
		"refused": refusal_count,
		"carries_nodes": carry_rider_nodes,
	}
