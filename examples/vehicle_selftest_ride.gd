extends RefCounted

## How high a vehicle stands on its suspension, and whose cap holds it there.

var t: Node


func _init(suite: Node) -> void:
	t = suite


func test_ride_height() -> void:
	t._section("ride height")
	var ground: Node = t._wall(Vector3(1000, -0.5, -150), Vector3(30, 1, 40))
	var light_up: float = await _settled_height(800.0, Vector3(992, 1.0, -150))
	var heavy_up: float = await _settled_height(2600.0, Vector3(1008, 1.0, -150))
	# car.tscn's hull starts 0.1 m over its origin: a car lying on it is at -0.1.
	t._check(absf(light_up - heavy_up) < 0.05 and light_up > 0.0, "a heavy car stands as high on its wheels as a light one",
		"hulls %.2f m and %.2f m off the ground" % [heavy_up + 0.1, light_up + 0.1])
	ground.queue_free()

	# 800 kg over four wheels asks 7840 N a wheel, well under what this scene is given.
	var spawner: GSVehicleSpawner = t._spawner()
	var body := (load(t.CAR) as PackedScene).instantiate() as Node3D
	var wheels := body.find_children("*", "VehicleWheel3D", true, false)
	for wheel: VehicleWheel3D in wheels:
		wheel.suspension_max_force = 30000.0
	t._world.add_child(body)
	spawner.adopt(body, &"jeep")
	t._check(wheels.all(func(w: VehicleWheel3D) -> bool: return is_equal_approx(w.suspension_max_force, 30000.0)),
		"a suspension cap a scene authored above its share is kept",
		"first wheel %.0f N" % (wheels[0] as VehicleWheel3D).suspension_max_force)
	spawner.queue_free()
	body.queue_free()
	await t.get_tree().physics_frame
	t._done()


func _settled_height(mass: float, at: Vector3) -> float:
	var spawner: GSVehicleSpawner = t._spawner()
	var def: GSVehicleDef = t._jeep()
	def.id = &"weighed"
	def.tunables.mass = mass
	spawner.catalogue.add(def)
	var car: GSVehicleInstance = spawner.spawn(&"weighed", at)
	for i in 180:
		await t.get_tree().physics_frame
	var height := car.position().y
	spawner.queue_free()
	await t.get_tree().physics_frame
	return height
