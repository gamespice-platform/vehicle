extends Node3D

## A vehicle's sounds, as a child of its node: an idle and a load loop crossfaded and pitched
## by how hard it is working, and one-shots (a gun, a horn, an explosion). Streams come from
## the definition's [code]meta.audio[/code]; a missing one is silence, not an error.
## No `class_name`: preload this by path.

const SHOTS := 4
const Animator := preload("gs_vehicle_animator.gd")

## Speed, metres per second, at which the engine sounds flat out.
var top_speed := 22.0
var bus := &"Master"

var _animator: Animator = null
## A shot names no mount in [method play], so only a one-gun vehicle recoils from it. A host
## with more says which gun through [method ammo].
var _one_gun := false
var _paths: Dictionary = {}
var _idle: AudioStreamPlayer3D = null
var _load: AudioStreamPlayer3D = null
var _shots: Array[AudioStreamPlayer3D] = []
var _next := 0
var _rev := 0.0


func setup(def: Object) -> void:
	var audio: Variant = def.meta.get("audio") if def != null else null
	_paths = audio if audio is Dictionary else {}
	top_speed = maxf(float(_paths.get("top_speed_mps", top_speed)), 1.0)
	_idle = _loop("engine_idle")
	_load = _loop("engine_load")
	if def != null:
		_animator = Animator.attach(get_parent() as Node3D, def) as Animator
		var mounts: Array = def.meta.get("mounts", [])
		_one_gun = mounts.size() == 1


## Once a drawn frame. [param running] false (nobody driving, or wrecked) stops the engine.
func update(speed: float, throttle: float, running: bool, delta: float) -> void:
	if _animator != null:
		_animator.feed(running)
	var want := maxf(absf(speed) / top_speed, absf(throttle) * 0.6) if running else 0.0
	_rev = move_toward(_rev, clampf(want, 0.0, 1.0), delta * 1.5)
	_drive(_idle, running, 1.0 - _rev * 0.8, 0.9 + _rev * 0.4)
	_drive(_load, running and _load != null, _rev, 0.75 + _rev * 0.75)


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
	var stream := _stream(key if _paths.has(key) else fallback)
	if stream == null:
		return
	if _shots.size() < SHOTS:
		_shots.append(_player(stream))
	var player := _shots[_next % _shots.size()]
	_next += 1
	player.stream = stream
	player.play()


func _drive(player: AudioStreamPlayer3D, on: bool, volume: float, pitch: float) -> void:
	if player == null:
		return
	if not on or volume <= 0.01:
		if player.playing:
			player.stop()
		return
	player.volume_db = linear_to_db(volume)
	player.pitch_scale = pitch
	if not player.playing:
		player.play()


func _stream(key: String) -> AudioStream:
	var path := str(_paths.get(key, ""))
	return load(path) as AudioStream if not path.is_empty() and ResourceLoader.exists(path) else null


func _loop(key: String) -> AudioStreamPlayer3D:
	var stream := _stream(key)
	if stream == null:
		return null
	var player := _player(stream)
	player.finished.connect(player.play)
	return player


func _player(stream: AudioStream) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.bus = bus
	player.unit_size = 12.0
	add_child(player)
	return player
