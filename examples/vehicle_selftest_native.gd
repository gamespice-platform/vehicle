extends RefCounted

## The native drive and breakage against the script, step for step. Without GameSpice Sim both sides are the
## script, so the native counts fail anywhere but on CI.

const TICK := 1.0 / 60.0

var t: Node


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

	_check_tick(spawner)
	var scripted := spawner.spawn(&"scripted", Vector3(3020, 2.0, 0))
	t._check((scripted.chassis as GSVehicleChassis).native_rig() == null, "a chassis script of a game's own stays in script")
	spawner.remove(scripted.instance_id)

	var alone: Array = await _fly(spawner, false)
	var by_fleet: Array = await _fly(spawner, true)
	t._check(_near(alone, by_fleet), "a hovercraft flies one path by its chassis and by the fleet", "fleet %s against %s" % [by_fleet, alone])

	var felt: Dictionary = await t._drift(spawner, Vector3(2990, 1.0, 0), 3)
	t._check(_waived(GSVehicleBreakage.FEEL_CLASS) or (ClassDB.class_exists(GSVehicleBreakage.FEEL_CLASS) and not felt.is_empty()),
		"a lost wheel drags with the library's feel", str(felt))

	spawner.queue_free()
	ground.queue_free()
	await t.get_tree().physics_frame
	t._done()


## The spawner's whole tick, driven and empty: the fleet does what the chassis does with the same command.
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
		var given: GSVehicleCommand = jeep.command if i >= 100 else null
		if given == null and absf(jeep.forward_speed()) < GSVehicleSpawner.PARK_SPEED:
			given = GSVehicleCommand.make(0.0, 0.0, 1.0)
		for by_fleet: bool in [false, true]:
			chassis.steering = was
			if by_fleet:
				spawner.tick(TICK)
			else:
				chassis.drive(given, TICK)
			read.append(_read(chassis, body))
		differ += int(read[0] != read[1])
	t._check(jeep.driver() != &"", "somebody drove the second half")
	t._check(differ == 0, "a tick of the spawner drives a car as its chassis does", "%d of 200 differ" % differ)
	# With somebody aboard a removal waits for the next tick, and the rider cannot board the next vehicle until then.
	spawner.remove(jeep.instance_id)
	spawner.tick(TICK)


func _read(chassis: GSVehicleWheeled, body: VehicleBody3D) -> PackedFloat64Array:
	var out := PackedFloat64Array([chassis.steering, body.steering, body.engine_force])
	for wheel in chassis.wheels():
		out.append(wheel.brake)
		out.append(wheel.wheel_friction_slip)
	return out


func _fly(spawner: GSVehicleSpawner, by_fleet: bool) -> Array:
	# Every flight starts at the same point of a frame, or its first step takes two ticks of thrust.
	await t.get_tree().physics_frame
	var skiff := spawner.spawn(&"skiff", Vector3(3010, 1.0, 0))
	if by_fleet:
		spawner.ride.enter(skiff, &"alice", t._rider())
	for i in 90:
		var command := GSVehicleCommand.make(1.0, 0.5 if i > 40 else 0.0, 1.0 if i > 70 else 0.0)
		if by_fleet:
			skiff.command = command
			spawner.tick(TICK)
		else:
			(skiff.chassis as GSVehicleChassis).drive(command, TICK)
		await t.get_tree().physics_frame
	var at := skiff.position()
	var out := [at.x, at.y, at.z, skiff.forward_speed()]
	spawner.remove(skiff.instance_id)
	if by_fleet:
		spawner.tick(TICK)
	await t.get_tree().physics_frame
	return out


func _near(a: Array, b: Array) -> bool:
	for i in a.size():
		if absf(float(a[i]) - float(b[i])) > 0.002:
			return false
	return a.size() == b.size()
