extends RefCounted

## The native drive and breakage against the script, step for step. Without GameSpice Sim both sides are the script.

const TICK := 1.0 / 60.0

var t: Node


func _init(suite: Node) -> void:
	t = suite


func test_native_parity() -> void:
	t._section("native against script")

	var spawner: GSVehicleSpawner = t._spawner()
	var ground: StaticBody3D = t._wall(Vector3(3000, -0.5, -150), Vector3(60, 1, 400))
	var native := GSVehicleBatch.new().is_native()

	_check_wheeled(spawner, native)

	var scripted := spawner.spawn(&"scripted", Vector3(3020, 2.0, 0))
	t._check((scripted.chassis as GSVehicleChassis).native_rig() == null, "a chassis script of a game's own stays in script")
	spawner.remove(scripted.instance_id)

	GSVehicleBatch.native_drive = false
	var by_script: Array = await _fly(spawner)
	GSVehicleBatch.native_drive = true
	var by_native: Array = await _fly(spawner)
	t._check(_near(by_script, by_native), "a hovercraft flies the script's path", "native %s: %s against %s" % [native, by_native, by_script])

	GSVehicleBreakage.native_feel = false
	var felt_script: Dictionary = await t._drift(spawner, Vector3(2990, 1.0, 0), 3)
	GSVehicleBreakage.native_feel = true
	var felt_native: Dictionary = await t._drift(spawner, Vector3(2990, 1.0, 0), 3)
	t._check(_near(felt_script.values(), felt_native.values()), "a lost wheel drags, pulls and sparks as the script's does",
		"native %s: %s against %s" % [ClassDB.class_exists(GSVehicleBreakage.FEEL_CLASS), felt_native, felt_script])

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
		batch.flush(TICK)
		differ += int(_read(chassis, body) != want)
	t._check(differ == 0, "a car is steered, driven and braked as the script does it", "native %s, %d of 200 differ" % [native, differ])
	t._check((chassis.native_rig() != null) or not native, "and a stock car has a native rig")
	spawner.remove(jeep.instance_id)


func _read(chassis: GSVehicleWheeled, body: VehicleBody3D) -> PackedFloat64Array:
	var out := PackedFloat64Array([chassis.steering, body.steering, body.engine_force])
	for wheel in chassis.wheels():
		out.append(wheel.brake)
		out.append(wheel.wheel_friction_slip)
	return out


func _fly(spawner: GSVehicleSpawner) -> Array:
	var skiff := spawner.spawn(&"skiff", Vector3(3010, 1.0, 0))
	var batch := GSVehicleBatch.new()
	for i in 90:
		batch.drive(skiff.chassis as GSVehicleChassis, GSVehicleCommand.make(1.0, 0.5 if i > 40 else 0.0, 1.0 if i > 70 else 0.0), TICK)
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
