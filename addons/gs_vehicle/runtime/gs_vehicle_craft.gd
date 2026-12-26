extends "res://addons/gs_vehicle/runtime/gs_vehicle_chassis.gd"

## The base of the chassis that push a [RigidBody3D] themselves (tracked, bike, boat, jet). It reads the body, casts
## the wheel rays, hands the numbers to [method _solve] and applies what comes back. A subclass of one of those keeps
## its overrides with GameSpice Sim on: a stock kind's whole tick is one Rust call ([code]tick[/code]), one that overrides
## any of [constant TICK_HOOKS] keeps the tick in script with only the step in Rust, and one that overrides any of
## [constant STEP_HOOKS] runs the step in script too.
##
## [code]def.meta.chassis[/code] sets any of a chassis' own numbers by name.

const Physics := preload("res://addons/gs_vehicle/runtime/gs_vehicle_physics.gd")
const NATIVE_CLASS := &"GSSimVehicleCraft"

## The steps [code]GSSimVehicleCraft.step[/code] repeats.
const TICK_HOOKS: PackedStringArray = ["_params", "_step_native", "_feel_crash", "_water", "_ray_length", "wing_area"]
const STEP_HOOKS: PackedStringArray = ["_drive", "_rows", "_cast", "_solve", "_flat"]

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
## The middle of the collision shape in the body's own space; the wheels and hull points hang from it.
var _centre := Vector3.ZERO
var _native: RefCounted = null
## The [method _fit_inertia] mass.
var _inertia_mass := 0.0
## Whether [method _ticks_whole] found nothing overridden, for [member _whole_tunables].
var _whole := false
var _whole_tunables: GSVehicleTunables = null
## Whether the last tick's crash check ran in Rust, which remembers its own last place and speed.
var _crash_native := false
## [member _native] when this chassis' step may run there.
var _stepper: RefCounted = null
var _gravity := 9.8
var _query: PhysicsRayQueryParameters3D = null
var _last_at := Vector3.ZERO
var _last_velocity := Vector3.ZERO
var _moving := false


## The drop is from the middle of the collision shape: a craft's wheels and hull points hang from it too.
# hot-script: runs once, at setup.
func apply_body() -> void:
	super.apply_body()
	var body := vehicle.body()
	if body != null and tunables.centre_of_mass_drop > 0.0:
		body.center_of_mass += _body_box(body).get_center()


func _setup() -> GSResult:
	var body := vehicle.body() if vehicle != null else null
	if body == null:
		return GSResult.fail(GSError.CODE_INVALID, "This chassis needs a RigidBody3D at the root of its scene.")

	if vehicle.def != null and vehicle.def.meta.get("chassis") is Dictionary:
		var numbers: Dictionary = vehicle.def.meta["chassis"]
		for key in numbers:
			if key in self and (numbers[key] is float or numbers[key] is int):
				set(StringName(key), int(numbers[key]) if get(key) is int else float(numbers[key]))

	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var hull := _body_box(body)
	_extent = hull.size * 0.5
	_centre = hull.get_center()
	if body.center_of_mass_mode == RigidBody3D.CENTER_OF_MASS_MODE_AUTO:
		# In auto the property reads zero wherever the shape is, and every torque here needs the real one.
		body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		body.center_of_mass = _centre
	_fit_inertia(body)
	body.can_sleep = false
	_layout()
	for i in _mounts.size():
		_mounts[i] += _centre

	if ClassDB.class_exists(NATIVE_CLASS):
		_native = ClassDB.instantiate(NATIVE_CLASS)
		if (
			_kind() >= 0
			and _native.has_method(&"step")
			and (_kind() < 4 or _native.has_method(&"heli"))
			and not GSNativeHooks.overridden(self, _stock_script(), STEP_HOOKS, "vehicle craft")
		):
			_stepper = _native

	return GSResult.success(self)


## The inertia of a solid box the hull's size at the body's mass, again whenever the mass changes.
# hot-script: runs only when the mass changes.
func _fit_inertia(body: RigidBody3D) -> void:
	var e := _extent
	_inertia_mass = body.mass
	body.inertia = Vector3(e.y * e.y + e.z * e.z, e.x * e.x + e.z * e.z, e.x * e.x + e.y * e.y) * (body.mass / 3.0)


## Whether Rust runs the whole tick: its steering, [method _params], the step and the crash check. A subclass that
## works any of them out its own way keeps the tick in script, with only the step in Rust.
# hot-script: a comparison, and the hook check once per tunables.
func _ticks_whole() -> bool:
	if not native_solve or _stepper == null:
		return false
	if _whole_tunables != tunables:
		_whole_tunables = tunables
		var system := "vehicle craft tick"
		_whole = (
			_stepper.has_method(&"tick")
			and not GSNativeHooks.overridden(self, _stock_script(), CHASSIS_HOOKS + STEP_HOOKS + TICK_HOOKS, system)
			and not GSNativeHooks.overridden(tunables, GSVehicleTunables, TUNABLES_HOOKS, system)
			and not GSNativeHooks.overridden(vehicle, GSVehicleInstance, VEHICLE_HOOKS, system)
		)
	return _whole


