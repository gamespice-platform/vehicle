extends Node3D

## A vehicle's sounds, as a child of its node: engine, rotor, track, tyre, water and afterburner loops driven by how it moves,
## and one-shots for what happens to it (guns, reload, damage, start, stop, doors, horn, flyby). Streams come from the
## definition's [code]meta.audio[/code]; a missing one is silence, not an error. The game reports what it sees once a
## drawn frame ([method update], [method set_ground], [method observe_ammo], ...) and this decides what is heard.
## Every player is a child named after its key, on the SFX bus when the project has one.
## No `class_name`: preload this by path.

const SHOTS := 6
const Animator := preload("gs_vehicle_animator.gd")
## Spool rates of a rotor, a second, as GSSimVehicleAnim turns it.
const ROTOR_UP := 0.25
const ROTOR_DOWN := 0.12
## Lowpass bus for the hull's own sounds heard from inside; made on first use, sends to SFX.
const CAB_BUS := &"VehicleCab"
const CAB_CUTOFF_HZ := 1400.0
const CAB_DB := -4.0
## Loop keys, in the order their players are kept.
const LOOPS: Array[StringName] = [&"engine_idle", &"engine_load", &"tracks", &"tyres_road", &"tyres_dirt", &"water", &"afterburner", &"rotor"]
## key -> (unit size, max distance, gain dB): how far each carries. Unlisted keys use [constant NEAR].
const FALLOFF: Dictionary[StringName, Vector3] = {
	&"engine_idle": Vector3(9.0, 250.0, -3.0), &"engine_load": Vector3(12.0, 350.0, 0.0),
	&"tracks": Vector3(9.0, 200.0, -2.0), &"tyres_road": Vector3(6.0, 120.0, -6.0),
	&"tyres_dirt": Vector3(6.0, 120.0, -5.0), &"water": Vector3(8.0, 160.0, -4.0),
	&"afterburner": Vector3(40.0, 1500.0, 0.0), &"rotor": Vector3(25.0, 900.0, 1.0), &"flyby": Vector3(40.0, 1200.0, 2.0),
	&"cannon": Vector3(40.0, 1200.0, 4.0), &"missile": Vector3(30.0, 900.0, -6.0),
	&"mg": Vector3(20.0, 600.0, -9.0), &"horn": Vector3(20.0, 500.0, 0.0),
	&"start": Vector3(10.0, 250.0, 0.0), &"stop": Vector3(10.0, 250.0, -2.0),
	&"damage": Vector3(12.0, 250.0, 0.0), &"splash": Vector3(10.0, 200.0, 0.0),
}
const NEAR := Vector3(5.0, 60.0, 0.0)

## Speed, metres per second, at which the engine sounds flat out.
var top_speed := 22.0
var bus := &"Master"
## How many times each key has started, for a harness to read.
var played: Dictionary[StringName, int] = {}

## GSSimVehicleSound (gs-sim level 116) drives the loops unless a script overrides how they are driven.
static var native_mix := true

var _mix: Object = null
var _animator: Animator = null
## A shot names no mount in [method play], so only a one-gun vehicle recoils from it. A host
## with more says which gun through [method ammo].
var _one_gun := false
var _paths: Dictionary = {}
var _loops: Array[AudioStreamPlayer3D] = []
var _shots: Array[AudioStreamPlayer3D] = []
var _next := 0
var _rev := 0.0
var _spool := 0.0
var _rotor := 0.0
var _was_running := false
var _seen := false
var _speed := 0.0
var _push := 0.0
var _ground := &""
var _interior := false
var _occupants := -1
var _health := -1.0
var _damage_wait := 0.0
var _flyby_wait := 0.0
var _range := -1.0
var _closing := false
## mount id -> weapon kind, and the rounds it had when last seen.
var _kinds: Dictionary[StringName, StringName] = {}
var _rounds: Dictionary[StringName, int] = {}


func setup(def: Object) -> void:
	var audio: Variant = def.meta.get("audio") if def != null else null
	_paths = audio if audio is Dictionary else {}
	top_speed = maxf(float(_paths.get("top_speed_mps", top_speed)), 1.0)
	if AudioServer.get_bus_index(&"SFX") >= 0:
		bus = &"SFX"
	_loops.clear()
	for key: StringName in LOOPS:
		_loops.append(_loop(key))
	_bind_native()
	if def != null:
		_animator = Animator.attach(get_parent() as Node3D, def) as Animator
		var mounts: Array = def.meta.get("mounts", [])
		_one_gun = mounts.size() == 1
		for entry: Variant in mounts:
			if entry is Dictionary:
				var weapon: Dictionary = entry.get("weapon", {})
				_kinds[StringName(entry.get("id", ""))] = StringName(weapon.get("kind", ""))


