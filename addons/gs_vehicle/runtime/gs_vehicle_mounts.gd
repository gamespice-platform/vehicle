extends RefCounted

## One vehicle's turrets and fixed guns, read from [code]def.meta.mounts[/code]: where they aim, how fast they get
## there, and what is left in them. Damage is the game's: [method try_fire] only says a shot left, and from where.
## [br][br]
## Angles are radians relative to the hull: yaw positive to the left, pitch positive up. The server owns [method
## step] and [method try_fire]; [method pull] and [method apply] carry aim and ammunition to clients.

const Physics := preload("res://addons/gs_vehicle/runtime/gs_vehicle_physics.gd")
const NATIVE_CLASS := &"GSSimVehicleCraft"
const ROW := Physics.MOUNT_ROW
const UNLIMITED := -1

## Off: traverse is stepped in script.
static var native_step := true

static var _rows_wire: Object = null
static var _rows_probed := false


## GSSimVehicleWire's mount rows (gs-sim level 116), or null and the script packs them.
static func _wire_native() -> Object:
	if not _rows_probed:
		_rows_probed = true
		if ClassDB.class_exists(&"GSSimVehicleWire"):
			var made: Object = ClassDB.instantiate(&"GSSimVehicleWire")
			_rows_wire = made if made.has_method(&"mounts_pull") else null
	return _rows_wire if native_step else null

var vehicle: GSVehicleInstance = null

var _ids: Array[StringName] = []
## Three per mount, made once: `net_aim_yaw_<i>`, `net_aim_pitch_<i>`, `net_ammo_<i>`.
var _wire: Array[StringName] = []
var _seats: Array[StringName] = []
var _weapons: Array[Dictionary] = []
var _rows := PackedFloat64Array()
var _ammo := PackedInt32Array()
var _yaw_nodes: Array[Node3D] = []
var _pitch_nodes: Array[Node3D] = []
var _muzzles: Array[Node3D] = []
var _rest := PackedVector2Array()
## The arc of a mount that does not sit about the hull's forward (a door gun): (centre, half width), radians.
var _arcs := PackedVector2Array()
var _native: RefCounted = null
## Whether Rust turns the nodes too: it has the method and no subclass poses its own way.
var _pose_native := false
var _reloading := false


## The mounts of [param p_vehicle]; a definition with none gives an empty set.
func setup(p_vehicle: GSVehicleInstance) -> GSResult:
	vehicle = p_vehicle
	_ids.clear()
	_wire.clear()
	_seats.clear()
	_weapons.clear()
	_rows.clear()
	_ammo.clear()
	_yaw_nodes.clear()
	_pitch_nodes.clear()
	_muzzles.clear()
	_rest.clear()
	_arcs.clear()

	if vehicle == null or vehicle.def == null:
		return GSResult.fail(GSError.CODE_INVALID, "No vehicle to mount anything on.")

	if ClassDB.class_exists(NATIVE_CLASS):
		var native: RefCounted = ClassDB.instantiate(NATIVE_CLASS)
		# A library without mounts_step also drops what a cooldown overran, so its `mounts` is slower than the script's.
		_native = native if native.has_method(&"mounts_step") else null
		_pose_native = _native != null and not GSNativeHooks.overridden(
			self, load("res://addons/gs_vehicle/runtime/gs_vehicle_mounts.gd"), ["_pose"], "vehicle mounts"
		)

	var listed: Variant = vehicle.def.meta.get("mounts", [])
	if not (listed is Array):
		return GSResult.fail(GSError.CODE_INVALID, "meta.mounts is not a list.", String(vehicle.def.id))

	for entry in listed:
		if not (entry is Dictionary) or String(entry.get("id", "")) == "":
			return GSResult.fail(GSError.CODE_INVALID, "A mount needs an id.", String(vehicle.def.id))
		_add(entry)

	return GSResult.success(self)


