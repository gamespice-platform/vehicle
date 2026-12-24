extends RefCounted

## The tracked, bike, boat and jet chassis and the mounts: GameSpice Sim's arithmetic against the script's, bit for
## bit, and each one driven in the physics world.

const TICK := 1.0 / 60.0
const Physics := preload("res://addons/gs_vehicle/runtime/gs_vehicle_physics.gd")
const Craft := preload("res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd")
const Mounts := preload("res://addons/gs_vehicle/runtime/gs_vehicle_mounts.gd")
const SCRIPT_PATH := "res://addons/gs_vehicle/runtime/gs_vehicle_%s.gd"

var t: Node
var _spawner: GSVehicleSpawner = null


class Bag:
	extends RefCounted
	var values := {}

	func _set(property: StringName, value: Variant) -> bool:
		values[property] = value
		return true

	func _get(property: StringName) -> Variant:
		return values.get(property)


func _init(suite: Node) -> void:
	t = suite


func test_craft() -> void:
	_test_command()
	_test_parity()
	_spawner = t._spawner()
	var ground: StaticBody3D = t._wall(Vector3(4000, -0.5, -900), Vector3(120, 1, 2400))
	await t.get_tree().physics_frame
	await _test_tracked()
	await _test_bike()
	await _test_boat()
	await _test_jet()
	_test_mounts()
	_spawner.queue_free()
	ground.queue_free()
	await t.get_tree().physics_frame


func _test_command() -> void:
	t._section("aircraft and stunt commands")
	var command := GSVehicleCommand.make(0.5, -0.25, 0.0)
	command.pitch = 3.0
	command.roll = -0.5
	command.yaw = NAN
	command.boost = true
	command.stunt = true
	command.sanitise()
	t._check(command.pitch == 1.0 and command.roll == -0.5 and command.yaw == 0.0, "pitch, roll and yaw are clamped and finite")
	var back := GSVehicleCommand.from_array(command.to_array())
	t._check(back.to_array() == command.to_array() and back.boost and back.stunt and not back.handbrake, "and survive the wire")
	t._done()


func _random_input(rng: RandomNumberGenerator, rows: int) -> PackedFloat64Array:
	var at := Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.6, 0.6), rng.randf_range(-3, 3), rng.randf_range(-0.6, 0.6))),
		Vector3(rng.randf_range(-20, 20), rng.randf_range(0, 3), rng.randf_range(-20, 20)))
	var b := at.basis
	var v := Vector3(rng.randf_range(-30, 30), rng.randf_range(-5, 5), rng.randf_range(-90, 30))
	var w := Vector3(rng.randf_range(-2, 2), rng.randf_range(-2, 2), rng.randf_range(-2, 2))
	var com := at * Vector3(0.0, -0.1, 0.05)
	var input := PackedFloat64Array([
		b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z, at.origin.x, at.origin.y, at.origin.z,
		v.x, v.y, v.z, w.x, w.y, w.z, 900.0, TICK, 800.0, 1200.0, 500.0, 9.8, com.x, com.y, com.z,
	])
	for i in 9:
		var held := i in [3, 7, 8]
		input.append(float(rng.randi() % 2) if held else rng.randf_range(-1.0, 1.0))
	input.resize(Physics.ROWS)
	for i in rows:
		var point := at * Vector3(rng.randf_range(-1.5, 1.5), 0.0, rng.randf_range(-3, 3))
		var normal := Vector3(rng.randf_range(-0.2, 0.2), 1.0, rng.randf_range(-0.2, 0.2)).normalized()
		input.append_array(PackedFloat64Array([
			point.x, point.y, point.z, float(rng.randi() % 4 > 0), rng.randf_range(0.0, 1.0), normal.x, normal.y, normal.z,
			-1.0 if i % 2 == 0 else 1.0,
		]))
	return input


