extends RefCounted

## The sections about people on foot: who a vehicle runs over, and how a bot walks to one.

const RunOver := preload("res://addons/gs_vehicle/runtime/gs_vehicle_run_over.gd")
const Walker := preload("res://addons/gs_vehicle/crew/gs_vehicle_walker.gd")

var t: Node


## A game's own rule for who is hit: the first one listed, wherever they stand.
class FirstListed extends RunOver:
	func _sweep(_inverse: Transform3D, _velocity: Vector3, _hull: AABB, _middle: Vector3, _ids: PackedInt64Array, _feet: PackedVector3Array, _delta: float) -> PackedInt32Array:
		return PackedInt32Array([0])


func _init(suite: Node) -> void:
	t = suite


func test_run_over() -> void:
	t._section("run over")

	var spawner: GSVehicleSpawner = t._spawner()
	var jeep: GSVehicleInstance = spawner.spawn(&"jeep", Vector3(400, 1, 0))
	var body := jeep.body()
	var box := jeep.hull()
	var nose := body.global_transform * Vector3(box.get_center().x, box.position.y, box.position.z - 0.1)
	var tail := body.global_transform * Vector3(box.get_center().x, box.position.y, box.end.z + 0.1)
	t._check(jeep.distance_to(nose) < 0.2 and jeep.distance_to(nose + Vector3.FORWARD * 5.0) > 4.9, "reach is measured from the hull, not the middle")

	var people: RefCounted = RunOver.new()
	var ids := PackedInt64Array([7, 8])
	var feet := PackedVector3Array([nose, tail])
	t._check(people.moving([jeep]).is_empty(), "a parked vehicle hurts nobody")
	body.linear_velocity = Vector3.FORWARD * 15.0
	var fast: Array[GSVehicleInstance] = people.moving([jeep])
	t._check(fast.size() == 1, "a fast one is looked at")
	t._check(people.step(fast, ids, feet, 0.016) == 1 and people.hit_ids[0] == 7, "the one in front is hit, the one behind is not", str(people.hit_ids))
	var slow_hit: float = people.hit_damage[0]
	t._check(slow_hit > 0.0 and people.hit_vehicles[0] == jeep.instance_id, "for some damage, by that vehicle")
	t._check(people.step(fast, ids, feet, 0.016) == 0, "once, not every tick")
	people.advance(1.0)
	body.linear_velocity = Vector3.FORWARD * 30.0
	t._check(people.step(fast, ids, feet, 0.016) == 1 and people.hit_damage[0] > slow_hit, "and faster hurts more")
	people.advance(1.0)
	people.spare(7, 2.0)
	t._check(people.step(fast, ids, feet, 0.016) == 0, "somebody just put out of a seat is spared")
	people.advance(3.0)
	var top := body.global_transform * Vector3(box.get_center().x, box.end.y, box.position.z + 0.2)
	t._check(people.step(fast, ids, PackedVector3Array([top, tail]), 0.016) == 0, "and so is somebody standing on it")
	body.linear_velocity = Vector3.FORWARD * 200.0
	var passed := nose + Vector3.BACK * 1.0
	t._check(people.step(fast, ids, PackedVector3Array([passed, tail]), 0.016) == 1, "a hull that moved metres in a tick still hits")
	var own := FirstListed.new()
	t._check(own.step(fast, ids, PackedVector3Array([tail + Vector3.BACK * 50.0, tail]), 0.016) == 1 and own.hit_ids[0] == 7, "a script with its own sweep is used, native or not")

	spawner.queue_free()
	t._done()


