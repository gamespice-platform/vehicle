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

## Lowest and highest the orbit looks, radians.
const PITCH_MIN := -1.1
const PITCH_MAX := 0.9
## The most a gun's jolts of the view add up to, radians.
const KICK_MAX := 0.07

var mode: StringName = THIRD
var zoomed := false

## Callable(from: Vector3, to: Vector3) -> Variant: the point something solid is in the way,
## or null. Unset lets the camera go through walls.
var obstruction: Callable = Callable()

var _chase := Quaternion.IDENTITY
var _chasing := 0
var _kick := 0.0


func toggle() -> void:
	mode = FIRST if mode == THIRD else THIRD


## A gun fired from the seat: the view jumps up by [param radians] and settles. The aim is the
## game's look and does not move.
func kick(radians: float) -> void:
	_kick = minf(_kick + radians, KICK_MAX)


## The orbit: [param distance] behind [param pivot] along the look, [param height] above it.
static func orbit(pivot: Vector3, yaw: float, pitch: float, distance: float, height: float) -> Transform3D:
	var look := Basis.from_euler(Vector3(clampf(pitch, PITCH_MIN, PITCH_MAX), yaw, 0.0))
	var origin := pivot + Vector3.UP * height + look.z * distance
	return Transform3D(look, origin)


## {transform, fov, mode}. [param flies] makes the view follow the airframe rather than the aim. {} without GameSpice Sim
## (API 395), which places it: at the seat's own cameras entry in the definition's meta, else the vehicle's.
# native-twin: GSSimVehicleEye.seen
func view(def: Object, node: Node3D, seat_id: StringName, yaw: float, pitch: float, delta: float, flies: bool = false) -> Dictionary:
	return ClassDB.class_call_static(&"GSSimVehicleEye", &"seen", self, def, node, seat_id, yaw, pitch, delta, flies) if ClassDB.class_has_method(&"GSSimVehicleEye", &"seen") else {}
