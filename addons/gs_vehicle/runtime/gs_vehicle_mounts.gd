extends GSSimVehicleMounts

## One vehicle's turrets and fixed guns, read from [code]def.meta.mounts[/code]: where they aim, how fast they get
## there, and what is left in them. Damage is the game's: [method try_fire] only says a shot left, and from where.
## [br][br]
## Angles are radians relative to the hull: yaw positive to the left, pitch positive up. The server owns [method
## step] and [method try_fire]; [method pull] and [method apply] carry aim and ammunition to clients.

const Physics := preload("res://addons/gs_vehicle/runtime/gs_vehicle_physics.gd")
const NATIVE_CLASS := &"GSSimVehicleCraft"
const ROW := Physics.MOUNT_ROW
const UNLIMITED := -1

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


## Traverses, counts down and finishes reloads.
# native-twin: GSSimVehicleCraft.mounts
func step(delta: float) -> void:
	if _ids.is_empty():
		return
	if _native == null:
		return
	var posed := false
	if _pose_native:
		posed = true
		_rows = _native.mounts_step(_rows, delta, _rest, _yaw_nodes, _pitch_nodes)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	else:
		_rows = _native.mounts(_rows, delta)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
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


## Turns the mounts' nodes to their rows.
# native-twin: GSSimVehicleCraft.mounts_pose
func _pose() -> void:
	if _native != null:
		_native.mounts_pose(_rows, _rest, _yaw_nodes, _pitch_nodes)


## Rounds left; [constant UNLIMITED] for a weapon with no magazine, 0 for no such mount.
func ammo(mount_id: StringName) -> int:
	var i := _ids.find(mount_id)
	return 0 if i < 0 else _ammo[i]


func is_reloading(mount_id: StringName) -> bool:
	var i := _ids.find(mount_id)
	return i >= 0 and _rows[i * ROW + 9] > 0.0


## What replicates for these mounts, in [method GSVehicleNetSync.specs]' form. Ammunition is rounds + 1 (0 unlimited).
func specs() -> Array:
	var out: Array = []
	for i in _ids.size():
		out.append({"property": _wire[i * 3], "type": "UINT", "bits": 12, "interpolated": false})
		out.append({"property": _wire[i * 3 + 1], "type": "UINT", "bits": 12, "interpolated": false})
		out.append({"property": _wire[i * 3 + 2], "type": "UINT", "bits": 16, "interpolated": false})
	return out


# native-twin: GSSimVehicleWire.mount_rows
func pull(into: Object) -> void:
	GSSimVehicleWire.mount_rows(self, into, true)


## A client's copy of the server's aim and ammunition.
# native-twin: GSSimVehicleWire.mount_rows
func apply(from: Object) -> void:
	GSSimVehicleWire.mount_rows(self, from, false)
