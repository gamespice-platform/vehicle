extends "res://addons/gs_vehicle/runtime/gs_vehicle_chassis.gd"

## The base of the chassis that push a [RigidBody3D] themselves (tracked, bike, boat, jet). It reads the body, casts
## the wheel rays, hands the numbers to [method _solve] and applies what comes back. A subclass of one of those keeps
## its overrides with GameSpice Sim on: only the arithmetic inside [method _solve] and the ray loop run in Rust.
##
## [code]def.meta.chassis[/code] sets any of a chassis' own numbers by name.

const Physics := preload("res://addons/gs_vehicle/runtime/gs_vehicle_physics.gd")
const NATIVE_CLASS := &"GSSimVehicleCraft"

## Off: every craft is solved in script.
static var native_solve := true

## A crash: the body's speed changed by more than gravity explains. The spawner takes [param amount] off its health.
signal impacted(speed_change: float, amount: float)

## What the wheel rays can stand on.
var ground_mask: int = 1

## A change of speed in one step above this is a crash, in m/s; 0 never is.
var crash_speed: float = 0.0

## Health lost per m/s above [member crash_speed].
var crash_damage: float = 12.0

var _state := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _mounts := PackedVector3Array()
var _sides := PackedFloat64Array()
var _extent := Vector3.ONE
var _native: RefCounted = null
var _last_velocity := Vector3.ZERO
var _moving := false


func _setup() -> GSResult:
	var body := vehicle.body() if vehicle != null else null
	if body == null:
		return GSResult.fail(GSError.CODE_INVALID, "This chassis needs a RigidBody3D at the root of its scene.")

	if vehicle.def != null and vehicle.def.meta.get("chassis") is Dictionary:
		var numbers: Dictionary = vehicle.def.meta["chassis"]
		for key in numbers:
			if key in self and (numbers[key] is float or numbers[key] is int):
				set(StringName(key), float(numbers[key]))

	_extent = _body_extent(body)
	var e := _extent
	body.inertia = Vector3(e.y * e.y + e.z * e.z, e.x * e.x + e.z * e.z, e.x * e.x + e.y * e.y) * (body.mass / 3.0)
	body.can_sleep = false
	_layout()

	if ClassDB.class_exists(NATIVE_CLASS):
		_native = ClassDB.instantiate(NATIVE_CLASS)

	return GSResult.success(self)


## Fills [member _mounts] and [member _sides] from [member _extent].
func _layout() -> void:
	pass


## Whether the arithmetic runs in Rust now.
func is_native() -> bool:
	return native_solve and _native != null


## The chassis' 16 numbers, in [method _solve]'s order.
func _params(_command: GSVehicleCommand, _delta: float) -> PackedFloat64Array:
	return PackedFloat64Array()


## The rows of wheel rays or hull points.
func _rows(body: RigidBody3D, at: Transform3D) -> PackedFloat64Array:
	return _cast(body, at, _ray_length())


func _ray_length() -> float:
	return 1.0


## Forces from the input; see [code]gs_vehicle_physics.gd[/code].
func _solve(_input: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array()


func _cast(body: RigidBody3D, at: Transform3D, length: float) -> PackedFloat64Array:
	if is_native():
		return _native.probe(body, _mounts, _sides, length, ground_mask)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	var out := PackedFloat64Array()
	out.resize(_mounts.size() * Physics.ROW)
	var space := body.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.new()
	query.collision_mask = ground_mask
	query.exclude = [body.get_rid()]
	var down := -at.basis.y
	for i in _mounts.size():
		var from := at * _mounts[i]
		var row := i * Physics.ROW
		out[row] = from.x
		out[row + 1] = from.y
		out[row + 2] = from.z
		out[row + 8] = _sides[i]
		query.from = from
		query.to = from + down * length
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var normal: Vector3 = hit["normal"]
		out[row + 3] = 1.0
		out[row + 4] = from.distance_to(hit["position"] as Vector3)
		out[row + 5] = normal.x
		out[row + 6] = normal.y
		out[row + 7] = normal.z
	return out


func _drive(command: GSVehicleCommand, delta: float) -> void:
	var body := vehicle.body()
	if body == null or not body.is_inside_tree() or delta <= 0.0:
		return

	var at := body.global_transform
	var v := body.linear_velocity
	var w := body.angular_velocity
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)) * body.gravity_scale
	_feel_crash(v, g, delta)

	var com := at * body.center_of_mass
	var b := at.basis
	var i := body.inertia
	var input := PackedFloat64Array([
		b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z,
		at.origin.x, at.origin.y, at.origin.z, v.x, v.y, v.z, w.x, w.y, w.z,
		body.mass, delta, i.x, i.y, i.z, g, com.x, com.y, com.z,
		command.throttle, command.steer, command.brake, float(command.handbrake),
		command.pitch, command.roll, command.yaw, float(command.boost), float(command.stunt),
	])
	input.append_array(_params(command, delta))
	input.resize(Physics.ROWS)
	input.append_array(_rows(body, at))

	var out := _solve(input)
	if out.size() < Physics.HEAD:
		return
	for s in 4:
		_state[s] = out[s]
	var torque := Vector3(out[4], out[5], out[6])
	if torque != Vector3.ZERO:
		body.apply_torque(torque)
	for f in range(Physics.HEAD, out.size(), 6):
		body.apply_force(Vector3(out[f], out[f + 1], out[f + 2]), Vector3(out[f + 3], out[f + 4], out[f + 5]))


func _feel_crash(v: Vector3, g: float, delta: float) -> void:
	var change := (v - _last_velocity + Vector3(0.0, g * delta, 0.0)).length()
	_last_velocity = v
	var had := _moving
	_moving = true
	if had and crash_speed > 0.0 and change > crash_speed:
		impacted.emit(change, (change - crash_speed) * crash_damage)