func _bind_native() -> void:
	_mix = null
	if not native_mix or not ClassDB.class_exists(&"GSSimVehicleSound"):
		return
	if GSNativeHooks.overridden(self, load("res://addons/gs_vehicle/client/gs_vehicle_audio.gd"),
			["_drive", "_roll", "_watch_pass", "_count"], "vehicle audio"):
		return
	var gains := PackedFloat64Array()
	for key: StringName in LOOPS:
		gains.append(FALLOFF.get(key, NEAR).z)
	_mix = ClassDB.instantiate(&"GSSimVehicleSound")
	_mix.bind(_loops, gains)


## Once a drawn frame. [param running] false (nobody driving, or wrecked) stops the engine. [param throttle] is the
## pedal where the game knows it; 0 lets the gain in speed stand in for it.
# native-twin: GSSimVehicleSound.update
func update(speed: float, throttle: float, running: bool, delta: float) -> void:
	if _animator != null:
		_animator.feed(running)
	if _mix != null:
		_update_native(speed, throttle, running, delta)
		return
	var fast := absf(speed)
	var step := maxf(delta, 0.001)
	_push = lerpf(_push, clampf((fast - _speed) / step / 4.0, 0.0, 1.0), clampf(step * 4.0, 0.0, 1.0))
	_speed = fast
	var pedal := maxf(absf(throttle), _push)
	if _seen and running != _was_running:
		_one_shot(&"start" if running else &"stop")
	elif not _seen and running:
		_spool = 1.0
		_rotor = 1.0
	_was_running = running
	_seen = true
	# The loops come up under the starter and die under the run-down.
	_spool = move_toward(_spool, 1.0 if running else 0.0, step / (1.6 if running else 0.5))
	var want := maxf(fast / top_speed, pedal * 0.6) if running else 0.0
	_rev = move_toward(_rev, clampf(want, 0.0, 1.0), step * 1.5)
	var on := _spool > 0.0
	var loaded := _loops[1] != null
	_drive(0, on, (1.0 - _rev * (0.8 if loaded else 0.0)) * _spool, 0.9 + _rev * 0.4)
	_drive(1, on, _rev * _spool, 0.75 + _rev * 0.75)
	_roll(fast)
	if _loops[7] != null:
		# A rotor turns up and runs down far slower than its engine, at the rates the animator draws it.
		_rotor = move_toward(_rotor, 1.0 if running else 0.0, step * (ROTOR_UP if running else ROTOR_DOWN))
		_drive(7, _rotor > 0.0, _rotor, 0.45 + _rotor * 0.55)
	var burning := running and pedal > 0.5 and fast > top_speed * 0.6
	_drive(6, burning, clampf(fast / top_speed, 0.0, 1.0), 0.9 + _rev * 0.2)
	_damage_wait = maxf(_damage_wait - step, 0.0)
	_flyby_wait = maxf(_flyby_wait - step, 0.0)
	if _paths.has("flyby"):
		_watch_pass(running and fast > top_speed * 0.4)


func _update_native(speed: float, throttle: float, running: bool, delta: float) -> void:
	var made: int = _mix.update(speed, throttle, running, delta, top_speed, _ground, _interior)
	_speed = absf(speed)
	_seen = true
	if made != 0:
		if made & (1 << 8):
			_one_shot(&"start")
		elif made & (1 << 9):
			_one_shot(&"stop")
		for i in LOOPS.size():
			if made & (1 << i):
				_count(LOOPS[i])
	_damage_wait = maxf(_damage_wait - maxf(delta, 0.001), 0.0)
	if _paths.has("flyby"):
		var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
		var away := global_position.distance_to(camera.global_position) if camera != null else -1.0
		if _mix.pass_by(away, running and _speed > top_speed * 0.4, delta):
			_one_shot(&"flyby")


## What is under it: [code]&"road"[/code], [code]&"dirt"[/code], [code]&"water"[/code], or empty when airborne.
func set_ground(surface: StringName) -> void:
	if surface == &"water" and _ground != &"water" and _seen and _speed > 3.0:
		_one_shot(&"splash")
	_ground = surface


## Whether the listener is inside a closed hull: muffles this vehicle's own sounds.
func set_interior(inside: bool) -> void:
	if inside == _interior:
		return
	_interior = inside
	if inside:
		_ensure_cab()
	for player: AudioStreamPlayer3D in _loops:
		if player != null:
			player.bus = CAB_BUS if inside else bus
	for player: AudioStreamPlayer3D in _shots:
		player.bus = CAB_BUS if inside else bus


## How many are aboard; a change is a door or a hatch.
func set_occupants(count: int) -> void:
	if _occupants >= 0 and count != _occupants:
		_one_shot(&"enter" if count > _occupants else &"exit")
	_occupants = count


## The vehicle's health; a drop is a hit on the hull.
func set_health(health: float) -> void:
	if health < _health and health > 0.0 and _damage_wait <= 0.0:
		_one_shot(&"damage")
		_damage_wait = 0.15
	_health = health


