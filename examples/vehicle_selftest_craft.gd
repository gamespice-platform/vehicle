extends RefCounted

## The tracked, bike, boat, jet and helicopter chassis and the mounts: GameSpice Sim's arithmetic against the script's, bit for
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
	await _test_heli()
	await _test_slope()
	await _test_step()
	_test_mounts()
	_spawner.queue_free()
	ground.queue_free()
	await t.get_tree().physics_frame


func _test_command() -> void:
	t._section("aircraft and stunt commands")
	var command := GSVehicleCommand.make(0.5, -0.25, 0.0)
	command.pitch = 3.0
	command.roll = -0.5
	command.yaw = INF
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
		&"boat": [5000.0, 0.4, 2.5, 0.002, 0.3, 0.6, 0.5, 2.0, -0.1],
		&"jet": [0.6, 9000.0, 1.6, 2.0, 1.0, 3.1, 0.35, 120.0, 0.3, 1.0, 0.15, 3000.0, 0.5, 0.025, 0.6],
		&"heli": [0.5, 9000.0, 1.0, 0.25, 0.12, 0.45, 0.4, 0.45, 0.0012, 1.9, 0.15, 0.8, 1.2, 1.0, 1.05, 0.6],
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


## The project settings can name another default gravity than the space was made with: the craft goes by the body's own.
func _feels(vehicle: GSVehicleInstance, what: String) -> void:
	vehicle.chassis.set("_gravity", 20.0)
	await _drive(vehicle, GSVehicleCommand.make(0.0, 0.0, 0.0), 1)
	var body := vehicle.body()
	var held := float(vehicle.chassis.get("_gravity")) * body.gravity_scale
	t._check(is_equal_approx(held, body.get_gravity().length()) and held > 0.0, "%s goes by the gravity it falls at" % what, "%.2f m/s2" % held)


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
	var speed := tank.forward_speed()
	t._check(speed > 5.0, "and drives on", "%.1f m/s" % speed)
	heading = -body.global_transform.basis.z
	await _drive(tank, GSVehicleCommand.make(0.5, 1.0, 0.5), 30)
	turned = rad_to_deg(heading.signed_angle_to(-body.global_transform.basis.z, Vector3.UP))
	t._check(turned < -4.0 and tank.forward_speed() < speed, "steers while it brakes", "%.1f degrees, %.1f m/s" % [turned, tank.forward_speed()])
	await _feels(tank, "a tank")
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
	body.global_transform.basis = Basis(Vector3.BACK, deg_to_rad(80.0))
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	await _drive(bike, GSVehicleCommand.make(0.0, 0.0, 0.0), 180)
	t._check(body.global_transform.basis.y.y > 0.95, "one on its side gets up", "up %.2f" % body.global_transform.basis.y.y)
	command.throttle = 0.0
	await _drive(bike, command, 60)
	nose = rad_to_deg(asin(-body.global_transform.basis.z.y))
	t._check(absf(nose) < 8.0, "and does not wheelie standing still", "%.1f degrees" % nose)
	await _feels(bike, "a bike")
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
	boat.body().global_transform.basis = Basis(Vector3.BACK, deg_to_rad(170.0))
	await _drive(boat, GSVehicleCommand.make(0.0, 0.0, 0.0), 300)
	var up := boat.body().global_transform.basis.y.y
	t._check(up > 0.9, "a capsized one rights itself", "up %.2f" % up)
	await _feels(boat, "a boat")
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
	jet.chassis.call(&"drive", null, TICK)
	var lever: float = jet.chassis.call(&"lever")
	for i in 30:
		jet.chassis.call(&"drive", null, TICK)
	t._check(float(jet.chassis.call(&"lever")) < maxf(lever, 0.001), "an empty jet's lever comes back to idle", "%.2f" % lever)
	await _feels(jet, "a jet")
	_spawner.remove(jet.instance_id)

	var wreck := _make("jet", Vector3(4030, 0.6, 100), {"mass": 400.0}, {})
	await _drive(wreck, GSVehicleCommand.make(0.0, 0.0, 0.0), 30)
	var gone: Array[bool] = []
	wreck.chassis.connect(&"impacted", func(_change: float, _amount: float) -> void:
		gone.append(true)
		_spawner.remove(wreck.instance_id))
	wreck.body().linear_velocity = Vector3(0, 0, -40)
	wreck.chassis.call(&"drive", GSVehicleCommand.make(0.0, 0.0, 0.0), TICK)
	t._check(gone.size() == 1, "a crash may remove the vehicle in the middle of its tick")
	await t.get_tree().physics_frame
	t._done()


