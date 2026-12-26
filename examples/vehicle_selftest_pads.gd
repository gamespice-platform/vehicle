extends RefCounted

## The spawn pad and vehicle provider sections of the suite.

const Pads := preload("res://addons/gs_vehicle/runtime/gs_vehicle_pads.gd")
const Providers := preload("res://addons/gs_vehicle/core/gs_vehicle_providers.gd")
const Textures := preload("res://addons/gs_vehicle/client/gs_vehicle_textures.gd")

var t: Node


func _init(suite: Node) -> void:
	t = suite


func test_providers() -> void:
	t._section("vehicle providers")

	var found := Providers.providers("res://fixtures/providers")
	t._check(found.size() == 2 and found[0]["name"] == "alpha", "every provider folder is found, by name", str(found))

	var cat := Providers.catalogue("res://fixtures/providers")
	t._check(cat.size() == 2 and cat.has(&"tank") and cat.has(&"jet"), "their catalogues are one")
	t._check(cat.get_vehicle(&"tank").scene_path == "res://fixtures/car.tscn", "and an id used twice stays with the first")
	t._check(Providers.credits("res://fixtures/providers") == ["alpha"], "with their credits")
	t._check(Providers.catalogue("res://fixtures/nothing").size() == 0, "no provider is an empty catalogue, not an error")
	t._check(range(5).map(Textures.for_setting) == ["low", "medium", "high", "ultra", "very_high"],
		"every texture tier has a quality setting, and a saved 3 is still ultra")

	t._done()


func test_pads() -> void:
	t._section("spawn pads")

	var spawner: GSVehicleSpawner = t._spawner()
	spawner.per_player_budget = 4
	var pads: Node = Pads.new()
	pads.spawner = spawner
	pads.team_of = func(rider: StringName) -> String: return "red" if rider == &"alice" else "blue"
	t._world.add_child(pads)

	var one := {"id": "a", "vehicle": "jeep", "pos": [200, 1, 0], "yaw": 90, "team": "red", "respawn_sec": 2, "abandon_sec": 3}
	var two := {"id": "b", "vehicle": "jeep", "pos": [220, 1, 0]}
	pads.apply([one, two, {"vehicle": "jeep"}])
	pads.step(0.5)
	t._check(pads.pads().size() == 2 and spawner.world_count() == 0, "disabled pads spawn nothing, and a pad with no id is dropped")

	pads.set_enabled(true)
	pads.step(0.5)
	var jeep: GSVehicleInstance = pads.vehicle_of("a")
	t._check(jeep != null and pads.vehicle_of("b") != null, "enabled, each pad fills, whatever the per-player budget")
	t._check(jeep != null and absf(jeep.body().global_basis.get_euler().y - PI * 0.5) < 0.01, "facing its yaw")

	t._check(not spawner.ride.enter(jeep, &"bob").ok, "another team is refused")
	t._check(spawner.ride.enter(jeep, &"alice").ok, "the pad's team gets in")

	jeep.body().global_position = Vector3(200, 1, 30)
	pads.step(10.0)
	t._check(pads.vehicle_of("a") == jeep, "an occupied vehicle is never abandoned")
	spawner.ride.exit(jeep, &"alice", true)
	jeep.body().global_position = Vector3(200, 1, 30)
	pads.step(2.0)
	t._check(pads.vehicle_of("a") == jeep, "an empty one away from the pad is given its time")
	pads.step(2.0)
	t._check(pads.vehicle_of("a") == null, "and then taken back")
	pads.step(0.5)
	t._check(pads.vehicle_of("a") != null, "with a new one on the pad")

	spawner.destroy(pads.vehicle_of("a").instance_id)
	pads.step(1.0)
	t._check(pads.vehicle_of("a") == null, "a destroyed vehicle is not replaced at once")
	pads.step(1.5)
	t._check(pads.vehicle_of("a") != null, "but after respawn_sec")

	var kept: GSVehicleInstance = pads.vehicle_of("b")
	var moved := one.duplicate()
	moved["pos"] = [200, 1, 10]
	pads.apply([moved, two])
	pads.step(0.0)
	var stood: Vector3 = pads.vehicle_of("a").position() - Vector3(200, 1, 10)
	t._check(Vector2(stood.x, stood.z).length() < 0.5, "a moved pad refills at its new place")
	var under := INF
	for child: Node in pads.vehicle_of("a").node.get_children():
		if child is VehicleWheel3D:
			under = minf(under, stood.y + child.position.y - child.wheel_radius)
	t._check(under >= 0.0 and under < 0.6, "with its tyres on the pad, not its middle", str(under))
	t._check(pads.vehicle_of("b") == kept, "and an untouched one keeps its vehicle")
	pads.apply([moved])
	t._check(pads.vehicle_of("b") == null and not kept.is_alive(), "a deleted pad takes its empty vehicle with it")

	pads.set_enabled(false)
	t._check(pads.vehicle_of("a") == null, "disabling removes the pads' vehicles")
	pads.free()
	spawner.queue_free()
	t._done()