func test_walker() -> void:
	t._section("walking to a vehicle")

	var asked := [0]
	var answer := [PackedVector3Array([Vector3.ZERO, Vector3(5, 0, 0), Vector3(5, 0, 5)])]
	var walker: RefCounted = Walker.new()
	var goal := Vector3(0, 0, 5)
	t._check(walker.next(1, Vector3.ZERO, goal, 0.1) == goal, "with no nav it is the straight line")
	walker.clear()
	walker.path = func(_from: Vector3, _to: Vector3) -> Variant:
		asked[0] += 1
		return answer[0]
	t._check(walker.next(1, Vector3.ZERO, goal, 0.1) == Vector3(5, 0, 0), "a route's next corner is walked at, not the goal")
	t._check(walker.next(1, Vector3(4.6, 0, 0), goal, 0.1) == Vector3(5, 0, 5), "and the one after it once reached")
	t._check(walker.next(1, Vector3(5, 0, 4.8), goal, 0.1) == goal, "then the vehicle itself")
	t._check(asked[0] == 1, "on one search", str(asked[0]))
	walker.next(1, Vector3(5, 0, 4.8), goal + Vector3.RIGHT * 9.0, 1.0)
	t._check(asked[0] == 2, "and another when the vehicle drives off")
	answer[0] = null
	walker.forget(1)
	t._check(walker.next(1, Vector3.ZERO, goal, 0.1) == goal, "a host with no time for a search costs a moment")
	walker.next(1, Vector3.ZERO, goal, 0.2)
	t._check(asked[0] == 4, "and is asked again soon", str(asked[0]))

	t._done()


## The script and gs-sim give the same hits and the same walk, bit for bit. Skipped checks pass without gs-sim.
func test_people_parity() -> void:
	t._section("people: script and native agree")

	var spawner: GSVehicleSpawner = t._spawner()
	var jeep: GSVehicleInstance = spawner.spawn(&"jeep", Vector3(400, 1, 0))
	var body := jeep.body()
	body.rotation = Vector3(0.1, 0.7, -0.05)
	var random := RandomNumberGenerator.new()
	random.seed = 7
	var ids := PackedInt64Array()
	var feet := PackedVector3Array()
	for i in 400:
		ids.append(1000 + i)
		feet.append(body.global_transform * Vector3(random.randf_range(-3, 3), random.randf_range(-3, 3), random.randf_range(-6, 6)))
	var rows: Array[String] = []
	var hits := [0]
	for native in [false, true]:
		RunOver.native = native
		var people: RefCounted = RunOver.new()
		var row := ""
		random.seed = 11
		for tick in 40:
			body.linear_velocity = Vector3(random.randf_range(-30, 30), random.randf_range(-2, 2), random.randf_range(-30, 30))
			people.advance(0.2)
			hits[0] += people.step([jeep] as Array[GSVehicleInstance], ids, feet, 0.016)
			row += var_to_str(people.hit_ids) + var_to_str(people.hit_damage.to_byte_array()) + var_to_str(people.hit_vehicles)
		rows.append(row)
	RunOver.native = true
	t._check(rows[0] == rows[1] and hits[0] > 0, "the same people for the same damage", str(hits[0]))

	var walks: Array[String] = []
	for native in [false, true]:
		Walker.native = native
		var walker: RefCounted = Walker.new()
		var asked := [0]
		walker.path = func(from: Vector3, to: Vector3) -> Variant:
			asked[0] += 1
			if asked[0] % 5 == 0:
				return null
			return PackedVector3Array([from.lerp(to, 0.25), from.lerp(to, 0.6) + Vector3(0, 0.3, 0), to])
		random.seed = 13
		var at := Vector3.ZERO
		var goal := Vector3(12, 0, 9)
		var row := ""
		for tick in 600:
			if tick % 90 == 0:
				goal = Vector3(random.randf_range(-20, 20), random.randf_range(-1, 1), random.randf_range(-20, 20))
			var towards: Vector3 = walker.next(3, at, goal, 1.0 / 60.0)
			at = at.move_toward(towards, 0.2)
			if tick % 250 == 249:
				walker.forget(3)
			row += var_to_str(towards)
		walks.append(row + str(asked[0]))
	Walker.native = true
	t._check(walks[0] == walks[1], "the same corners on the same searches")

	spawner.queue_free()
	t._done()
