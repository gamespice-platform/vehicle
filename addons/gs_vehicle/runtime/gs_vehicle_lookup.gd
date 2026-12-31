@tool
extends GSSimVehicleSpawnerNode

## The lookup half of [GSVehicleSpawner]: which vehicles exist, whose they are, and what they cost.
## The spawner extends this; use the spawner.

## Getting in and getting out. Built here so a game has one to wire callbacks onto.
var ride: GSVehicleRide = null

## Instance id -> GSVehicleInstance.
var _vehicles: Dictionary = {}

## Owner id -> Array[int] of instance ids.
var _by_owner: Dictionary = {}

## Simulated seconds. Advanced by [method tick], never a wall clock.
var _now: float = 0.0


func get_vehicle(instance_id: int) -> GSVehicleInstance:
	var found: Variant = _vehicles.get(instance_id)
	return found if found is GSVehicleInstance else null


## The vehicle a node belongs to, or null. For a shot, or a "press use" trace.
func vehicle_for_node(node: Node) -> GSVehicleInstance:
	return GSSimVehicleView.vehicle_for_node(_vehicles, node)


## What [param rider_id] is riding in, or null.
func vehicle_of_rider(rider_id: StringName) -> GSVehicleInstance:
	return get_vehicle(ride.vehicle_id_of(rider_id))


## The nearest vehicle to [param point] with a free seat, within [param radius]: what a "press use to get in" prompt asks.
## Nearest rather than first, because a player standing between two cars means the one they are looking at,
## and nearest is the cheapest approximation of that which does not need their camera.
func nearest_free(point: Vector3, radius: float) -> GSVehicleInstance:
	return GSSimVehicleView.nearest_free(_vehicles, point, radius)


func world_count() -> int:
	return _vehicles.size()


func world_cost() -> int:
	return GSSimVehicleView.world_cost(_vehicles)


func owner_cost(owner_id: StringName) -> int:
	return GSSimVehicleView.owner_cost(_vehicles, _by_owner.get(owner_id))


## Every live vehicle. A copy, because callers walk it to decide what to remove.
func all_vehicles() -> Array[GSVehicleInstance]:
	var out: Array[GSVehicleInstance] = []
	out.assign(GSSimVehicleView.all_vehicles(_vehicles))
	return out


func vehicles_of(owner_id: StringName) -> Array[GSVehicleInstance]:
	var out: Array[GSVehicleInstance] = []
	out.assign(GSSimVehicleView.vehicles_of(_vehicles, _by_owner.get(owner_id)))
	return out


func now() -> float:
	return _now