func _test_heli() -> void:
	t._section("a helicopter")
	var heli := _make("heli", Vector3(3975, 0.8, -200), {"mass": 400.0, "engine_force": 0.0, "suspension_travel": 0.3}, {"spool_up": 1.0})
	var body := heli.body()
	var hurt: Array[float] = []
	heli.chassis.connect(&"impacted", func(_change: float, amount: float) -> void: hurt.append(amount))
	await _drive(heli, null, 60)
	# The skids spring back as the rotor takes the weight, so creep is measured once it has spun up.
	await _drive(heli, GSVehicleCommand.make(0.0, 0.0, 0.0), 120)
	var at := body.global_position
	await _drive(heli, GSVehicleCommand.make(0.0, 0.0, 0.0), 120)
	var crept := body.global_position.distance_to(at)
	t._check(crept < 0.1 and float(heli.chassis.call(&"rotor")) > 0.99, "sits on its skids with the rotor up", "%.3f m" % crept)
	await _drive(heli, GSVehicleCommand.make(1.0, 0.0, 0.0), 180)
	t._check(body.global_position.y > at.y + 5.0, "takes off on the collective", "%.1f m" % body.global_position.y)
	await _drive(heli, GSVehicleCommand.make(0.0, 0.0, 0.0), 240)
	var climb := body.linear_velocity.y
	t._check(absf(climb) < 0.5 and body.global_transform.basis.y.y > 0.98, "hovers level with it let go", "%.2f m/s" % climb)
	var cyclic := GSVehicleCommand.make(0.2, 0.0, 0.0)
	cyclic.pitch = -0.4
	await _drive(heli, cyclic, 40)
	await _drive(heli, GSVehicleCommand.make(0.2, 0.0, 0.0), 1)
	var nose := -body.global_transform.basis.z.y
	# The tilted rotor takes a moment to build speed.
	await _drive(heli, GSVehicleCommand.make(0.2, 0.0, 0.0), 90)
	t._check(nose < -0.1 and heli.forward_speed() > 1.0, "noses down and goes forward", "%.1f m/s" % heli.forward_speed())
	await _drive(heli, GSVehicleCommand.make(0.0, 0.0, 0.0), 180)
	var roll := GSVehicleCommand.make(0.0, 0.0, 0.0)
	roll.roll = 0.3
	await _drive(heli, roll, 30)
	t._check(body.global_transform.basis.x.y < -0.08, "banks right on the stick", "%.2f" % body.global_transform.basis.x.y)
	await _drive(heli, GSVehicleCommand.make(0.0, 0.0, 0.0), 180)
	var heading := -body.global_transform.basis.z
	var pedal := GSVehicleCommand.make(0.0, 0.0, 0.0)
	pedal.yaw = 1.0
	await _drive(heli, pedal, 60)
	var turned := rad_to_deg(heading.signed_angle_to(-body.global_transform.basis.z, Vector3.UP))
	t._check(turned < -20.0, "turns right on the right pedal", "%.1f degrees" % turned)
	# The project settings can name another default gravity than the space was made with: the body feels the space's.
	heli.chassis.set("_gravity", 20.0)
	body.linear_velocity = Vector3.ZERO
	await _drive(heli, GSVehicleCommand.make(-1.0, 0.0, 0.0), 90)
	t._check(body.linear_velocity.y < -1.0, "comes down on the collective whatever the project settings say", "%.2f m/s" % body.linear_velocity.y)
	await _drive(heli, GSVehicleCommand.make(0.0, 0.0, 0.0), 120)
	t._check(hurt.is_empty(), "with no damage so far", str(hurt))
	body.global_position = Vector3(3975, 25.0, -200)
	body.global_transform.basis = Basis.IDENTITY
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	await _drive(heli, null, 420)
	t._check(not hurt.is_empty() and body.global_position.y < 3.0, "falls and is hurt with nobody flying", "%s at %.1f m" % [hurt, body.global_position.y])
	body.global_transform.basis = Basis.IDENTITY
	heli.def.meta["mounts"] = [{"seat": "gunner", "yaw_center_deg": 90.0, "yaw_limit_deg": 60.0}]
	var crew := preload("res://addons/gs_vehicle/crew/gs_vehicle_crew.gd")
	t._check(crew._bears(heli, &"gunner", Vector2(PI * 0.5, 0.0)) and not crew._bears(heli, &"gunner", Vector2(-PI * 0.5, 0.0)), "a bot gunner holds fire outside the door's arc")
	_spawner.remove(heli.instance_id)
	await t.get_tree().physics_frame
	t._done()