func _add(entry: Dictionary) -> void:
	var weapon: Dictionary = entry.get("weapon", {})
	var n := _ids.size()
	_wire.append(StringName("net_aim_yaw_%d" % n))
	_wire.append(StringName("net_aim_pitch_%d" % n))
	_wire.append(StringName("net_ammo_%d" % n))
	_ids.append(StringName(entry["id"]))
	_seats.append(StringName(entry.get("seat", "")))
	_weapons.append(weapon)
	var limit := deg_to_rad(float(entry.get("yaw_limit_deg", 180.0)))
	var rate := deg_to_rad(float(entry.get("traverse_deg_s", 60.0)))
	var centre := deg_to_rad(float(entry.get("yaw_center_deg", 0.0)))
	_arcs.append(Vector2(centre, limit))
	# The rows clamp about forward; an arc elsewhere is kept by the aim instead. Under a half turn wide, the short way
	# between two aims inside it never leaves it.
	if centre != 0.0:
		limit = PI
	_rows.append_array(PackedFloat64Array([
		centre, 0.0, centre, 0.0, rate, limit, deg_to_rad(float(entry.get("pitch_min_deg", -10.0))),
		deg_to_rad(float(entry.get("pitch_max_deg", 40.0))), 0.0, 0.0, 0.0,
	]))
	var magazine := int(weapon.get("magazine", 0))
	_ammo.append(magazine if magazine > 0 else UNLIMITED)
	var yaw_node := _find(entry.get("yaw_path", ""))
	var pitch_node := _find(entry.get("pitch_path", ""))
	_yaw_nodes.append(yaw_node)
	_pitch_nodes.append(pitch_node)
	_muzzles.append(_find(entry.get("muzzle_path", "")))
	_rest.append(Vector2(yaw_node.rotation.y if yaw_node != null else 0.0, pitch_node.rotation.x if pitch_node != null else 0.0))


func _find(path: Variant) -> Node3D:
	if vehicle.node == null or String(path) == "":
		return null
	return vehicle.node.get_node_or_null(NodePath(String(path))) as Node3D


func ids() -> Array[StringName]:
	return _ids.duplicate()


## Where the mounts of [param seat_id] should turn to.
func set_aim(seat_id: StringName, yaw: float, pitch: float) -> void:
	if not is_finite(yaw) or not is_finite(pitch):
		return
	for i in _ids.size():
		if _seats[i] == seat_id:
			var want := wrapf(yaw, -PI, PI)
			var arc := _arcs[i]
			if arc.x != 0.0:
				want = arc.x + clampf(wrapf(want - arc.x, -PI, PI), -arc.y, arc.y)
			_rows[i * ROW + 2] = want
			_rows[i * ROW + 3] = clampf(pitch, -PI * 0.5, PI * 0.5)


## Where [param mount_id] points now, as (yaw, pitch).
func aim(mount_id: StringName) -> Vector2:
	var i := _ids.find(mount_id)
	return Vector2.ZERO if i < 0 else Vector2(_rows[i * ROW], _rows[i * ROW + 1])


## Traverses, counts down and finishes reloads.
# native-twin: GSSimVehicleCraft.mounts
func step(delta: float) -> void:
	if _ids.is_empty():
		return
	var posed := false
	if native_step and _native != null:
		if _pose_native:
			posed = true
			_rows = _native.mounts_step(_rows, delta, _rest, _yaw_nodes, _pitch_nodes)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
		else:
			_rows = _native.mounts(_rows, delta)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	else:
		_rows = Physics.mounts(_rows, delta)
	if _reloading:
		_refill()
	if not posed:
		_pose()


# hot-script: runs only while a mount reloads.
func _refill() -> void:
	_reloading = false
	for i in _ids.size():
		if _rows[i * ROW + 10] != 0.0:
			_ammo[i] = int(_weapons[i].get("magazine", 0))
		elif _rows[i * ROW + 9] > 0.0:
			_reloading = true


# hot-script: writes node rotations, which only the engine's own call can do; skipped when unchanged.
func _pose() -> void:
	for i in _ids.size():
		# A Vector2 holds what a rotation can, so an aim that has not moved compares equal.
		var turn := _rest[i] + Vector2(_rows[i * ROW], _rows[i * ROW + 1])
		if _yaw_nodes[i] != null and _yaw_nodes[i].rotation.y != turn.x:
			_yaw_nodes[i].rotation.y = turn.x
		if _pitch_nodes[i] != null and _pitch_nodes[i].rotation.x != turn.y:
			_pitch_nodes[i].rotation.x = turn.y


## The muzzle in the world, pointing down its -Z. From the node when the model has one, else from the hull and aim.
func muzzle_transform(mount_id: StringName) -> Transform3D:
	var i := _ids.find(mount_id)
	if i < 0:
		return Transform3D.IDENTITY
	var muzzle := _muzzles[i]
	if muzzle != null and muzzle.is_inside_tree():
		return muzzle.global_transform
	var body := vehicle.node as Node3D
	var hull := body.global_transform if body != null and body.is_inside_tree() else Transform3D.IDENTITY
	var turned := Basis(Vector3.UP, _rows[i * ROW]) * Basis(Vector3.RIGHT, _rows[i * ROW + 1])
	return hull * Transform3D(turned, Vector3.ZERO)


