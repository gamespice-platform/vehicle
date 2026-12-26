extends RefCounted

## Bot pilots: GameSpice Sim's stick against the script's, and aircraft flown by the crew at a wall and into a gun run.

const TICK := 1.0 / 60.0
const Pilot := preload("res://addons/gs_vehicle/crew/gs_vehicle_pilot.gd")
const Crew := preload("res://addons/gs_vehicle/crew/gs_vehicle_crew.gd")
const CraftTests := preload("vehicle_selftest_craft.gd")
## Physics runs this many times faster than the clock, at the same length of tick.
const FAST := 4

var t: Node
var _craft: RefCounted


func _init(suite: Node) -> void:
	t = suite


func test_pilots() -> void:
	_test_parity()
	_craft = CraftTests.new(t)
	_craft._spawner = t._spawner()
	var hz := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = hz * FAST
	Engine.time_scale = FAST
	await _test_wall()
	await _test_dive()
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = hz
	_craft._spawner.queue_free()
	await t.get_tree().physics_frame


func _test_parity() -> void:
	t._section("a bot pilot, native against script")
	var waived: bool = t.NativeTests.new(t)._waived(Pilot.NATIVE_CLASS)
	var here := ClassDB.class_exists(Pilot.NATIVE_CLASS)
	t._check(here or waived, "GameSpice Sim's pilot class is loaded")
	var rows: Array[String] = []
	var turned := 0
	var rng := RandomNumberGenerator.new()
	for native: bool in [false, true]:
		Pilot.native = native
		rng.seed = 19
		var row := PackedStringArray()
		for flight in 60:
			var pilot := Pilot.new()
			pilot.begin(flight % 2 == 0, rng.randf_range(-20, 20))
			for tick in 60:
				var at := Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.6, 0.6), rng.randf_range(-3, 3), rng.randf_range(-0.6, 0.6))),
					Vector3(rng.randf_range(-50, 50), rng.randf_range(0, 130), rng.randf_range(-50, 50)))
				if tick % 6 == 0:
					var speed := rng.randf_range(0, 90)
					row.append(var_to_str(pilot.looks(at, Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.4, 0.4), rng.randf_range(-1, 1)) * speed).to_byte_array()))
					var clear := PackedFloat64Array()
					for i in 5:
						clear.append(rng.randf_range(0, 90) if rng.randi() % 2 == 0 else INF)
					pilot.found(clear)
				var to := Vector3(rng.randf_range(-300, 300), rng.randf_range(0, 60), rng.randf_range(-300, 300))
				var stick := pilot.fly(at, to, rng.randi() % 3, TICK)
				turned += int(absf(stick[3]) > 0.0)
				row.append(var_to_str(stick.to_byte_array()))
		rows.append("\n".join(row))
	Pilot.native = true
	t._check((rows[0] == rows[1] or not here) and turned > 1000, "looks and flies the same, bit for bit", "%d turns" % turned)
	t._done()


## Flies [param vehicle] with a crew of one for up to [param ticks], until [param done] says so. The highest and lowest it
## was, whether it hit anything, and the ticks it fired.
func _fly(crew: RefCounted, vehicle: GSVehicleInstance, ticks: int, done: Callable) -> Dictionary:
	var out := {"top": -INF, "low": INF, "hits": 0, "fired": 0, "done": false}
	var chassis := vehicle.chassis as GSVehicleChassis
	var hit := func(_change: Variant, _amount: Variant) -> void: out["hits"] += 1
	chassis.connect(&"impacted", hit)
	for i in ticks:
		var act: Dictionary = crew.think(&"bot", vehicle, &"driver", TICK)
		chassis.drive(act["command"], TICK)
		await t.get_tree().physics_frame
		var height := vehicle.position().y
		out["top"] = maxf(out["top"], height)
		out["low"] = minf(out["low"], height)
		out["fired"] += int(act["fire"])
		if done.call():
			out["done"] = true
			break
	chassis.disconnect(&"impacted", hit)
	return out


func _test_wall() -> void:
	t._section("a bot's helicopter meets a wall")
	var ground: StaticBody3D = t._wall(Vector3(8000, -0.5, -200), Vector3(600, 1, 800))
	# Taller than it cruises and too wide to slip past.
	var wall: StaticBody3D = t._wall(Vector3(8000, 35, -200), Vector3(400, 70, 6))
	var heli: GSVehicleInstance = _craft._make("heli", Vector3(8000, 0.6, 0), {"mass": 400.0, "engine_force": 0.0, "suspension_travel": 0.3}, {"spool_up": 1.0})
	await _craft._drive(heli, GSVehicleCommand.make(0.0, 0.0, 0.0), 30)
	var goal := Vector3(8000, 0, -420)
	var crew := Crew.new()
	crew.flies = func(_vehicle: Object) -> bool: return true
	crew.goal = func(_bot: StringName) -> Variant: return goal
	var near := func() -> bool: return Vector2(heli.position().x - goal.x, heli.position().z - goal.z).length() < 100.0
	var flown: Dictionary = await _fly(crew, heli, 6000, near)
	t._check(flown["hits"] == 0, "never touches it", "%d hits" % flown["hits"])
	t._check(flown["done"] and flown["top"] > 70.0, "and goes over it to the far side", "%.0f m up, at %s" % [flown["top"], heli.position()])
	var after: Dictionary = await _fly(crew, heli, 1800, func() -> bool: return heli.position().y < 60.0)
	t._check(after["done"] and after["hits"] == 0, "then comes back down to its own height", "%.0f m" % heli.position().y)
	wall.queue_free()
	ground.queue_free()
	t._done()


func _test_dive() -> void:
	t._section("a bot's jet makes a gun run")
	var ground: StaticBody3D = t._wall(Vector3(20000, -0.5, 0), Vector3(8000, 1, 8000))
	var jet: GSVehicleInstance = _craft._make("jet", Vector3(20000, 0.6, 1200), {"mass": 400.0, "engine_force": 4000.0, "brake_force": 3000.0, "suspension_travel": 0.3},
		{"stall_speed": 30.0, "corner_speed": 50.0})
	jet.def.seats[0].may_fire = true
	await _craft._drive(jet, GSVehicleCommand.make(0.0, 0.0, 0.0), 30)
	var crew := Crew.new()
	crew.flies = func(_vehicle: Object) -> bool: return true
	crew.target = func(_bot: StringName, _from: Vector3) -> Variant: return Vector3(20000, 0, 0)
	# One thought on the runway, which is the height it flies by, then into the air.
	crew.think(&"bot", jet, &"driver", TICK)
	var body := jet.body()
	body.global_position = Vector3(20000, 120, 1000)
	body.linear_velocity = Vector3(0, 0, -60)
	await t.get_tree().physics_frame
	var flown: Dictionary = await _fly(crew, jet, 3000, func() -> bool: return false)
	t._check(flown["fired"] > 0, "fires on what it dives at", "%d ticks" % flown["fired"])
	t._check(flown["hits"] == 0 and flown["low"] > 5.0, "and pulls out above the ground every time", "%.0f to %.0f m" % [flown["low"], flown["top"]])
	ground.queue_free()
	t._done()
