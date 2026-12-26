extends Node

## Animates one drawn vehicle from its definition's [code]meta.anim[/code] and the node's motion, so a replicated
## mirror animates like a simulated body. Client only. The keys are in [code]docs/driving.md[/code].

# hot-script: one call a frame; the arithmetic and node writes are GSSimVehicleAnim, its twin is gs_vehicle_anim_script.gd

const ScriptAnim := preload("gs_vehicle_anim_script.gd")
const NATIVE_CLASS := &"GSSimVehicleAnim"
const SOURCES: PackedStringArray = [
	"dist_l", "dist_r", "steer", "pitch", "roll", "yaw", "burn", "free_l", "free_r", "free_steer",
	"recoil0", "recoil1", "recoil2", "recoil3", "rotor",
]
const OPS: Dictionary[String, int] = {"move": 0, "turn": 1, "uv": 2, "scale": 3}
## Never fed, a vehicle faster than this counts as occupied.
const MOVING_SPEED := 1.3
## Past this from the camera the wheels stop feeling for the ground.
const RAY_RANGE := 80.0
const Ground := preload("gs_vehicle_anim_ground.gd")

## Off to run the script twin.
static var native := true

var _def: Object = null
var _body: Node3D = null
var _solver: Object = null
var _inputs := PackedFloat64Array([0.0, 0.0, 0.0])
var _fed := false
var _occupied := false
var _moving := false
var _last_at := Vector3.ZERO
var _flags := -1
var _height_wait := 0.0
var _rigid: RigidBody3D = null
var _viewport: Viewport = null
var _ray: PhysicsRayQueryParameters3D = null
var _ray_nodes: Array[Node3D] = []
var _ray_rest := PackedVector3Array()
var _ray_radius := PackedFloat32Array()
var _ray_travel := PackedFloat32Array()
## One AnimationPlayer a clip group, so the canopy does not cut the gear short.
var _players: Array[AnimationPlayer] = []
var _player_bits := PackedInt32Array()
var _player_on: PackedStringArray = []
var _player_off: PackedStringArray = []
var _guns: PackedStringArray = []
var _rounds: Dictionary[StringName, int] = {}
## Seat id to the AnimationPlayer and clip of its door; who was in each at the last [method crew].
var _doors: Dictionary[StringName, Array] = {}
var _crew: Dictionary = {}
var _crew_seen := false
var _wake: CPUParticles3D = null
var _wake_from := Vector3.INF


## Adds an animator under [param vehicle_node] when its definition asks for one and there is a screen to draw on.
static func attach(vehicle_node: Node3D, def: Object, headless_too: bool = false) -> Node:
	if vehicle_node == null or def == null or (not headless_too and DisplayServer.get_name() == "headless"):
		return null
	var anim: Variant = def.get("meta").get("anim")
	if not anim is Dictionary:
		return null
	var out: Node = (load("res://addons/gs_vehicle/client/gs_vehicle_animator.gd") as GDScript).new()
	out.name = "VehicleAnimator"
	out.set("_def", def)
	vehicle_node.add_child(out)
	return out


## Whether anyone is aboard. Never fed, the vehicle counts as parked whenever it is still.
## A game that feeds knows better: an idling vehicle keeps its stand up and its canopy shut.
func feed(occupied: bool) -> void:
	_fed = true
	_occupied = occupied


## A shot from [param mount]; empty is the first gun.
func fire(mount: StringName = &"") -> void:
	if _solver != null:
		# perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
		_solver.call(&"fire", maxi(_guns.find(String(mount)), 0))


## The rounds left on [param mount]; a fall is a shot.
func ammo(mount: StringName, rounds: int) -> void:
	if rounds < _rounds.get(mount, rounds):
		fire(mount)
	_rounds[mount] = rounds


## Who sits where, seat id to rider. A seat that gained or lost its rider opens and shuts its
## door ([code]meta.anim.clips.doors[/code]); the first call only says who is already aboard.
# hot-script: one Dictionary compare a frame; AnimationPlayer calls only when a seat changes
func crew(occupants: Dictionary) -> void:
	if _doors.is_empty() or (_crew_seen and occupants == _crew):
		return
	if _crew_seen:
		for seat: StringName in _doors:
			if occupants.get(seat) != _crew.get(seat):
				var player: AnimationPlayer = _doors[seat][0]
				player.stop()
				player.play(_doors[seat][1])
	_crew = occupants.duplicate()
	_crew_seen = true


