extends RefCounted

## The animator: meta to nodes, off a moved body only, and the native kernel against its script twin.

const Animator := preload("../addons/gs_vehicle/client/gs_vehicle_animator.gd")
const Native := preload("vehicle_selftest_native.gd")
const TICK := 1.0 / 60.0

var t: Node


class Def:
	extends RefCounted
	var meta: Dictionary = {}


func _init(suite: Node) -> void:
	t = suite


func test_animator() -> void:
	t._section("animator")
	var def := Def.new()
	def.meta = JSON.parse_string(JSON.stringify({"anim": {
		"wheelbase": 3.0, "half_track": 1.0, "guns": ["main"],
		"parts": [
			{"path": "Wheel", "ops": [["turn", "free_steer", 1, [0, 1, 0]], ["turn", "dist_l", -2.0, [1, 0, 0]]]},
			{"path": "Barrel", "ops": [["move", "recoil0", 0.3, [0, 0, 1]]]},
		],
		"flames": [{"path": "Barrel", "radius": 0.2, "length": 1.0}],
	}}))
	t._check(Animator.attach(t._world, def) == null or DisplayServer.get_name() != "headless", "a headless server gets no animator")

	Animator.native = false
	var by_script: Array = await _drive(def)
	Animator.native = true
	var wheel: Transform3D = by_script[0]
	t._check(not wheel.basis.is_equal_approx(Basis.IDENTITY), "a frozen mirror's wheel turns as it is moved")
	t._check(by_script[2] > 0.05, "a shot draws the barrel back", str(by_script[2]))
	var by_native: Array = await _drive(def)
	t._check(Native.new(t)._waived(Animator.NATIVE_CLASS) or bool(by_native[3]), "the native kernel ran")
	t._check(wheel.is_equal_approx(by_native[0]), "native wheel as the script's", "%s / %s" % [wheel, by_native[0]])
	t._check((by_script[1] as Transform3D).is_equal_approx(by_native[1]), "native barrel as the script's")
	await _park(def)
	await _doors()
	await _wake()
	_done()


## A door swings when its seat changes hands, and not for who was aboard at the first look.
func _doors() -> void:
	var body := Node3D.new()
	var source := AnimationPlayer.new()
	source.name = "Anim"
	var library := AnimationLibrary.new()
	for clip: String in ["left", "right"]:
		var motion := Animation.new()
		motion.length = 1.0
		library.add_animation(clip, motion)
	source.add_animation_library(&"", library)
	body.add_child(source)
	t._world.add_child(body)
	var def := Def.new()
	def.meta = {"anim": {"clips": {"doors": {"driver": "left", "mate": "right"}}}}
	var animator: Node = Animator.attach(body, def, true)
	animator.crew({&"mate": &"bot"})
	var doors: Dictionary = animator.get("_doors")
	var left: AnimationPlayer = doors[&"driver"][0]
	var right: AnimationPlayer = doors[&"mate"][0]
	t._check(not left.is_playing() and not right.is_playing(), "the first crew seen moves no door")
	animator.crew({&"mate": &"bot", &"driver": &"me"})
	t._check(left.is_playing() and not right.is_playing(), "boarding swings that seat's door alone")
	animator.crew({&"driver": &"me"})
	t._check(right.is_playing(), "leaving swings it too")
	body.queue_free()
	await t.get_tree().process_frame


## A hull leaves foam while it makes way, not at rest and not for a respawn jump.
func _wake() -> void:
	var body := Node3D.new()
	var stern := Node3D.new()
	stern.name = "Stern"
	body.add_child(stern)
	t._world.add_child(body)
	var def := Def.new()
	def.meta = {"anim": {"wake": {"path": "Stern", "min_speed": 2.0}}}
	var animator: Node = Animator.attach(body, def, true)
	var foam := stern.get_node_or_null(^"Wake") as CPUParticles3D
	t._check(foam != null and not foam.emitting, "a still hull leaves no wake")
	animator.call(&"_wake_tick", 2.0)
	body.position.x += 1.0
	animator.call(&"_wake_tick", 2.0)
	t._check(foam != null and foam.emitting, "a hull under way leaves one")
	body.position.x += 50.0
	animator.call(&"_wake_tick", 2.0)
	t._check(foam != null and not foam.emitting, "a respawn jump is not way made")
	body.queue_free()
	await t.get_tree().process_frame


## A vehicle nobody feeds: parked while still, occupied while it moves.
func _park(def: Def) -> void:
	var body := Node3D.new()
	t._world.add_child(body)
	var animator: Node = Animator.attach(body, def, true)
	animator.set_process(false)
	animator.set_physics_process(false)
	for i: int in 30:
		animator._physics_process(TICK)
		animator._process(TICK)
	t._check(int(animator.get("_flags")) & 6 == 6, "an unfed still vehicle is parked", str(animator.get("_flags")))
	for i: int in 90:
		body.position.z -= 8.0 * TICK
		animator._physics_process(TICK)
		animator._process(TICK)
	t._check(int(animator.get("_flags")) & 6 == 0, "an unfed moving vehicle is not", str(animator.get("_flags")))
	body.queue_free()
	await t.get_tree().process_frame


## Drives a bare body round a curve for two seconds: [wheel, barrel, barrel travel, ran native].
func _drive(def: Def) -> Array:
	var body := Node3D.new()
	for title: String in ["Wheel", "Barrel"]:
		var child := Node3D.new()
		child.name = title
		body.add_child(child)
	t._world.add_child(body)
	var animator: Node = Animator.attach(body, def, true)
	animator.set_process(false)
	animator.set_physics_process(false)
	var yaw := 0.0
	var at := Vector3(0, 1, 0)
	for i: int in 120:
		yaw += 0.4 * TICK
		at += Basis(Vector3.UP, yaw) * Vector3(0, 0, -8.0 * TICK)
		body.global_transform = Transform3D(Basis(Vector3.UP, yaw), at)
		if i == 115:
			animator.fire()
		animator._physics_process(TICK)
		animator._process(TICK)
	var wheel: Transform3D = (body.get_node("Wheel") as Node3D).transform
	var barrel: Transform3D = (body.get_node("Barrel") as Node3D).transform
	var kernel: Object = animator.get("_solver")
	var out := [wheel, barrel, barrel.origin.z, kernel != null and kernel.is_class("GSSimVehicleAnim")]
	body.queue_free()
	await t.get_tree().process_frame
	return out


func _done() -> void:
	t._done()
