extends RefCounted

## The script twin of GS Sim's [code]GSSimVehicleAnim[/code]: the same arithmetic, in the same order, with the same
## [code]setup[/code], [code]fire[/code] and [code]step[/code]. See [code]gs_vehicle_animator.gd[/code].

# native-twin: GSSimVehicleAnim.step

const ROW := 7
const RECOIL := 10
const RECOILS := 4
const ROTOR := 14
const SUSPENSION := 15
const ROTOR_RATE := 28.0
const ROTOR_UP := 0.25
const ROTOR_DOWN := 0.12

var _wheelbase := 0.0
var _half_track := 0.0
var _max_steer := 0.0
var _top_speed := 0.0
var _gear_height := 0.0
var _gear_speed := 0.0
var _targets: Array[Object] = []
var _rest: Array[Transform3D] = []
var _ops := PackedFloat64Array()
var _sources := PackedFloat64Array()
var _placed := false
var _origin := Vector3.ZERO
var _basis := Basis.IDENTITY
var _velocity := PackedFloat64Array([0.0, 0.0, 0.0])
var _turn := PackedFloat64Array([0.0, 0.0, 0.0])
var _now_velocity := PackedFloat64Array([0.0, 0.0, 0.0])
var _now_turn := PackedFloat64Array([0.0, 0.0, 0.0])
var _accel := 0.0
var _last_forward := 0.0
var _steer := 0.0
var _burn := 0.0
var _dist_l := 0.0
var _dist_r := 0.0
var _recoil := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
var _gear_down := true
var _spool := 0.0
var _rotor := 0.0


func setup(params: PackedFloat64Array, ops: PackedFloat64Array, targets: Array) -> bool:
	if params.size() < 6 or ops.size() % ROW != 0:
		return false
	_wheelbase = params[0]
	_half_track = params[1]
	_max_steer = params[2]
	_top_speed = params[3]
	_gear_height = params[4]
	_gear_speed = params[5]
	_targets.clear()
	_rest.clear()
	for target: Object in targets:
		_targets.append(target)
		var node := target as Node3D
		_rest.append(node.transform if node != null else Transform3D.IDENTITY)
	_ops = ops
	return true


func fire(index: int) -> void:
	if index >= 0 and index < RECOILS:
		_recoil[index] = 1.0


# native-twin: GSSimVehicleAnim.step
func step(delta: float, body: Transform3D, inputs: PackedFloat64Array) -> int:
	var occupied := inputs.size() > 0 and inputs[0] > 0.5
	var height := inputs[1] if inputs.size() > 1 else 0.0
	var frozen := inputs.size() > 2 and inputs[2] > 0.5
	if delta > 0.0:
		_measure(delta, body)
	var forward := -_velocity[2]
	if delta > 0.0:
		var accel := (forward - _last_forward) / delta
		_accel += (accel - _accel) * (1.0 - exp(-delta * 4.0))
		_last_forward = forward
	var target := 0.0
	if absf(forward) > 1.0:
		target = clampf(atan(_wheelbase * _turn[1] / forward), -_max_steer, _max_steer)
	_steer += (target - _steer) * (1.0 - exp(-delta * 8.0))
	var hot := occupied and forward > 5.0 and (_accel > 3.0 or forward > 0.7 * _top_speed)
	_burn += ((1.0 if hot else 0.0) - _burn) * (1.0 - exp(-delta * 3.0))
	_dist_l += (forward - _turn[1] * _half_track) * delta
	_dist_r += (forward + _turn[1] * _half_track) * delta
	var fade := exp(-delta * 9.0)
	for i: int in RECOILS:
		_recoil[i] *= fade

	_spool = minf(_spool + ROTOR_UP * delta, 1.0) if occupied else maxf(_spool - ROTOR_DOWN * delta, 0.0)
	_rotor += ROTOR_RATE * _spool * delta
	var extra := maxi(inputs.size() - 3, 0)
	_sources.resize(SUSPENSION + extra)
	_sources[0] = _dist_l
	_sources[1] = _dist_r
	_sources[2] = _steer
	_sources[3] = clampf(_turn[0], -1.0, 1.0)
	_sources[4] = clampf(_turn[2] / 2.0, -1.0, 1.0)
	_sources[5] = clampf(_turn[1] / 0.6, -1.0, 1.0)
	_sources[6] = _burn
	_sources[7] = _dist_l if frozen else 0.0
	_sources[8] = _dist_r if frozen else 0.0
	_sources[9] = _steer if frozen else 0.0
	for i: int in RECOILS:
		_sources[RECOIL + i] = _recoil[i]
	_sources[ROTOR] = _rotor
	for i: int in extra:
		_sources[SUSPENSION + i] = inputs[3 + i]
	_pose()

	if height > _gear_height and forward > _gear_speed:
		_gear_down = false
	elif height < _gear_height * 0.6 or forward < _gear_speed * 0.7:
		_gear_down = true
	var speed2 := (_velocity[0] * _velocity[0] + _velocity[1] * _velocity[1]) + _velocity[2] * _velocity[2]
	var flags := 1 if _gear_down else 0
	if not occupied and speed2 < 2.25:
		flags |= 2 | 4
	return flags