func _test_parity() -> void:
	t._section("craft arithmetic, native against script")
	var waived: bool = t.NativeTests.new(t)._waived(Craft.NATIVE_CLASS)
	var native: RefCounted = ClassDB.instantiate(Craft.NATIVE_CLASS) if ClassDB.class_exists(Craft.NATIVE_CLASS) else null
	t._check(native != null or waived, "GameSpice Sim's craft class is loaded")
	var rng := RandomNumberGenerator.new()
	rng.seed = 41
	var params := {
		&"tracked": [1.5, 18.0, 0.4, 12000.0, 9000.0, 0.7, 1.0, 0.15, 1.0, 0.55, 0.5],
		&"bike": [1800.0, 2500.0, 0.3, 1.6, 0.8, 0.15, 1.15, 0.55, 0.8, 2.0, 0.8],
		&"boat": [5000.0, 0.4, 2.5, 0.002, 0.3, 0.6, 0.5, 2.0],
		&"jet": [0.6, 9000.0, 1.6, 2.0, 1.0, 3.1, 0.35, 120.0, 0.3, 1.0, 0.15, 3000.0, 0.5, 0.025, 0.6],
	}
	for kind: StringName in params:
		var differ := 0
		var forces := 0
		for i in 300:
			var input := _random_input(rng, 6)
			for p in (params[kind] as Array).size():
				input[Physics.PARAMS + p] = params[kind][p]
			var want: PackedFloat64Array = Callable(Physics, kind).call(input)
			forces += (want.size() - Physics.HEAD) / 6
			if native != null:
				differ += int(native.call(kind, input) != want)
		t._check(differ == 0 and forces > 300, "%s is solved bit for bit" % kind, "%d of 300 differ, %d forces" % [differ, forces])

	var rows := PackedFloat64Array()
	for i in 40:
		rows.append_array(PackedFloat64Array([
			rng.randf_range(-3, 3), rng.randf_range(-1, 1), rng.randf_range(-9, 9), rng.randf_range(-2, 2),
			rng.randf_range(0.1, 3), 4.0 if i % 2 == 0 else 1.2, -0.3, 0.7, rng.randf_range(0, 0.1),
			TICK * 0.5 if i % 3 == 0 else 1.0, 0.0,
		]))
	var stepped := Physics.mounts(rows, TICK)
	t._check(stepped != rows and (native == null or native.call(&"mounts", rows, TICK) == stepped), "and turrets traverse bit for bit")
	t._done()


func _make(kind: String, at: Vector3, tuning: Dictionary, numbers: Dictionary = {}) -> GSVehicleInstance:
	var def := GSVehicleDef.make(StringName("craft_%s" % kind), t.SKIFF)
	def.kind = GSVehicleDef.Kind.CUSTOM
	def.chassis_script_path = SCRIPT_PATH % kind
	def.seats = [GSVehicleSeat.make(&"driver", true)]
	def.meta = {"chassis": numbers}
	var tunables := GSVehicleTunables.new()
	for key: String in tuning:
		tunables.set(key, tuning[key])
	def.tunables = tunables
	_spawner.catalogue.add(def)
	return _spawner.spawn(def.id, at)


func _drive(vehicle: GSVehicleInstance, command: GSVehicleCommand, ticks: int) -> void:
	var chassis := vehicle.chassis as GSVehicleChassis
	for i in ticks:
		chassis.drive(command, TICK)
		await t.get_tree().physics_frame