func _test_slope() -> void:
	t._section("parked on a slope")
	var hill: StaticBody3D = t._wall(Vector3(6000, 0, 0), Vector3(60, 1, 60))
	hill.rotation.x = deg_to_rad(12.0)
	await t.get_tree().physics_frame
	for kind: String in ["tracked", "bike"]:
		var parked := _make(kind, Vector3(6000, 1.2, 0), {"mass": 400.0, "brake_force": 3000.0, "suspension_travel": 0.3})
		parked.body().global_transform.basis = hill.global_transform.basis
		var hold := GSVehicleCommand.make(0.0, 0.0, 0.0 if kind == "tracked" else 1.0)
		await _drive(parked, hold, 90)
		var at := parked.position()
		await _drive(parked, hold, 180)
		var crept := parked.position().distance_to(at)
		t._check(crept < 0.1, "a %s stays where it is" % kind, "%.3f m in 3 s" % crept)
		_spawner.remove(parked.instance_id)
		await t.get_tree().physics_frame
	var empty := _make("bike", Vector3(6000, 1.2, 0), {"mass": 400.0, "brake_force": 3000.0, "suspension_travel": 0.3})
	empty.body().global_transform.basis = hill.global_transform.basis
	var left_at := Vector3.ZERO
	for i in 270:
		_spawner.tick(TICK)
		await t.get_tree().physics_frame
		if i == 89:
			left_at = empty.position()
	var rolled := empty.position().distance_to(left_at)
	t._check(rolled < 0.1, "a bike nobody is on holds the slope", "%.3f m in 3 s" % rolled)
	_spawner.remove(empty.instance_id)
	await t.get_tree().physics_frame
	hill.queue_free()
	t._done()


func _test_step() -> void:
	t._section("the native tick against the script's")
	var tuning := {"mass": 400.0, "engine_force": 3000.0, "brake_force": 3000.0, "top_speed": 15.0, "suspension_travel": 0.3}
	for kind: String in ["tracked", "bike", "boat", "jet", "heli"]:
		var ends: Array[Transform3D] = []
		var stepped := false
		var whole := false
		var states: Array[PackedFloat64Array] = []
		for native: bool in [true, false]:
			Craft.native_solve = native
			var numbers := {"water_level": 0.0} if kind == "boat" else {}
			var vehicle := _make(kind, Vector3(5000 if kind == "boat" else 3985, 0.6, 60), tuning, numbers)
			stepped = stepped or vehicle.chassis.get("_stepper") != null
			await _drive(vehicle, GSVehicleCommand.make(0.8, 0.3, 0.0), 90)
			whole = whole or vehicle.chassis.get("_whole") == true
			states.append((vehicle.chassis.get("_state") as PackedFloat64Array).duplicate())
			ends.append(vehicle.body().global_transform)
			_spawner.remove(vehicle.instance_id)
			await t.get_tree().physics_frame
		Craft.native_solve = true
		var apart := ends[0].origin.distance_to(ends[1].origin)
		t._check(apart < 0.001, "a %s ends in the same place" % kind, "%.6f m apart after 90 ticks, native %s" % [apart, stepped])
		t._check(stepped or not ClassDB.class_exists(Craft.NATIVE_CLASS), "and its tick ran in Rust when that is loaded")
		var has_tick := ClassDB.class_has_method(Craft.NATIVE_CLASS, &"tick") if ClassDB.class_exists(Craft.NATIVE_CLASS) else false
		t._check(whole == has_tick and states[0] == states[1], "as one call, with the same state", "whole %s, %s / %s" % [whole, states[0], states[1]])
	await _step_overrides()
	await _step_bodies()
	await _step_handover()
	t._done()


func _step_overrides() -> void:
	var def := GSVehicleDef.make(&"craft_override", t.SKIFF)
	def.kind = GSVehicleDef.Kind.CUSTOM
	def.chassis_script_path = "res://fixtures/craft_override.gd"
	def.seats = [GSVehicleSeat.make(&"driver", true)]
	def.tunables = GSVehicleTunables.new()
	_spawner.catalogue.add(def)
	var own := _spawner.spawn(def.id, Vector3(3985, 0.6, 60))
	await _drive(own, GSVehicleCommand.make(1.0, 0.0, 0.0), 10)
	t._check(int(own.chassis.get("solved")) == 10 and own.chassis.get("_stepper") == null, "a game's own solve runs with GameSpice Sim on")
	_spawner.remove(own.instance_id)

	def = GSVehicleDef.make(&"craft_params_override", t.SKIFF)
	def.kind = GSVehicleDef.Kind.CUSTOM
	def.chassis_script_path = "res://fixtures/craft_params_override.gd"
	def.seats = [GSVehicleSeat.make(&"driver", true)]
	def.tunables = GSVehicleTunables.new()
	_spawner.catalogue.add(def)
	own = _spawner.spawn(def.id, Vector3(3985, 0.6, 60))
	await _drive(own, GSVehicleCommand.make(1.0, 0.0, 0.0), 10)
	t._check(int(own.chassis.get("asked")) == 10 and own.chassis.get("_whole") == false, "and its own numbers are asked every tick")
	var body := own.body()
	var before := body.inertia
	body.mass *= 2.0
	await _drive(own, GSVehicleCommand.make(1.0, 0.0, 0.0), 1)
	t._check(body.inertia.is_equal_approx(before * 2.0), "the inertia follows the mass", "%s from %s" % [body.inertia, before])
	_spawner.remove(own.instance_id)