## Rounds left; [constant UNLIMITED] for a weapon with no magazine, 0 for no such mount.
func ammo(mount_id: StringName) -> int:
	var i := _ids.find(mount_id)
	return 0 if i < 0 else _ammo[i]


func is_reloading(mount_id: StringName) -> bool:
	var i := _ids.find(mount_id)
	return i >= 0 and _rows[i * ROW + 9] > 0.0


## A shot, or an empty dictionary when the mount is not ready. An emptied magazine starts its own reload.
func try_fire(mount_id: StringName) -> Dictionary:
	var i := _ids.find(mount_id)
	if i < 0 or vehicle == null or not vehicle.is_alive():
		return {}
	var at := i * ROW
	if _rows[at + 8] > 0.0 or _rows[at + 9] > 0.0 or _ammo[i] == 0:
		return {}
	var weapon := _weapons[i]
	var rof := float(weapon.get("rof_rpm", 0.0))
	# The part of a tick the last cooldown overran comes off this one, so the rate is the weapon's own.
	_rows[at + 8] = 60.0 / rof + minf(_rows[at + 8], 0.0) if rof > 0.0 else 0.0
	if _ammo[i] > 0:
		_ammo[i] -= 1
		if _ammo[i] == 0:
			reload(mount_id)
	var muzzle := muzzle_transform(mount_id)
	return {
		"mount_id": mount_id,
		"seat": _seats[i],
		"kind": String(weapon.get("kind", "")),
		"damage": float(weapon.get("damage", 0.0)),
		"splash_m": float(weapon.get("splash_m", 0.0)),
		"speed_mps": float(weapon.get("speed_mps", 0.0)),
		"origin": muzzle.origin,
		"direction": -muzzle.basis.z.normalized(),
		"transform": muzzle,
	}


## Starts a reload, unless one is running or the magazine is full or unlimited.
func reload(mount_id: StringName) -> bool:
	var i := _ids.find(mount_id)
	if i < 0 or _ammo[i] == UNLIMITED or _ammo[i] >= int(_weapons[i].get("magazine", 0)) or _rows[i * ROW + 9] > 0.0:
		return false
	var seconds := float(_weapons[i].get("reload_s", 0.0))
	if seconds <= 0.0:
		_ammo[i] = int(_weapons[i].get("magazine", 0))
	else:
		_rows[i * ROW + 9] = seconds
		_reloading = true
	return true


## What replicates for these mounts, in [method GSVehicleNetSync.specs]' form. Ammunition is rounds + 1 (0 unlimited).
func specs() -> Array:
	var out: Array = []
	for i in _ids.size():
		out.append({"property": _wire[i * 3], "type": "UINT", "bits": 12, "interpolated": false})
		out.append({"property": _wire[i * 3 + 1], "type": "UINT", "bits": 12, "interpolated": false})
		out.append({"property": _wire[i * 3 + 2], "type": "UINT", "bits": 16, "interpolated": false})
	return out


# native-twin: GSSimVehicleWire.mounts_pull
func pull(into: Object) -> void:
	var wire := _wire_native()
	if wire != null:
		wire.mounts_pull(into, _rows, _ammo, _wire)
		return
	for i in _ids.size():
		into.set(_wire[i * 3], roundi(wrapf(_rows[i * ROW], 0.0, TAU) / TAU * 4096.0) % 4096)
		into.set(_wire[i * 3 + 1], clampi(roundi((_rows[i * ROW + 1] / PI + 0.5) * 4095.0), 0, 4095))
		into.set(_wire[i * 3 + 2], clampi(_ammo[i] + 1, 0, 65535))


## A client's copy of the server's aim and ammunition.
# native-twin: GSSimVehicleWire.mounts_apply
func apply(from: Object) -> void:
	var wire := _wire_native()
	if wire != null:
		var made: Array = wire.mounts_apply(from, _rows, _ammo, _wire)
		_rows = made[0]
		_ammo = made[1]
		_pose()
		return
	for i in _ids.size():
		var yaw: Variant = from.get(_wire[i * 3])
		if yaw == null:
			continue
		_rows[i * ROW] = wrapf(float(yaw) / 4096.0 * TAU, -PI, PI)
		_rows[i * ROW + 1] = (float(from.get(_wire[i * 3 + 1])) / 4095.0 - 0.5) * PI
		_ammo[i] = int(from.get(_wire[i * 3 + 2])) - 1
	_pose()
