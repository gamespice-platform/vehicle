extends RefCounted

## Where a rider looks from: third person behind the vehicle, or first person at the
## definition's camera node (the interior). Computes a transform and a field of view; the game
## writes its own camera with them, so nothing here owns a [Camera3D].
##
## [codeblock]
## var cameras := preload("res://addons/gs_vehicle/client/gs_vehicle_camera.gd").new()
## cameras.obstruction = func(from: Vector3, to: Vector3) -> Variant: return ray_hit_or_null
## var view: Dictionary = cameras.view(def, node, seat_id, yaw, pitch, delta)
## camera.global_transform = view["transform"]
## camera.fov = view["fov"]
## [/codeblock]
##
## [b]A turret seat looks where the player aims[/b] (the mouse), in both views, and the gun
## traverses after it at its own speed. A pilot's view hangs on the airframe.
## No `class_name`: preload this by path. Presentation only; angles are radians, yaw 0 is -Z.

const THIRD := &"third"
const FIRST := &"first"

const DISTANCE := 7.0
const HEIGHT := 2.4
const FOV := 80.0
const ZOOM_FOV := 35.0
## Lowest and highest the orbit looks, radians.
const PITCH_MIN := -1.1
const PITCH_MAX := 0.9
## How fast a chase camera catches the airframe up, per second.
const CHASE_RATE := 8.0
## A gun's jolt of the view: how fast it dies per second, and the most it adds up to, radians.
const KICK_FADE := 9.0
const KICK_MAX := 0.07

var mode: StringName = THIRD
var zoomed := false

## Callable(from: Vector3, to: Vector3) -> Variant: the point something solid is in the way,
## or null. Unset lets the camera go through walls.
var obstruction: Callable = Callable()

var _chase := Quaternion.IDENTITY
var _chasing := 0
var _kick := 0.0

## GSSimVehicleEye (gs-sim level 116) places the camera unless a script overrides [method orbit].
static var native_eye := true

var _eye: Object = null
var _eye_probed := false


func _native_eye() -> Object:
	if not _eye_probed:
		_eye_probed = true
		if ClassDB.class_exists(&"GSSimVehicleEye") and not GSNativeHooks.overridden(
				self, load("res://addons/gs_vehicle/client/gs_vehicle_camera.gd"), ["orbit"], "vehicle camera"):
			_eye = ClassDB.instantiate(&"GSSimVehicleEye")
	return _eye if native_eye else null


func toggle() -> void:
	mode = FIRST if mode == THIRD else THIRD


## A gun fired from the seat: the view jumps up by [param radians] and settles. The aim is the
## game's look and does not move.
func kick(radians: float) -> void:
	_kick = minf(_kick + radians, KICK_MAX)


## [param def]'s cameras entry for [param seat_id]: the seat's own, else the vehicle's.
static func cameras_of(def: Object, seat_id: StringName) -> Dictionary:
	var seat: Object = def.get_seat(seat_id) if def != null else null
	if seat != null and seat.meta.get("cameras") is Dictionary:
		return seat.meta["cameras"]
	var all: Variant = def.meta.get("cameras") if def != null else null
	return all if all is Dictionary else {}


## The orbit: [param distance] behind [param pivot] along the look, [param height] above it.
static func orbit(pivot: Vector3, yaw: float, pitch: float, distance: float, height: float) -> Transform3D:
	var look := Basis.from_euler(Vector3(clampf(pitch, PITCH_MIN, PITCH_MAX), yaw, 0.0))
	var origin := pivot + Vector3.UP * height + look.z * distance
	return Transform3D(look, origin)


## {transform, fov, mode}. [param flies] makes the view follow the airframe rather than the aim.
func view(def: Object, node: Node3D, seat_id: StringName, yaw: float, pitch: float, delta: float, flies: bool = false) -> Dictionary:
	var cameras := cameras_of(def, seat_id)
	var fov := ZOOM_FOV if zoomed else FOV
	_kick *= exp(-delta * KICK_FADE)
	var jolt := Basis(Vector3.RIGHT, _kick)
	var eye := _native_eye()
	var height := HEIGHT
	var out: Transform3D
	if eye != null:
		var mount: Node3D = null
		var distance := DISTANCE
		if mode == FIRST:
			var path := str(cameras.get("first", {}).get("path", ""))
			if not path.is_empty():
				mount = node.get_node_or_null(NodePath(path)) as Node3D
		else:
			var third: Dictionary = cameras.get("third", {})
			distance = float(third.get("distance", DISTANCE))
			height = float(third.get("height", HEIGHT))
		out = eye.view(node.global_transform, node.get_instance_id(), flies, mode == FIRST, mount, yaw, pitch, delta, distance, height)
		if mode == FIRST:
			return {"transform": Transform3D(out.basis * jolt, out.origin), "fov": fov, "mode": mode}
	else:
		var body := node.global_transform.orthonormalized()
		if flies:
			if _chasing != node.get_instance_id():
				_chasing = node.get_instance_id()
				_chase = body.basis.get_rotation_quaternion()
			_chase = _chase.slerp(body.basis.get_rotation_quaternion(), clampf(delta * CHASE_RATE, 0.0, 1.0))

		if mode == FIRST:
			var first: Dictionary = cameras.get("first", {})
			var path := str(first.get("path", ""))
			var mount := node.get_node_or_null(NodePath(path)) as Node3D if not path.is_empty() else null
			var from := mount.global_position if mount != null else body.origin + body.basis.y * 1.6
			var basis := body.basis if flies else Basis.from_euler(Vector3(pitch, yaw, 0.0))
			return {"transform": Transform3D(basis * jolt, from), "fov": fov, "mode": mode}

		var third: Dictionary = cameras.get("third", {})
		var distance := float(third.get("distance", DISTANCE))
		height = float(third.get("height", HEIGHT))
		if flies:
			var chase := Basis(_chase)
			out = Transform3D(chase, body.origin + chase.z * distance + chase.y * height)
		else:
			out = orbit(body.origin, yaw, pitch, distance, height)

	if obstruction.is_valid():
		var pivot := node.global_position + Vector3.UP * minf(height, 1.5)
		var hit: Variant = obstruction.call(pivot, out.origin)
		if hit is Vector3:
			out.origin = (hit as Vector3).lerp(pivot, 0.1)

	out.basis = out.basis * jolt
	return {"transform": out, "fov": fov, "mode": mode}