## Where the vehicle is over the world is asked from the physics tick alone.
# hot-script: ground queries and one distance check; the arithmetic is GSSimVehicleAnim
func _physics_process(delta: float) -> void:
	if _solver == null:
		return
	if not _body.is_visible_in_tree():
		return
	_height_wait -= delta
	if _height_wait <= 0.0:
		_height_wait = 0.25
		var here := _body.global_position
		_moving = here.distance_squared_to(_last_at) > MOVING_SPEED * MOVING_SPEED / 16.0
		_last_at = here
		if not _players.is_empty():
			_inputs[1] = Ground.height(_body, _ray, _body.global_position)
	if not _ray_nodes.is_empty():
		_feel_ground(_body.global_transform)


# hot-script: reads the transform and makes one GSSimVehicleAnim.step call
func _process(delta: float) -> void:
	if _solver == null or not _body.is_visible_in_tree():
		return
	var at := _body.global_transform
	_inputs[0] = 1.0 if (_occupied if _fed else _moving) else 0.0
	_inputs[2] = 1.0 if _rigid == null or _rigid.freeze else 0.0
	# perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	var flags: int = _solver.call(&"step", delta, at, _inputs)
	if flags != _flags:
		_play(flags)


func _ready() -> void:
	if not _build():
		set_physics_process(false)
		set_process(false)


func _build() -> bool:
	_body = get_parent() as Node3D
	var meta: Dictionary = _def.get("meta")
	var anim: Dictionary = meta.get("anim", {})
	if _body == null or anim.is_empty():
		return false
	_rigid = _body as RigidBody3D
	_last_at = _body.global_position
	_viewport = get_viewport()
	var rays: Array = anim.get("rays", [])
	for entry: Dictionary in rays:
		var wheel := _body.get_node_or_null(NodePath(String(entry["path"]))) as Node3D
		if wheel == null:
			continue
		_ray_nodes.append(wheel)
		_ray_rest.append(_body.global_transform.affine_inverse() * wheel.global_position)
		_ray_radius.append(float(entry.get("radius", 0.4)))
		_ray_travel.append(float(entry.get("travel", 0.15)))
	_inputs.resize(3 + _ray_nodes.size())
	_ray = PhysicsRayQueryParameters3D.new()
	var own := _body as CollisionObject3D
	if own != null:
		_ray.exclude = [own.get_rid()]

	var targets: Array = []
	var ops := PackedFloat64Array()
	var parts: Array = anim.get("parts", [])
	for part: Dictionary in parts:
		var node := _body.get_node_or_null(NodePath(String(part["path"]))) as Node3D
		if node == null:
			continue
		for op: Array in part["ops"]:
			_row(ops, targets.size(), op[0], op[1], op[2], _vector(op[3]))
		targets.append(node)
	var tracks: Array = anim.get("tracks", [])
	for track: Dictionary in tracks:
		var material := _own_material(_body.get_node_or_null(NodePath(String(track["path"]))))
		if material == null:
			continue
		_row(ops, targets.size(), "uv", track["source"], track["gain"], _vector(track.get("axis", Vector3(0, 1, 0))))
		targets.append(material)
	var flames: Array = anim.get("flames", [])
	for flame: Dictionary in flames:
		var marker := _body.get_node_or_null(NodePath(String(flame["path"]))) as Node3D
		if marker == null:
			continue
		var node := _flame(float(flame.get("radius", 0.3)), float(flame.get("length", 3.0)))
		marker.add_child(node)
		_row(ops, targets.size(), "scale", "burn", 1.0, Vector3(0, 0, 1))
		targets.append(node)
	_add_wake(anim.get("wake", {}))
	_guns = PackedStringArray(anim.get("guns", []))
	_build_clips(anim.get("clips", {}))

	var audio: Dictionary = meta.get("audio", {})
	var params := PackedFloat64Array([
		float(anim.get("wheelbase", 3.0)), float(anim.get("half_track", 1.0)),
		deg_to_rad(float(anim.get("max_steer_deg", 35.0))), float(audio.get("top_speed_mps", 30.0)),
		float(anim.get("gear_height", 8.0)), float(anim.get("gear_speed", 30.0)),
	])
	if native and ClassDB.class_exists(NATIVE_CLASS):
		var kernel: Object = ClassDB.instantiate(NATIVE_CLASS)
		if kernel.has_method(&"has_rotor") and bool(kernel.call(&"setup", params, ops, targets)):
			_solver = kernel
	if _solver == null:
		var twin := ScriptAnim.new()
		if not twin.setup(params, ops, targets):
			return false
		_solver = twin
	return true