## Rounds left in [param mount_id]: fewer is a shot, none left starts the reload.
func observe_ammo(mount_id: StringName, rounds: int) -> void:
	ammo(mount_id, rounds)
	var before: int = _rounds.get(mount_id, rounds)
	_rounds[mount_id] = rounds
	if rounds >= before:
		return
	var kind: StringName = _kinds.get(mount_id, &"")
	# A mount with a sound of its own name wins over its kind: a jet's "cannon" is a gun of kind mg.
	var own := str(mount_id) if _paths.has(str(mount_id)) else str(kind)
	play("fire" if _one_gun else own, str(kind))
	if rounds == 0:
		_one_shot(&"reload_mg" if kind == &"mg" and own != "cannon" else &"reload_cannon")


## The rounds left on [param mount], fed once a frame: a fall is that gun's recoil.
func ammo(mount: StringName, rounds: int) -> void:
	if _animator != null:
		_one_gun = false
		_animator.ammo(mount, rounds)


## Who sits where (seat id to rider), fed once a frame: a change moves that seat's door.
func crew(occupants: Dictionary) -> void:
	if _animator != null:
		_animator.crew(occupants)


## Plays [code]meta.audio[key][/code] once, or [param fallback] when there is none.
func play(key: String, fallback: String = "") -> void:
	if _animator != null and _one_gun and key == "fire":
		_animator.fire()
	_one_shot(StringName(key if _paths.has(key) else fallback))


## The stream behind [param key], or null: for what outlives the vehicle, its explosion.
func stream_of(key: String) -> AudioStream:
	var path := str(_paths.get(key, ""))
	return load(path) as AudioStream if not path.is_empty() and ResourceLoader.exists(path) else null


func _one_shot(key: StringName) -> void:
	var stream := stream_of(String(key))
	if stream == null:
		return
	var player: AudioStreamPlayer3D = null
	if _shots.size() < SHOTS:
		player = _player(stream)
		_shots.append(player)
	else:
		# A free voice before the oldest one, so a burst does not cut a reload short.
		for i in SHOTS:
			if not _shots[(_next + i) % SHOTS].playing:
				_next += i
				break
		player = _shots[_next % SHOTS]
		_next += 1
	player.stream = stream
	_tune(player, key)
	player.volume_db = FALLOFF.get(key, NEAR).z + (CAB_DB if _interior else 0.0)
	player.play()
	_count(key)


## Tracks turn on any ground; tyres change their sound with it; a hull in the water leaves a wake.
func _roll(fast: float) -> void:
	var rolling := clampf(fast / top_speed * 1.6, 0.0, 1.0) if fast > 0.5 else 0.0
	var pitch := 0.8 + clampf(fast / top_speed, 0.0, 1.0) * 0.5
	var wet := _ground == &"water"
	_drive(2, _ground != &"" and not wet, rolling, pitch)
	_drive(3, _ground == &"road", rolling, pitch)
	_drive(4, _ground == &"dirt", rolling, pitch)
	_drive(5, wet, rolling, pitch)


func _watch_pass(fast_enough: bool) -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return
	var away := global_position.distance_to(camera.global_position)
	if _range >= 0.0:
		var closing := away < _range
		if _closing and not closing and fast_enough and away < 150.0 and away > 8.0 and _flyby_wait <= 0.0:
			_one_shot(&"flyby")
			_flyby_wait = 4.0
		_closing = closing
	_range = away


func _drive(index: int, on: bool, volume: float, pitch: float) -> void:
	var player := _loops[index]
	if player == null:
		return
	if not on or volume <= 0.01:
		if player.playing:
			player.stop()
		return
	player.volume_db = linear_to_db(volume) + FALLOFF.get(LOOPS[index], NEAR).z + (CAB_DB if _interior else 0.0)
	player.pitch_scale = pitch
	if not player.playing:
		player.play()
		_count(LOOPS[index])


func _count(key: StringName) -> void:
	played[key] = int(played.get(key, 0)) + 1


func _loop(key: StringName) -> AudioStreamPlayer3D:
	var stream := stream_of(String(key))
	if stream == null:
		return null
	var player := _player(stream)
	_tune(player, key)
	player.name = String(key)
	player.finished.connect(player.play)
	return player


func _tune(player: AudioStreamPlayer3D, key: StringName) -> void:
	var reach: Vector3 = FALLOFF.get(key, NEAR)
	player.unit_size = reach.x
	player.max_distance = reach.y
	# Close up a voice stops at its own gain: inside [member AudioStreamPlayer3D.unit_size] it is otherwise given +3 dB.
	player.max_db = minf(reach.z, 0.0)
	player.set_meta(&"key", key)


func _player(stream: AudioStream) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.bus = CAB_BUS if _interior else bus
	add_child(player)
	return player


## Grown by count, never add_bus: that breaks the web export.
func _ensure_cab() -> void:
	if AudioServer.get_bus_index(CAB_BUS) >= 0:
		return
	var at := AudioServer.bus_count
	AudioServer.bus_count = at + 1
	AudioServer.set_bus_name(at, CAB_BUS)
	AudioServer.set_bus_send(at, bus)
	var muffle := AudioEffectLowPassFilter.new()
	muffle.cutoff_hz = CAB_CUTOFF_HZ
	AudioServer.add_bus_effect(at, muffle)
