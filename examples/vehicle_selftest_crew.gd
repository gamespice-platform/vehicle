extends RefCounted

## The bot driver and the crew's aim: GameSpice Sim's answers against the script's.

const Driver := preload("res://addons/gs_vehicle/runtime/gs_vehicle_driver.gd")
const Crew := preload("res://addons/gs_vehicle/crew/gs_vehicle_crew.gd")

var t: Node


class Turret extends RefCounted:
	var node := Node3D.new()
	var def := {"meta": {"mounts": [{"seat": "gun", "yaw_center_deg": 30.0, "yaw_limit_deg": 60.0}]}}
	var at := Vector3.ZERO

	func position() -> Vector3:
		return at


func _init(suite: Node) -> void:
	t = suite


func test_crew_native() -> void:
	t._section("the bot driver and crew aim, native against script")
	var waived: bool = t.NativeTests.new(t)._waived(Driver.NATIVE_CLASS)
	var here := ClassDB.class_exists(Driver.NATIVE_CLASS) and ClassDB.class_exists(Crew.NATIVE_CLASS)
	t._check(here or waived, "GameSpice Sim's driver and crew classes are loaded")
	var drives: Array = []
	var aims: Array = []
	var states := {}
	var fired := {}
	var turret := Turret.new()
	t.add_child(turret.node)
	for native: bool in [false, true]:
		Driver.native = native
		Crew.native = native
		var rng := RandomNumberGenerator.new()
		rng.seed = 41
		var rows: Array = []
		for run in 200:
			var driver := Driver.new()
			driver.target_speed = rng.randf_range(2, 40)
			driver.look_ahead = rng.randf_range(-1, 8)
			driver.counter_steer_reversing = run % 3 != 0
			var route := PackedVector3Array()
			for i in rng.randi_range(0, 4):
				route.append(Vector3(rng.randf_range(-40, 40), rng.randf_range(-3, 3), rng.randf_range(-40, 40)))
			driver.set_route(route)
			var at := Vector3.ZERO
			var basis := Basis.from_euler(Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(-PI, PI), rng.randf_range(-0.3, 0.3)))
			var speed := 0.0 if run % 2 == 0 else rng.randf_range(-20, 30)
			for tick in 60:
				var command := driver.drive_from(at, -basis.z, basis.x, -basis.z * speed, 0.05)
				rows.append(var_to_str([command.throttle, command.steer, command.brake, command.handbrake,
					driver.state, driver.index, driver._stuck_for, driver._reversing_for]))
				states[driver.state] = true
				at += -basis.z * speed * 0.05
				if tick % 20 == 19:
					at = driver.current_waypoint(at)
		drives.append(rows)
		var crew := Crew.new()
		var looks: Array = []
		for n in 2000:
			turret.at = Vector3(rng.randf_range(-20, 20), rng.randf_range(-3, 3), rng.randf_range(-20, 20))
			turret.node.basis = Basis.from_euler(Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(-PI, PI), rng.randf_range(-0.4, 0.4))).scaled(Vector3.ONE * rng.randf_range(0.5, 2.0))
			var out := {}
			crew._look(turret, &"gun" if n % 4 != 0 else &"other", n % 5 != 0,
				Vector3(rng.randf_range(-90, 90), rng.randf_range(-30, 30), rng.randf_range(-90, 90)), out)
			looks.append(var_to_str([out["aim"], out["fire"]]))
			fired[out["fire"]] = true
		aims.append(looks)
	Driver.native = true
	Crew.native = true
	turret.node.queue_free()
	t._check((drives[0] == drives[1] or not here) and states.size() == 4, "drives the same, bit for bit", "%d states" % states.size())
	t._check((aims[0] == aims[1] or not here) and fired.size() == 2, "aims and holds fire the same")
	t._done()