func _test_tracked() -> void:
	t._section("a tank")
	var tank := _make("tracked", Vector3(3970, 0.6, -20), {"mass": 400.0, "engine_force": 4000.0, "brake_force": 3000.0, "top_speed": 12.0, "suspension_travel": 0.3})
	var body := tank.body()
	await _drive(tank, GSVehicleCommand.make(0.0, 0.0, 0.0), 60)
	var at := body.global_position
	var heading := -body.global_transform.basis.z
	await _drive(tank, GSVehicleCommand.make(0.0, 1.0, 0.0), 90)
	var turned := rad_to_deg(heading.signed_angle_to(-body.global_transform.basis.z, Vector3.UP))
	var moved := Vector2(body.global_position.x - at.x, body.global_position.z - at.z).length()
	t._check(turned < -25.0 and moved < 1.5, "pivots right on the spot", "%.1f degrees, %.2f m" % [turned, moved])
	await _drive(tank, GSVehicleCommand.make(1.0, 0.0, 0.0), 120)
	t._check(tank.forward_speed() > 5.0, "and drives on", "%.1f m/s" % tank.forward_speed())
	_spawner.remove(tank.instance_id)
	t._done()


func _test_bike() -> void:
	t._section("a bike")
	var bike := _make("bike", Vector3(3990, 0.6, 0), {"mass": 200.0, "engine_force": 1200.0, "brake_force": 1500.0, "top_speed": 30.0, "suspension_travel": 0.3})
	var body := bike.body()
	await _drive(bike, GSVehicleCommand.make(1.0, 0.0, 0.0), 120)
	var speed := bike.forward_speed()
	t._check(speed > 6.0 and body.global_transform.basis.y.y > 0.9, "rides upright", "%.1f m/s" % speed)
	await _drive(bike, GSVehicleCommand.make(0.5, 0.5, 0.0), 90)
	var lean := rad_to_deg(asin(body.global_transform.basis.x.y))
	t._check(lean < -5.0 and body.global_transform.basis.y.y > 0.5, "leans into a right turn", "%.1f degrees" % lean)
	await _drive(bike, GSVehicleCommand.make(0.5, 0.0, 0.0), 90)
	var command := GSVehicleCommand.make(0.6, 0.0, 0.0)
	command.stunt = true
	await _drive(bike, command, 60)
	var nose := rad_to_deg(asin(-body.global_transform.basis.z.y))
	t._check(nose > 15.0 and nose < 60.0, "lifts the front while stunt is held", "%.1f degrees" % nose)
	await _drive(bike, GSVehicleCommand.make(0.3, 0.0, 0.0), 90)
	nose = rad_to_deg(asin(-body.global_transform.basis.z.y))
	t._check(absf(nose) < 8.0, "and puts it down after", "%.1f degrees" % nose)
	_spawner.remove(bike.instance_id)
	t._done()


func _test_boat() -> void:
	t._section("a boat")
	var tuning := {"mass": 400.0, "engine_force": 2500.0, "top_speed": 15.0}
	var boat := _make("boat", Vector3(5000, 0.3, 0), tuning, {"water_level": 0.0})
	await _drive(boat, GSVehicleCommand.make(0.0, 0.0, 0.0), 150)
	var y := boat.body().global_position.y
	t._check(y > -0.45 and y < 0.25, "floats at its draft", "%.2f m" % y)
	await _drive(boat, GSVehicleCommand.make(1.0, 0.0, 0.0), 120)
	t._check(boat.forward_speed() > 4.0, "and its screw pushes it", "%.1f m/s" % boat.forward_speed())
	_spawner.remove(boat.instance_id)

	var beached := _make("boat", Vector3(4010, 0.5, 0), tuning)
	beached.chassis.set("water_height", func(_x: float, _z: float) -> float: return NAN)
	await _drive(beached, GSVehicleCommand.make(0.0, 0.0, 0.0), 60)
	var at := beached.position()
	await _drive(beached, GSVehicleCommand.make(1.0, 1.0, 0.0), 90)
	var moved := beached.position().distance_to(at)
	t._check(moved < 0.3, "on land it does not move", "%.2f m" % moved)
	_spawner.remove(beached.instance_id)
	t._done()