# native-twin: GSSimVehicleAnim.step
func _measure(delta: float, body: Transform3D) -> void:
	var now := body.basis
	for i: int in 3:
		_now_velocity[i] = 0.0
		_now_turn[i] = 0.0
	if _placed:
		var mx: float = float(body.origin.x) - float(_origin.x)
		var my: float = float(body.origin.y) - float(_origin.y)
		var mz: float = float(body.origin.z) - float(_origin.z)
		# A respawn or a snap is not motion.
		if mx * mx + my * my + mz * mz < 900.0:
			for i: int in 3:
				var axis: Vector3 = now[i]
				_now_velocity[i] = (mx * axis.x + my * axis.y + mz * axis.z) / delta
			_now_turn[0] = (_dot(_basis.z, now.y) - _dot(_basis.y, now.z)) * 0.5 / delta
			_now_turn[1] = (_dot(_basis.x, now.z) - _dot(_basis.z, now.x)) * 0.5 / delta
			_now_turn[2] = (_dot(_basis.y, now.x) - _dot(_basis.x, now.y)) * 0.5 / delta
	_placed = true
	_origin = body.origin
	_basis = now
	var ease_to := 1.0 - exp(-delta * 10.0)
	for i: int in 3:
		_velocity[i] += (_now_velocity[i] - _velocity[i]) * ease_to
		_turn[i] += (_now_turn[i] - _turn[i]) * ease_to


## In 64 bits, as the kernel does it; [method Vector3.dot] rounds to 32.
# native-twin: GSSimVehicleAnim.step
func _dot(a: Vector3, b: Vector3) -> float:
	return float(a.x) * float(b.x) + float(a.y) * float(b.y) + float(a.z) * float(b.z)


# native-twin: GSSimVehicleAnim.step
func _pose() -> void:
	var rows := _ops.size() / ROW
	var first := 0
	while first < rows:
		var target := int(_ops[first * ROW])
		var end := first + 1
		while end < rows and int(_ops[end * ROW]) == target:
			end += 1
		var material := _targets[target] as BaseMaterial3D
		var node := _targets[target] as Node3D
		if material != null:
			var offset := material.uv1_offset
			for row: int in range(first, end):
				var at := row * ROW
				offset = Vector3(_ops[at + 4], _ops[at + 5], _ops[at + 6]) * fposmod(_value(at), 1.0)
			material.uv1_offset = offset
		elif is_instance_valid(node):
			var rest := _rest[target]
			var origin := rest.origin
			var basis := rest.basis
			var scale := Vector3.ONE
			for row: int in range(first, end):
				var at := row * ROW
				var axis := Vector3(_ops[at + 4], _ops[at + 5], _ops[at + 6])
				match int(_ops[at + 1]):
					0:
						origin += axis * _value(at)
					1:
						basis = basis * Basis(axis, fposmod(_value(at), TAU))
					3:
						var v := _value(at)
						scale += axis * (v - 1.0)
						node.visible = v > 0.02
			if scale != Vector3.ONE:
				basis = basis * Basis.from_scale(scale.max(Vector3(0.01, 0.01, 0.01)))
			node.transform = Transform3D(basis, origin)
		first = end


# native-twin: GSSimVehicleAnim.step
func _value(at: int) -> float:
	var source := int(_ops[at + 2])
	return (_sources[source] if source >= 0 and source < _sources.size() else 0.0) * _ops[at + 3]
