extends RefCounted

## The native drive and breakage against the script, step for step. Without GameSpice Sim both sides are the
## script, so the native counts fail anywhere but on CI.

const TICK := 1.0 / 60.0

var t: Node
## Drives the batch handed to the library since the last reset.
var _handed := 0


func _init(suite: Node) -> void:
	t = suite


## Only a build server may run without the library, and never when GS_SIM_REQUIRE_NATIVE=1 or --require-native asks.
func _waived(native_class: StringName) -> bool:
	if OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1" or "--require-native" in OS.get_cmdline_user_args():
		return false
	return OS.has_environment("CI") and not ClassDB.class_exists(native_class)


func test_native_parity() -> void:
	t._section("native against script")

	var spawner: GSVehicleSpawner = t._spawner()
	var ground: StaticBody3D = t._wall(Vector3(3000, -0.5, -150), Vector3(60, 1, 400))
	var native := GSVehicleBatch.new().is_native()

	_check_wheeled(spawner, native)
	_check_tick(spawner)
	_check_carve()

	var scripted := spawner.spawn(&"scripted", Vector3(3020, 2.0, 0))
	t._check((scripted.chassis as GSVehicleChassis).native_rig() == null, "a chassis script of a game's own stays in script")
	spawner.remove(scripted.instance_id)

	_handed = 0
	GSVehicleBatch.native_drive = false
	var by_script: Array = await _fly(spawner)
	GSVehicleBatch.native_drive = true
	var by_native: Array = await _fly(spawner)
	t._check(_near(by_script, by_native), "a hovercraft flies the script's path", "native %s: %s against %s" % [native, by_native, by_script])

	t._check(_waived(GSVehicleBatch.RIG_CLASS) or _handed == 90, "and the library flew every tick of one flight", "%d of 90" % _handed)

	GSVehicleBreakage.native_feel = false
	var felt_script: Dictionary = await t._drift(spawner, Vector3(2990, 1.0, 0), 3)
	GSVehicleBreakage.native_feel = true
	var felt_native: Dictionary = await t._drift(spawner, Vector3(2990, 1.0, 0), 3)
	t._check(_near(felt_script.values(), felt_native.values()), "a lost wheel drags, pulls and sparks as the script's does",
		"native %s: %s against %s" % [ClassDB.class_exists(GSVehicleBreakage.FEEL_CLASS), felt_native, felt_script])

	t._check(_waived(GSVehicleBreakage.FEEL_CLASS) or ClassDB.class_exists(GSVehicleBreakage.FEEL_CLASS), "with the library's feel loaded")

	spawner.queue_free()
	ground.queue_free()
	await t.get_tree().physics_frame
	t._done()


## One tick of many commands from the same state: every number put on the body and its wheels is the script's.
func _check_wheeled(spawner: GSVehicleSpawner, native: bool) -> void:
	var jeep := spawner.spawn(&"jeep", Vector3(3000, 1.0, 0))
	var chassis := jeep.chassis as GSVehicleWheeled
	var body := jeep.node as VehicleBody3D
	var batch := GSVehicleBatch.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	var differ := 0
	for i in 200:
		var command := GSVehicleCommand.make(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf())
		command.handbrake = i % 3 == 0
		var was := rng.randf_range(-0.5, 0.5)
		body.linear_velocity = Vector3(rng.randf_range(-5, 5), 0.0, rng.randf_range(-40, 40))
		chassis.steering = was
		chassis.drive(command, TICK)
		var want := _read(chassis, body)
		chassis.steering = was
		batch.drive(chassis, command, TICK)
		_handed += batch._waiting.size()
		batch.flush(TICK)
		differ += int(_read(chassis, body) != want)
	t._check(differ == 0, "a car is steered, driven and braked as the script does it", "native %s, %d of 200 differ" % [native, differ])
	t._check(_waived(GSVehicleBatch.RIG_CLASS) or _handed == 200, "and the library drove each of them", "%d of 200" % _handed)
	spawner.remove(jeep.instance_id)