const ONE := {"id": "a", "vehicle": "jeep", "pos": [240, 1, 0], "yaw": 90, "team": "red", "respawn_sec": 2, "abandon_sec": 3}
const TWO := {"id": "b", "vehicle": "jeep", "pos": [260, 1, 0]}


func test_pads_edited() -> void:
	t._section("spawn pads under an edit")

	var spawner: GSVehicleSpawner = t._spawner()
	var pads: Node = Pads.new()
	pads.spawner = spawner
	t._world.add_child(pads)
	pads.set_enabled(true)

	_moved_while_driven(pads, spawner)
	await _blocked_then_clear(pads)
	_put_back(pads, spawner)
	_bad_data(pads)
	_scaled(pads, spawner)
	_random(pads, spawner)

	pads.free()
	spawner.queue_free()
	t._done()


func _moved_while_driven(pads: Node, spawner: GSVehicleSpawner) -> void:
	pads.apply([ONE])
	pads.step(0.5)
	var driven: GSVehicleInstance = pads.vehicle_of("a")
	spawner.ride.enter(driven, &"alice")
	var moved := ONE.duplicate()
	moved["pos"] = [240, 1, 20]
	pads.apply([moved])
	pads.step(10.0)
	t._check(driven.is_alive() and pads.vehicle_of("a") != null and pads.vehicle_of("a") != driven,
		"a driven vehicle stays with its driver when its pad moves, and the pad refills")
	var strays: Array = pads.strays()
	t._check(strays.size() == 1 and strays[0]["vehicle"] == String(driven.def.id) and pads.vehicle_of(strays[0]["id"]) == driven,
		"and a host that mirrors the pads can still find it")
	spawner.ride.exit(driven, &"alice", true)
	pads.step(2.0)
	t._check(driven.is_alive(), "left, it is given its time")
	pads.step(2.0)
	t._check(not driven.is_alive() and spawner.world_count() == 1, "and then goes: no vehicle without a pad is left behind")
	t._check(pads.strays().is_empty() and pads.vehicle_of(strays[0]["id"]) == null, "nor listed")

	var over: GSVehicleInstance = pads.vehicle_of("a")
	over.body().global_basis = Basis(Vector3.FORWARD, PI)
	pads.step(4.0)
	t._check(not over.is_alive(), "an overturned one is taken back on its own pad")


func _blocked_then_clear(pads: Node) -> void:
	pads.apply([])
	await t.get_tree().physics_frame
	await t.get_tree().physics_frame
	var rider: CharacterBody3D = t._rider()
	rider.global_position = Vector3(260, 1.5, 0)
	await t.get_tree().physics_frame
	pads.apply([TWO])
	pads.step(0.5)
	t._check(pads.vehicle_of("b") == null, "a pad somebody stands on waits")
	rider.global_position = Vector3(260, 1.5, 12)
	await t.get_tree().physics_frame
	pads.step(0.5)
	t._check(pads.vehicle_of("b") != null, "and fills once it is clear")
	rider.queue_free()


func _put_back(pads: Node, spawner: GSVehicleSpawner) -> void:
	t._world.remove_child(pads)
	t._world.add_child(pads)
	pads.team_of = func(_rider: StringName) -> String: return "blue"
	pads.vehicle_of("b").meta[&"team"] = "red"
	t._check(not spawner.ride.enter(pads.vehicle_of("b"), &"bob").ok, "pads put back in the tree still hold the team rule")
	pads.teams_on = func() -> bool: return false
	t._check(pads.refusal(&"bob", pads.vehicle_of("b")).is_empty(), "with no sides in play a team pad refuses nobody")
	pads.teams_on = Callable()
	pads.vehicle_of("b").meta[&"team"] = ""
	spawner.ride.enter(pads.vehicle_of("b"), &"bob")
	pads.apply([])
	pads.set_enabled(false)
	spawner.tick(1.0 / 60.0)  # an occupied vehicle goes on the spawner's next step
	t._check(spawner.world_count() == 0, "disabling takes the let-go ones too")