# hot-script: gathers the command for the one call into Rust.
func drive(command: GSVehicleCommand, delta: float) -> void:
	_feel_gravity()
	var alive := vehicle != null and vehicle.is_alive() and tunables != null and vehicle.body() != null
	var whole := alive and _ticks_whole()
	if whole != _crash_native:
		_forget_motion(whole)
	if not whole:
		super.drive(command, delta)
		return
	var cmd := command if command != null else GSVehicleCommand.new()
	cmd.sanitise()
	var out: PackedFloat64Array = _stepper.tick(  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
		_kind(), self, tunables, vehicle.body(),
		PackedFloat64Array([  # perf-lint: allow array_literal the one array a tick hands to Rust
			cmd.throttle, cmd.steer, cmd.brake, float(cmd.handbrake),
			cmd.pitch, cmd.roll, cmd.yaw, float(cmd.boost), float(cmd.stunt),
		]),
		_mounts, _sides, _gravity, delta
	)
	if out.size() != 6:
		return
	steering = out[0]
	for s in 4:
		_state[s] = out[s + 1]
	# Last: a crash can destroy the vehicle, and nothing here may touch it after that.
	if out[5] > 0.0:
		impacted.emit(out[5], (out[5] - crash_speed) * crash_damage)


## Springs, tyres, wings, floats and rotors work against what the body really falls at: a game may write another default
## gravity to the project settings after the space was made. Before the body's first step it feels none, and the setting stands.
func _feel_gravity() -> void:
	var body := vehicle.body() if vehicle != null else null
	if body == null or body.gravity_scale <= 0.0:
		return
	var felt := body.get_gravity().length()
	if felt > 0.0:
		_gravity = felt / body.gravity_scale


## Script and Rust each remember the last tick for the crash check; the one taking over starts afresh, or the speed
## gained while the other ran would read as a crash.
# hot-script: runs only when the tick changes sides.
func _forget_motion(whole: bool) -> void:
	_crash_native = whole
	_moving = false
	if whole:
		_native = ClassDB.instantiate(NATIVE_CLASS)
		_stepper = _native


## The chassis' number in [code]GSSimVehicleCraft.step[/code]; -1 is one Rust does not know, solved in script.
# hot-script: a constant the chassis names itself by.
func _kind() -> int:
	return -1


## Fills [member _mounts] and [member _sides] from [member _extent], about the middle of the collision shape.
func _layout() -> void:
	pass


## Whether the arithmetic runs in Rust now.
# hot-script: two comparisons.
func is_native() -> bool:
	return native_solve and _native != null


## The chassis' 16 numbers, in [method _solve]'s order.
# hot-script: a dozen of the chassis' own exports, which a game's subclass may work out its own way.
func _params(_command: GSVehicleCommand, _delta: float) -> PackedFloat64Array:
	return PackedFloat64Array()


## The rows of wheel rays or hull points.
# native-twin: GSSimVehicleCraft.step
func _rows(body: RigidBody3D, at: Transform3D) -> PackedFloat64Array:
	return _cast(body, at, _ray_length())


# hot-script: one export.
func _ray_length() -> float:
	return 1.0


## A boat's water, a [Callable] or a flat height; null for a chassis on wheels.
# hot-script: one export.
func _water() -> Variant:
	return null


## Forces from the input; see [code]gs_vehicle_physics.gd[/code].
# native-twin: GSSimVehicleCraft.step
func _solve(_input: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array()


# native-twin: GSSimVehicleCraft.step
func _cast(body: RigidBody3D, at: Transform3D, length: float) -> PackedFloat64Array:
	if is_native():
		return _native.probe(body, _mounts, _sides, length, ground_mask)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	var out := PackedFloat64Array()
	out.resize(_mounts.size() * Physics.ROW)
	var space := body.get_world_3d().direct_space_state
	if _query == null:
		_query = PhysicsRayQueryParameters3D.new()
		_query.exclude = [body.get_rid()]
	var query := _query
	query.collision_mask = ground_mask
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
	var g := _gravity * body.gravity_scale
	if body.mass != _inertia_mass:
		_fit_inertia(body)
	if native_solve and _stepper != null:
		_step_native(body, command, g, delta)
	else:
		_step_script(body, at, v, command, g, delta)
	# Last: a crash can destroy the vehicle, and nothing here may touch it after that.
	_feel_crash(at.origin, v, g, delta)


# hot-script: gathers the command for the one call into Rust.
func _step_native(body: RigidBody3D, command: GSVehicleCommand, g: float, delta: float) -> void:
	var numbers := PackedFloat64Array([  # perf-lint: allow array_literal the one array a tick hands to Rust
		command.throttle, command.steer, command.brake, float(command.handbrake),
		command.pitch, command.roll, command.yaw, float(command.boost), float(command.stunt),
	])
	numbers.append_array(_params(command, delta))
	var state: PackedFloat64Array = _stepper.step(  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
		_kind(), body, numbers, _mounts, _sides, _ray_length(), ground_mask, g, delta, _water()
	)
	if state.size() == 4:
		_state = state


# native-twin: GSSimVehicleCraft.step
func _step_script(body: RigidBody3D, at: Transform3D, v: Vector3, command: GSVehicleCommand, g: float, delta: float) -> void:
	var w := body.angular_velocity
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


func _feel_crash(at: Vector3, v: Vector3, g: float, delta: float) -> void:
	# Further than it can have driven: it was put there (a respawn, a teleport), which is not a crash.
	var placed := at.distance_to(_last_at) > (_last_velocity.length() + v.length()) * delta + 1.0
	_last_at = at
	var change := (v - _last_velocity + Vector3(0.0, g * delta, 0.0)).length()
	_last_velocity = v
	var had := _moving
	_moving = true
	if had and not placed and crash_speed > 0.0 and change > crash_speed:
		impacted.emit(change, (change - crash_speed) * crash_damage)