## The spawner's whole tick, driven and empty: the native fleet picks the commands the script picks.
func _check_tick(spawner: GSVehicleSpawner) -> void:
	t._check(_waived(GSVehicleBatch.FLEET_CLASS) or spawner._fleet != null, "the library's fleet ticks a stock spawner")
	var jeep := spawner.spawn(&"jeep", Vector3(3000, 1.0, 40))
	var chassis := jeep.chassis as GSVehicleWheeled
	var body := jeep.node as VehicleBody3D
	var rng := RandomNumberGenerator.new()
	rng.seed = 29
	var differ := 0
	for i in 200:
		if i == 100:
			spawner.ride.enter(jeep, &"alice", t._rider())
		if i >= 100:
			jeep.command = GSVehicleCommand.make(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf())
			jeep.command.handbrake = i % 3 == 0
		var was := rng.randf_range(-0.5, 0.5)
		body.linear_velocity = Vector3(0.0, 0.0, rng.randf_range(-0.6, 0.6) if i % 2 == 0 else rng.randf_range(-40, 40))
		var read: Array[PackedFloat64Array] = []
		for by_native: bool in [false, true]:
			GSVehicleBatch.native_drive = by_native
			chassis.steering = was
			spawner.tick(TICK)
			read.append(_read(chassis, body))
		differ += int(read[0] != read[1])
	t._check(jeep.driver() != &"", "somebody drove the second half")
	t._check(differ == 0, "a tick of the spawner drives a car as the script does", "%d of 200 differ" % differ)
	spawner.remove(jeep.instance_id)


## A part cut off a model: the same triangles, order and box from both.
func _check_carve() -> void:
	var made: Array = []
	var by: Array[String] = []
	for native: bool in [false, true]:
		GSVehicleDebris.native_carve = native
		by.append(GSVehicleDebris._cutter().get_class())
		var whole := MeshInstance3D.new()
		whole.mesh = _two_balls()
		var piece := GSVehicleDebris.carve(whole, AABB(Vector3(-0.3, 0.1, -2.0), Vector3(1.0, 1.0, 4.0)))
		made.append([_triangles(whole.mesh), _triangles(piece.mesh), piece.mesh.custom_aabb])
		piece.free()
		whole.free()
	GSVehicleDebris.native_carve = true
	t._check(made[0] == made[1] and not (made[0][1] as Array).is_empty(), "a part is cut off with the script's triangles, order and box")
	t._check(_waived(GSVehicleDebris.CUT_CLASS) or by == ["RefCounted", String(GSVehicleDebris.CUT_CLASS)], "and the library sorted them", str(by))


## Two surfaces, one with an index and one without.
func _two_balls() -> ArrayMesh:
	var ball := SphereMesh.new()
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ball.get_mesh_arrays())
	var loose: Array = []
	loose.resize(Mesh.ARRAY_MAX)
	loose[Mesh.ARRAY_VERTEX] = ball.get_faces()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, loose)
	return out


func _triangles(mesh: ArrayMesh) -> Array:
	var out: Array = []
	for s in mesh.get_surface_count():
		out.append(mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX])
	return out


func _read(chassis: GSVehicleWheeled, body: VehicleBody3D) -> PackedFloat64Array:
	var out := PackedFloat64Array([chassis.steering, body.steering, body.engine_force])
	for wheel in chassis.wheels():
		out.append(wheel.brake)
		out.append(wheel.wheel_friction_slip)
	return out


func _fly(spawner: GSVehicleSpawner) -> Array:
	# Every flight starts at the same point of a frame, or its first step takes two ticks of thrust.
	await t.get_tree().physics_frame
	var skiff := spawner.spawn(&"skiff", Vector3(3010, 1.0, 0))
	var batch := GSVehicleBatch.new()
	for i in 90:
		batch.drive(skiff.chassis as GSVehicleChassis, GSVehicleCommand.make(1.0, 0.5 if i > 40 else 0.0, 1.0 if i > 70 else 0.0), TICK)
		_handed += batch._waiting.size()
		batch.flush(TICK)
		await t.get_tree().physics_frame
	var at := skiff.position()
	var out := [at.x, at.y, at.z, skiff.forward_speed()]
	spawner.remove(skiff.instance_id)
	await t.get_tree().physics_frame
	return out


func _near(a: Array, b: Array) -> bool:
	for i in a.size():
		if absf(float(a[i]) - float(b[i])) > 0.002:
			return false
	return a.size() == b.size()