func _step_bodies() -> void:
	var heavy := _make("tracked", Vector3(3985, 0.6, 60), {"mass": 400.0})
	await _drive(heavy, GSVehicleCommand.make(0.0, 0.0, 0.0), 2)
	var body := heavy.body()
	var before := body.inertia
	body.mass *= 0.5
	await _drive(heavy, GSVehicleCommand.make(0.0, 0.0, 0.0), 1)
	t._check(body.inertia.is_equal_approx(before * 0.5), "on the one call too", "%s from %s" % [body.inertia, before])
	var shape: CollisionShape3D = null
	for child in body.get_children():
		if child is CollisionShape3D:
			shape = child
	shape.position.y += 0.5
	heavy.chassis.tunables.centre_of_mass_drop = 0.2
	heavy.chassis.apply_body()
	t._check(is_equal_approx(body.center_of_mass.y, shape.position.y - 0.2), "the centre of mass drops from the shape's middle", str(body.center_of_mass))
	_spawner.remove(heavy.instance_id)

	var def := GSVehicleDef.make(&"offset_hover", t.SKIFF)
	def.kind = GSVehicleDef.Kind.HOVER
	def.seats = [GSVehicleSeat.make(&"driver", true)]
	def.tunables = GSVehicleTunables.new()
	def.tunables.centre_of_mass_drop = 0.4
	_spawner.catalogue.add(def)
	var hover := _spawner.spawn(def.id, Vector3(3985, 0.6, 60))
	body = hover.body()
	for child in body.get_children():
		if child is CollisionShape3D:
			child.position.y += 0.6
	hover.chassis.apply_body()
	t._check(body.center_of_mass.is_equal_approx(Vector3(0.0, -0.4, 0.0)), "any other chassis drops it from the origin", str(body.center_of_mass))
	_spawner.remove(hover.instance_id)


func _step_handover() -> void:
	var swapped := _make("tracked", Vector3(3985, 0.6, 60), {"mass": 400.0})
	swapped.chassis.set("crash_speed", 5.0)
	var idle := GSVehicleCommand.make(0.0, 0.0, 0.0)
	var was: bool = Craft.native_solve
	await _drive(swapped, idle, 2)
	Craft.native_solve = false
	swapped.body().linear_velocity = Vector3(0.0, 15.0, 0.0)
	await _drive(swapped, idle, 1)
	var crashes := [0]
	swapped.chassis.connect("impacted", func(_change: float, _amount: float) -> void: crashes[0] += 1)
	Craft.native_solve = was
	await _drive(swapped, idle, 1)
	t._check(crashes[0] == 0, "speed gained while script drove is no crash to Rust", str(crashes[0]))
	_spawner.remove(swapped.instance_id)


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

	var turret := Node3D.new()
	turret.name = "Turret"
	turret.rotation.y = 0.25
	tank.node.add_child(turret)
	tank.def.meta["mounts"] = [{"id": "gun", "seat": "driver", "yaw_path": "Turret", "pitch_path": "Turret",
		"weapon": {"rof_rpm": 1000.0, "magazine": 4, "reload_s": 0.5}}]
	var runs: Array[Array] = []
	for native: bool in [true, false]:
		Mounts.native_step = native
		turret.rotation = Vector3(0.0, 0.25, 0.0)
		var gun := Mounts.new()
		gun.setup(tank)
		gun.set_aim(&"driver", -2.0, 0.3)
		var run: Array = []
		for i in 200:
			gun.step(TICK)
			run.append_array([gun.try_fire(&"gun").is_empty(), gun.ammo(&"gun"), turret.rotation])
		runs.append(run)
	Mounts.native_step = true
	t._check(runs[0] == runs[1], "the native mounts step turns, fires and reloads as the script's does")

	var fast: Array = [{"id": "fast", "seat": "driver", "weapon": {"rof_rpm": 1000.0}}]
	tank.def.meta["mounts"] = fast
	var quick := Mounts.new()
	quick.setup(tank)
	var shots := 0
	var ticks := 600
	for i in ticks:
		quick.step(TICK)
		shots += 0 if quick.try_fire(&"fast").is_empty() else 1
	var due := ticks * TICK * 1000.0 / 60.0
	t._check(absf(shots - due) <= 1.5, "a held trigger fires at the weapon's rate, not the tick's", "%d shots, %.1f due" % [shots, due])
	_spawner.remove(tank.instance_id)
	t._done()