func _test_jet() -> void:
	t._section("a jet")
	var jet := _make("jet", Vector3(4030, 0.6, 200), {"mass": 400.0, "engine_force": 4000.0, "brake_force": 3000.0, "suspension_travel": 0.3},
		{"stall_speed": 30.0, "corner_speed": 50.0})
	var body := jet.body()
	var hurt: Array[float] = []
	jet.chassis.connect(&"impacted", func(_change: float, amount: float) -> void: hurt.append(amount))
	await _drive(jet, GSVehicleCommand.make(0.0, 0.0, 0.0), 30)
	await _drive(jet, GSVehicleCommand.make(1.0, 0.0, 0.0), 240)
	var speed := jet.forward_speed()
	t._check(speed > 25.0 and body.global_position.y < 1.5, "taxis and gathers speed on its wheels", "%.1f m/s at %.1f m" % [speed, body.global_position.y])
	var pull := GSVehicleCommand.make(1.0, 0.0, 0.0)
	pull.pitch = 0.35
	await _drive(jet, pull, 210)
	t._check(body.global_position.y > 5.0, "takes off when pulled", "%.1f m" % body.global_position.y)
	var roll := GSVehicleCommand.make(1.0, 0.0, 0.0)
	roll.roll = 0.5
	roll.boost = true
	var before := jet.velocity().length()
	await _drive(jet, roll, 30)
	var rate := float(body.angular_velocity.dot(-body.global_transform.basis.z))
	t._check(rate > 0.5 and jet.velocity().length() > before - 2.0, "rolls right on the stick with the burner lit", "%.2f rad/s" % rate)
	t._check(hurt.is_empty(), "with no damage so far")
	body.global_position = Vector3(4030, 8.0, -300)
	body.global_transform.basis = Basis(Vector3.RIGHT, -0.6)
	body.linear_velocity = Vector3(0, -30, -30)
	await _drive(jet, GSVehicleCommand.make(0.0, 0.0, 0.0), 40)
	t._check(not hurt.is_empty() and hurt[0] > 50.0, "and a crash costs health", str(hurt))
	_spawner.remove(jet.instance_id)
	t._done()


func _test_mounts() -> void:
	t._section("turrets")
	var tank := _make("tracked", Vector3(3970, 0.6, 40), {"mass": 400.0})
	tank.def.meta["mounts"] = [{"id": "main", "seat": "driver", "traverse_deg_s": 60.0,
		"weapon": {"kind": "shell", "damage": 250.0, "rof_rpm": 60.0, "magazine": 2, "reload_s": 1.0}}]
	var mounts := Mounts.new()
	t._check(mounts.setup(tank).ok and mounts.ids() == ([&"main"] as Array[StringName]), "are read from the definition")
	mounts.set_aim(&"driver", PI * 0.5, 2.0)
	for i in 60:
		mounts.step(TICK)
	var aim := mounts.aim(&"main")
	t._check(absf(aim.x - deg_to_rad(60.0)) < 0.01 and absf(aim.y - deg_to_rad(40.0)) < 0.001, "traverse at their rate inside their limits", str(aim))
	var shot := mounts.try_fire(&"main")
	t._check(shot.get("damage") == 250.0 and (shot["direction"] as Vector3).is_normalized(), "fire a described shot")
	t._check(mounts.try_fire(&"main").is_empty() and mounts.ammo(&"main") == 1, "and not again before the cycle ends")
	for i in 61:
		mounts.step(TICK)
	t._check(not mounts.try_fire(&"main").is_empty() and mounts.is_reloading(&"main"), "an emptied magazine reloads")
	var bag := Bag.new()
	mounts.pull(bag)
	var copy := Mounts.new()
	copy.setup(tank)
	copy.apply(bag)
	t._check(copy.ammo(&"main") == 0 and copy.aim(&"main").distance_to(mounts.aim(&"main")) < 0.003, "aim and ammunition replicate", str(bag.values))
	for i in 61:
		mounts.step(TICK)
	t._check(mounts.ammo(&"main") == 2, "and the reload fills it")
	_spawner.remove(tank.instance_id)
	t._done()