func _bad_data(pads: Node) -> void:
	var twice := TWO.duplicate()
	twice["pos"] = [0, 0, 0]
	pads.apply([TWO, twice])
	t._check(pads.pads().size() == 1 and pads.pads()[0]["pos"] == Vector3(260, 1, 0), "an id used twice stays with the first")
	var odd: Dictionary = Pads.normalize({"id": 3.0, "vehicle": "jeep", "pos": [1, 2, 3], "yaw": null, "team": 2.0,
		"respawn_sec": "soon", "abandon_sec": -4, "enabled": "yes"})
	t._check(odd["id"] == "3" and odd["team"] == "2" and odd["yaw"] == 0.0 and odd["respawn_sec"] == Pads.RESPAWN_SEC
		and odd["abandon_sec"] == 0.0 and odd["enabled"] == true, "a field of the wrong type is its default", str(odd))
	t._check(Pads.normalize({"id": "x", "vehicle": "jeep", "pos": [1, "2", null]}).is_empty(), "a position that is no position is no pad")

	var world := "user://pads_selftest.json"
	FileAccess.open(world, FileAccess.WRITE).store_string(JSON.stringify({"vehicle_pads": [ONE]}))
	DirAccess.remove_absolute("user://pads_selftest.pads.json")
	t._check(Pads.read_world(world).size() == 1, "pads load from the world doc")
	var side := "user://pads_selftest.pads.json"
	FileAccess.open(side, FileAccess.WRITE).store_string(JSON.stringify({"vehicle_pads": [ONE, TWO]}))
	t._check(Pads.read_world(world).size() == 2, "and the editor's pads file beside it wins")
	DirAccess.remove_absolute(world)
	DirAccess.remove_absolute(side)


func _scaled(pads: Node, spawner: GSVehicleSpawner) -> void:
	pads.apply([])
	pads.set_enabled(true)
	var count := [2]
	pads.players_fn = func() -> int: return count[0]
	var big := {"id": "big", "vehicle": "jeep", "pos": [300, 1, 0], "min_players": 4, "respawn_sec": 1}
	var small := {"id": "small", "vehicle": "jeep", "pos": [320, 1, 0], "max_players": 3}
	pads.apply([big, small])
	pads.step(0.5)
	t._check(pads.vehicle_of("big") == null and pads.vehicle_of("small") != null, "a pad's player range decides it at once")
	count[0] = 4
	pads.step(Pads.HOLD_SEC - 1.0)
	count[0] = 3
	pads.step(0.5)
	count[0] = 4
	pads.step(Pads.HOLD_SEC - 1.0)
	t._check(pads.vehicle_of("big") == null and pads.vehicle_of("small") != null, "a count going to and fro changes nothing")
	var driven: GSVehicleInstance = pads.vehicle_of("small")
	spawner.ride.enter(driven, &"alice")
	pads.step(1.0)
	t._check(pads.vehicle_of("big") != null, "held over the limit, the bigger match's pad fills")
	t._check(pads.vehicle_of("small") == driven, "and a vehicle somebody is in is never taken for the count")
	spawner.ride.exit(driven, &"alice", true)
	driven.body().global_position = Vector3(320, 1, 0)
	pads.step(0.5)
	spawner.tick(1.0 / 60.0)
	t._check(pads.vehicle_of("small") == null and not driven.is_alive(), "left on its pad, it goes")
	count[0] = 2
	pads.step(Pads.HOLD_SEC)
	pads.step(0.5)
	t._check(pads.vehicle_of("big") == null and pads.vehicle_of("small") != null, "and the count coming back down swaps them")
	pads.players_fn = Callable()


func _random(pads: Node, spawner: GSVehicleSpawner) -> void:
	var own: GSVehicleCatalogue = spawner.catalogue
	var cat := GSVehicleCatalogue.new()
	for row: Array in [["jeep", "car"], ["skiff", "boat"], ["jet", "air"]]:
		var def: GSVehicleDef = own.get_vehicle(&"jeep").duplicate(true)
		def.id = StringName(row[0])
		def.category = StringName(row[1])
		cat.vehicles.append(def)
	spawner.catalogue = cat
	var any := {"id": "r", "vehicle": "random", "pos": [340, 1, 0]}
	var pick := func(category: String) -> PackedStringArray:
		return pads.choices(Pads.normalize(any.merged({"category": category})))
	t._check(pick.call("") == PackedStringArray(["jeep"]) and pick.call("water").is_empty(), "on land random is a land vehicle")
	t._check(pick.call("air") == PackedStringArray(["jet"]) and pick.call("any") == PackedStringArray(["jeep", "jet"]), "aircraft when the pad says so")
	pads.water_fn = func(_at: Vector3) -> bool: return true
	t._check(pick.call("") == PackedStringArray(["skiff"]), "on water, a boat")
	pads.water_fn = Callable()
	cat.vehicles[0].enabled = false
	t._check(pick.call("").is_empty(), "a disabled type is never picked")
	cat.vehicles[0].enabled = true
	pads.apply([any])
	var before: Dictionary = pads.pads()[0]
	pads.apply([any])
	t._check(before["vehicle"] == "jeep" and before.get("random") == true and pads.pads()[0] == before,
		"a random pad says what it puts out, and keeps it when nothing about it changed")
	pads.apply([])
	spawner.catalogue = own