## A Vector3, or the [x, y, z] a JSON catalogue carries.
func _vector(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	var list: Array = value
	return Vector3(float(list[0]), float(list[1]), float(list[2]))


func _row(ops: PackedFloat64Array, target: int, op: String, source: String, gain: float, axis: Vector3) -> void:
	var from := SOURCES.find(source)
	if source.begins_with("sus"):
		from = SOURCES.size() + source.substr(3).to_int()
	ops.append_array(PackedFloat64Array([target, OPS.get(op, -1), from, gain, axis.x, axis.y, axis.z]))


## A copy of the first surface's material, so one tank's tracks do not scroll every tank's.
func _own_material(node: Node) -> BaseMaterial3D:
	var mesh := node as MeshInstance3D
	if mesh == null or mesh.mesh == null or mesh.mesh.get_surface_count() == 0:
		return null
	var shared := mesh.get_active_material(0) as BaseMaterial3D
	if shared == null:
		return null
	var copy := shared.duplicate() as BaseMaterial3D
	mesh.set_surface_override_material(0, copy)
	return copy


## Foam left on the water behind `meta.anim.wake` = {path, min_speed, width, height} while the
## hull makes way. A 10 Hz timer switches it, so nothing is added to the frame.
func _add_wake(wake: Dictionary) -> void:
	var stern := _body.get_node_or_null(NodePath(String(wake.get("path", "")))) as Node3D if not wake.is_empty() else null
	if stern == null:
		return
	var width := float(wake.get("width", 2.0))
	var foam := StandardMaterial3D.new()
	foam.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	foam.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	foam.vertex_color_use_as_albedo = true
	var soft := Gradient.new()
	soft.set_color(0, Color(1, 1, 1, 1))
	soft.set_color(1, Color(1, 1, 1, 0))
	var dot := GradientTexture2D.new()
	dot.gradient = soft
	dot.fill = GradientTexture2D.FILL_RADIAL
	dot.fill_from = Vector2(0.5, 0.5)
	dot.fill_to = Vector2(0.5, 0.0)
	foam.albedo_texture = dot
	var patch := PlaneMesh.new()
	patch.size = Vector2.ONE
	patch.material = foam
	var fade := Gradient.new()
	fade.set_color(0, Color(0.9, 0.95, 1.0, 0.7))
	fade.set_color(1, Color(0.9, 0.95, 1.0, 0.0))
	var spread := Curve.new()
	spread.add_point(Vector2(0.0, 0.35))
	spread.add_point(Vector2(1.0, 1.0))
	_wake = CPUParticles3D.new()
	_wake.name = "Wake"
	_wake.mesh = patch
	_wake.local_coords = false
	_wake.emitting = false
	_wake.amount = 90
	_wake.lifetime = 3.0
	_wake.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_wake.emission_box_extents = Vector3(width * 0.4, 0.0, 0.3)
	_wake.gravity = Vector3.ZERO
	_wake.direction = Vector3(1, 0, 0)
	_wake.spread = 180.0
	_wake.flatness = 1.0
	_wake.initial_velocity_min = 0.1
	_wake.initial_velocity_max = 0.6
	_wake.scale_amount_min = width * 0.7
	_wake.scale_amount_max = width * 1.3
	_wake.scale_amount_curve = spread
	_wake.color_ramp = fade
	_wake.position.y = float(wake.get("height", 0.1))
	stern.add_child(_wake)
	var clock := Timer.new()
	clock.wait_time = 0.1
	clock.autostart = true
	clock.timeout.connect(_wake_tick.bind(float(wake.get("min_speed", 2.0))))
	add_child(clock)


# hot-script: a 10 Hz timer, one flag write
func _wake_tick(min_speed: float) -> void:
	var at := _body.global_position
	var made := Vector2(at.x - _wake_from.x, at.z - _wake_from.z).length() if _wake_from.is_finite() else 0.0
	_wake_from = at
	# A teleport (a respawn) is not way made.
	_wake.emitting = made > min_speed * 0.1 and made < 10.0


## A cone of light pointing back along +Z from its marker.
func _flame(radius: float, length: float) -> Node3D:
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = radius
	cone.height = length
	cone.radial_segments = 12
	cone.rings = 0
	cone.cap_bottom = false
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	glow.cull_mode = BaseMaterial3D.CULL_DISABLED
	glow.albedo_color = Color(1.0, 0.5, 0.15, 0.7)
	cone.material = glow
	var mesh := MeshInstance3D.new()
	mesh.mesh = cone
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.rotation.x = PI / 2.0
	mesh.position.z = length / 2.0
	var out := Node3D.new()
	out.visible = false
	out.add_child(mesh)
	return out


func _build_clips(clips: Dictionary) -> void:
	var source := _body.get_node_or_null(NodePath(String(clips.get("player", "Anim")))) as AnimationPlayer
	if source == null or not source.has_animation_library(&""):
		return
	var root := source.get_node_or_null(source.root_node)
	# [group, flag bit, the pair's index played when the bit is set]
	for group: Array in [["gear", 1, 0], ["canopy", 2, 0], ["stand", 4, 0]]:
		var pair: Array = clips.get(group[0], [])
		if pair.size() != 2 or root == null:
			continue
		var player := _clip_player(source, root)
		_players.append(player)
		_player_bits.append(group[1])
		_player_on.append(pair[0])
		_player_off.append(pair[1])
	var doors: Dictionary = clips.get("doors", {})
	for seat: String in doors:
		if root != null and source.has_animation(StringName(doors[seat])):
			_doors[StringName(seat)] = [_clip_player(source, root), StringName(doors[seat])]


## A player of its own for one group, so two doors, or a door and the gear, move at once.
func _clip_player(source: AnimationPlayer, root: Node) -> AnimationPlayer:
	var player := AnimationPlayer.new()
	add_child(player)
	player.root_node = player.get_path_to(root)
	player.add_animation_library(&"", source.get_animation_library(&""))
	return player


# hot-script: AnimationPlayer calls, only when a clip flag flips
func _play(flags: int) -> void:
	for i: int in _players.size():
		var bit := _player_bits[i]
		var on := flags & bit != 0
		if _flags < 0:
			# The meshes rest gear down, canopy shut, stand folded; put the others where they belong at once.
			if on != (bit == 1):
				_players[i].play(_player_on[i] if on else _player_off[i])
				_players[i].advance(_players[i].current_animation_length)
		elif on != (_flags & bit != 0):
			_players[i].play(_player_on[i] if on else _player_off[i])
	_flags = flags


## Each near wheel's rise above (or droop below) where the model rests it.
# hot-script: space queries and node writes, which only the engine can do
func _feel_ground(at: Transform3D) -> void:
	var camera := _viewport.get_camera_3d()
	var near := camera != null and camera.global_position.distance_squared_to(at.origin) < RAY_RANGE * RAY_RANGE
	var up := at.basis.y
	var simulated := _rigid != null and not _rigid.freeze
	for i: int in _ray_nodes.size():
		var rise := 0.0
		# A simulating body moves its VehicleWheel3Ds itself.
		if near and not (simulated and _ray_nodes[i] is VehicleWheel3D):
			rise = Ground.rise(_body, _ray, at * _ray_rest[i], up, _ray_radius[i], _ray_travel[i])
		_inputs[3 + i] = rise
