extends RefCounted

## The arithmetic of the tracked, bike, boat and jet chassis, and of turret traverse, over flat arrays. No engine
## calls. GameSpice Sim's [code]GSSimVehicleCraft[/code] is the same code in Rust, bit for bit; this is the spec.
##
## Input: a header (body), the command, [constant PARAMS] onwards the chassis' 16 numbers, [constant ROWS] onwards one
## row of [constant ROW] per wheel or hull point. Output: 4 numbers of state, a torque, then (force, arm) sixes.

const RIGHT := 0
const UP := 3
const BACK := 6
const ORIGIN := 9
const LINEAR := 12
const ANGULAR := 15
const MASS := 18
const DT := 19
const INERTIA := 20
const GRAVITY := 23
const COM := 24
const THROTTLE := 27
const STEER := 28
const BRAKE := 29
const HANDBRAKE := 30
const PITCH := 31
const ROLL := 32
const YAW := 33
const BOOST := 34
const STUNT := 35
const PARAMS := 36
const ROWS := 52
## x, y, z (world), hit or wet, distance or water height, normal, side.
const ROW := 9
const HEAD := 7
const MOUNT_ROW := 11

const WORLD_UP := Vector3(0.0, 1.0, 0.0)


static func _vec(a: PackedFloat64Array, i: int) -> Vector3:
	return Vector3(a[i], a[i + 1], a[i + 2])


static func _out() -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(HEAD)
	return out


static func _force(out: PackedFloat64Array, force: Vector3, arm: Vector3) -> void:
	out.append(force.x)
	out.append(force.y)
	out.append(force.z)
	out.append(arm.x)
	out.append(arm.y)
	out.append(arm.z)


static func _torque(out: PackedFloat64Array, torque: Vector3) -> void:
	out[4] = torque.x
	out[5] = torque.y
	out[6] = torque.z


## The spring and damper's force for the ray row at [param at]; 0 off the ground.
static func _load(input: PackedFloat64Array, at: int, point_v: Vector3, normal: Vector3, length: float, k: float, c: float) -> float:
	var closing := -float(point_v.dot(normal))
	var force := k * maxf(length - input[at + 4], 0.0) + c * closing
	var most := 6.0 * input[MASS] * input[GRAVITY]
	return clampf(force, 0.0, most)


## Along and across a tyre's heading: a push, a servo toward [param target] and a brake, inside the friction ellipse.
static func _tyre(point_v: Vector3, normal: Vector3, heading: Vector3, load_n: float, mu_long: float, mu_lat: float,
		target: float, servo: float, push: float, brake: float, share: float, dt: float) -> Array[Vector3]:
	var along := (heading - normal * float(heading.dot(normal))).normalized()
	var across := along.cross(normal)
	var u := float(point_v.dot(along))
	var v := float(point_v.dot(across))
	var fx := push + clampf((target - u) * share / dt * 0.25, -servo, servo) + clampf(-u * share / dt * 0.5, -brake, brake)
	var fy := -v * share / dt * 0.5
	var ex := fx / maxf(mu_long * load_n, 0.001)
	var ey := fy / maxf(mu_lat * load_n, 0.001)
	var over := sqrt(ex * ex + ey * ey)
	if over > 1.0:
		fx /= over
		fy /= over
	return [along * fx, across * fy]


## Params: half width, top speed, reverse fraction, engine force, brake force, turn rate (rad/s), ray length, sag,
## grip along, grip across, turn trim (state). Side: -1 left track, 1 right.
static func tracked(input: PackedFloat64Array) -> PackedFloat64Array:
	var out := _out()
	var p := PARAMS
	var up := _vec(input, UP)
	var forward := -_vec(input, BACK)
	var v := _vec(input, LINEAR)
	var w := _vec(input, ANGULAR)
	var origin := _vec(input, ORIGIN)
	var com := _vec(input, COM)
	var mass := input[MASS]
	var dt := input[DT]
	var n := (input.size() - ROWS) / ROW
	var share := mass / float(maxi(n, 1))
	var k := mass * input[GRAVITY] / (float(maxi(n, 1)) * maxf(input[p + 7], 0.01))
	var c := 1.2 * sqrt(k * share)
	var throttle := input[THROTTLE]
	var steer := input[STEER]
	var engaged := absf(throttle) > 0.01 or absf(steer) > 0.01
	var wanted := -steer * input[p + 5]
	var half := input[p]
	var top := input[p + 1]
	var trim := 0.0
	if engaged:
		trim = clampf(input[p + 10] + (wanted - float(w.dot(up))) * half * 2.0 * dt, -top * 0.5, top * 0.5)
	out[0] = trim
	var base := throttle * top if throttle >= 0.0 else throttle * top * input[p + 2]
	var turn := -(wanted * half + trim)
	var left := 0
	var right := 0
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] != 0.0:
			if input[at + 8] < 0.0:
				left += 1
			else:
				right += 1
	var stop := maxf(input[BRAKE], 1.0 if input[HANDBRAKE] != 0.0 else 0.0)
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] == 0.0:
			continue
		var point := _vec(input, at) - up * input[at + 4]
		var normal := _vec(input, at + 5)
		var point_v := v + w.cross(point - com)
		var load_n := _load(input, at, point_v, normal, input[p + 6], k, c)
		var side := input[at + 8]
		var target := base + turn if side < 0.0 else base - turn
		var servo := 0.0
		var brake := 0.0
		if stop > 0.0:
			brake = input[p + 4] * stop / float(maxi(left + right, 1))
		elif engaged:
			servo = input[p + 3] * 0.5 / float(maxi(left if side < 0.0 else right, 1))
		else:
			brake = 0.15 * mass * input[GRAVITY] / float(maxi(left + right, 1))
		var tyre := _tyre(point_v, normal, forward, load_n, input[p + 8], input[p + 9], target, servo, 0.0, brake, share, dt)
		_force(out, normal * load_n + tyre[0] + tyre[1], point - origin)
	return out


## Params: engine force now, brake force, steering (rad, right positive), wheelbase, ray length, sag, grip, wheelie
## angle, most lean, air pitch rate, centre of mass to rear wheel. Side: 1 front wheel, -1 rear.
static func bike(input: PackedFloat64Array) -> PackedFloat64Array:
	var out := _out()
	var p := PARAMS
	var rightward := _vec(input, RIGHT)
	var up := _vec(input, UP)
	var forward := -_vec(input, BACK)
	var v := _vec(input, LINEAR)
	var w := _vec(input, ANGULAR)
	var origin := _vec(input, ORIGIN)
	var com := _vec(input, COM)
	var mass := input[MASS]
	var dt := input[DT]
	var g := input[GRAVITY]
	var n := (input.size() - ROWS) / ROW
	var share := mass / float(maxi(n, 1))
	var k := mass * g / (float(maxi(n, 1)) * maxf(input[p + 5], 0.01))
	var c := 1.2 * sqrt(k * share)
	var steering := input[p + 2]
	var stop := maxf(input[BRAKE], 1.0 if input[HANDBRAKE] != 0.0 else 0.0)
	var grounded := false
	var rear := false
	var tipping := 0.0
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] == 0.0:
			continue
		grounded = true
		var front := input[at + 8] > 0.0
		rear = rear or not front
		var point := _vec(input, at) - up * input[at + 4]
		var normal := _vec(input, at + 5)
		var point_v := v + w.cross(point - com)
		var load_n := _load(input, at, point_v, normal, input[p + 4], k, c)
		var heading := forward * cos(steering) + rightward * sin(steering) if front else forward
		var tyre := _tyre(point_v, normal, heading, load_n, input[p + 6], input[p + 6], 0.0, 0.0,
			0.0 if front else input[p], input[p + 1] * stop / float(maxi(n, 1)), share, dt)
		var arm := point - origin
		var push := normal * load_n + tyre[0]
		_force(out, push, arm)
		# Cornering force at the centre of mass' height, so only the lean below rolls the machine.
		_force(out, tyre[1], arm - up * float((point - com).dot(up)))
		tipping += float((point - com).cross(push).dot(forward))
	if up.y <= 0.25:
		return out
	var inertia := _vec(input, INERTIA)
	var roll := atan2(-rightward.y, up.y)
	var torque := Vector3.ZERO
	if grounded:
		var u := float(v.dot(forward))
		var yaw_rate := u * tan(steering) / maxf(input[p + 3], 0.1)
		var target := clampf(atan2(u * yaw_rate, g), -input[p + 8], input[p + 8])
		var lean := float(inertia.z) * (40.0 * (target - roll) - 12.0 * float(w.dot(forward))) - tipping
		torque += forward * lean
	else:
		var level := float(inertia.z) * (-10.0 * roll - 5.0 * float(w.dot(forward)))
		torque += forward * level
		var air := float(inertia.x) * 4.0 * (input[PITCH] * input[p + 9] - float(w.dot(rightward)))
		torque += rightward * air
	if input[STUNT] != 0.0 and rear:
		var nose := asin(clampf(forward.y, -1.0, 1.0))
		var lift := float(inertia.x) * (30.0 * (input[p + 7] - nose) - 10.0 * float(w.dot(rightward))) + mass * g * input[p + 10] * cos(nose)
		torque += rightward * lift
	_torque(out, torque)
	return out


## Params: engine force now, draft, sideways damping (1/s), drag along (1/m), steering (rad), rudder (1/s), heave
## damping, stern distance. Rows: a hull point, whether it is over water, the water's height; side 1 at the stern.
static func boat(input: PackedFloat64Array) -> PackedFloat64Array:
	var out := _out()
	var p := PARAMS
	var back := _vec(input, BACK)
	var v := _vec(input, LINEAR)
	var w := _vec(input, ANGULAR)
	var origin := _vec(input, ORIGIN)
	var com := _vec(input, COM)
	var mass := input[MASS]
	var dt := input[DT]
	var g := input[GRAVITY]
	var n := (input.size() - ROWS) / ROW
	var share := mass / float(maxi(n, 1))
	var draft := maxf(input[p + 1], 0.05)
	var heave := 2.0 * input[p + 6] * sqrt(share * share * g / draft)
	var f := (-back - WORLD_UP * float((-back).dot(WORLD_UP))).normalized()
	var s := f.cross(WORLD_UP)
	var wet := 0
	var stern := 0
	var sterns := 0
	for i in n:
		var at := ROWS + i * ROW
		var aft := input[at + 8] > 0.0
		if aft:
			sterns += 1
		if input[at + 3] == 0.0:
			continue
		var point := _vec(input, at)
		var depth := input[at + 4] - float(point.y)
		var sub := clampf(depth / (2.0 * draft), 0.0, 1.0)
		if sub <= 0.0:
			continue
		wet += 1
		if aft:
			stern += 1
		var point_v := v + w.cross(point - com)
		var lift := share * g * 2.0 * sub - float(point_v.y) * heave * minf(sub * 4.0, 1.0)
		var arm := point - origin
		_force(out, WORLD_UP * maxf(lift, 0.0), arm)
		var u := float(point_v.dot(f))
		var across := float(point_v.dot(s))
		var drag := f * (-u * absf(u) * input[p + 3] * share) + s * (-across * input[p + 2] * share)
		_force(out, drag, arm - WORLD_UP * float((point - com).dot(WORLD_UP)))
	var inertia := _vec(input, INERTIA)
	if wet == 0:
		# Aground: the hull sits where it is, whatever the throttle says.
		if absf(v.y) < 0.5:
			var hold := (v - WORLD_UP * v.y) * (-mass / dt * 0.2)
			var most := 0.8 * mass * g
			if float(hold.length()) > most:
				hold = hold.normalized() * most
			_force(out, hold, com - origin)
			_torque(out, w * (-float(inertia.y) / dt * 0.1))
		return out
	var wetted := float(wet) / float(maxi(n, 1))
	var screw := float(stern) / float(maxi(sterns, 1))
	if stern > 0:
		var u := float(v.dot(f))
		var thrust := input[p] * screw
		var side := -sin(input[p + 4]) * (thrust + mass * input[p + 5] * u * screw)
		var arm := back * input[p + 7]
		arm -= WORLD_UP * float((origin + arm - com).dot(WORLD_UP))
		_force(out, f * thrust + s * side, arm)
	var spin := WORLD_UP * w.y
	var torque := spin * (-float(inertia.y) * 1.5 * wetted) + (w - spin) * (-float(inertia.x) * wetted)
	_torque(out, torque)
	return out


## Params: throttle lever (state), most thrust, boost multiple, wing area, pitch, roll and yaw rates (rad/s), corner
## speed, stall angle, ray length, sag, brake force, nose wheel angle, zero-lift drag, lever rate. Side: 1 nose wheel.
static func jet(input: PackedFloat64Array) -> PackedFloat64Array:
	var out := _out()
	var p := PARAMS
	var rightward := _vec(input, RIGHT)
	var up := _vec(input, UP)
	var forward := -_vec(input, BACK)
	var v := _vec(input, LINEAR)
	var origin := _vec(input, ORIGIN)
	var com := _vec(input, COM)
	var dt := input[DT]
	var lever := clampf(input[p] + input[THROTTLE] * input[p + 14] * dt, 0.0, 1.0)
	out[0] = lever
	var speed := float(v.length())
	var stop := maxf(input[BRAKE], 1.0 if input[HANDBRAKE] != 0.0 or (input[THROTTLE] < 0.0 and lever <= 0.0) else 0.0)
	var grounded := _jet_wheels(input, out, lever, stop)
	var centre := com - origin
	var thrust := input[p + 1] * lever
	if input[BOOST] != 0.0:
		thrust = input[p + 1] * input[p + 2] * maxf(lever, 0.5)
	_force(out, forward * thrust, centre)
	var area := input[p + 3]
	var stall := input[p + 8]
	var alpha := 0.0
	var beta := 0.0
	if speed > 1.0:
		var along := float(v.dot(forward))
		alpha = atan2(-float(v.dot(up)), along)
		beta = atan2(float(v.dot(rightward)), absf(along))
		var q := 0.6125 * speed * speed
		var a := absf(alpha)
		var turn_sign := 1.0 if alpha >= 0.0 else -1.0
		var cl := 0.15 + 4.5 * alpha
		if a > stall:
			var peak := 0.15 + 4.5 * turn_sign * stall
			var after := sin(2.0 * a) * 0.7 * turn_sign
			var t := clampf((a - stall) / 0.17, 0.0, 1.0)
			cl = peak + (after - peak) * t
		var hat := v.normalized()
		var across := sin(alpha)
		var cd := input[p + 13] + 0.07 * cl * cl + across * across
		var lift := rightward.cross(hat).normalized() * (q * area * cl)
		var drag := hat * (-q * area * cd)
		var side := rightward * (-q * area * 1.5 * clampf(beta, -0.5, 0.5))
		_force(out, lift + drag + side, centre)
	_jet_torque(input, out, alpha, beta, grounded)
	return out


## The jet's three wheels; true when one of them is on the ground.
static func _jet_wheels(input: PackedFloat64Array, out: PackedFloat64Array, lever: float, stop: float) -> bool:
	var p := PARAMS
	var rightward := _vec(input, RIGHT)
	var up := _vec(input, UP)
	var forward := -_vec(input, BACK)
	var v := _vec(input, LINEAR)
	var w := _vec(input, ANGULAR)
	var origin := _vec(input, ORIGIN)
	var com := _vec(input, COM)
	var mass := input[MASS]
	var dt := input[DT]
	var g := input[GRAVITY]
	var n := (input.size() - ROWS) / ROW
	var share := mass / float(maxi(n, 1))
	var k := mass * g / (float(maxi(n, 1)) * maxf(input[p + 10], 0.01))
	var c := 1.6 * sqrt(k * share)
	var speed := float(v.length())
	var nose := clampf(input[YAW] + input[STEER], -1.0, 1.0) * input[p + 12] * (1.0 - 0.8 * minf(speed / 50.0, 1.0))
	var grounded := false
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] == 0.0:
			continue
		grounded = true
		var point := _vec(input, at) - up * input[at + 4]
		var normal := _vec(input, at + 5)
		var point_v := v + w.cross(point - com)
		var load_n := _load(input, at, point_v, normal, input[p + 9], k, c)
		var heading := forward * cos(nose) + rightward * sin(nose) if input[at + 8] > 0.0 else forward
		var brake := (input[p + 11] * stop + 0.02 * mass * g) / float(maxi(n, 1))
		var tyre := _tyre(point_v, normal, heading, load_n, 0.8, 0.8, 0.0, 0.0, 0.0, brake, share, dt)
		var arm := point - origin
		_force(out, normal * load_n + tyre[0], arm)
		_force(out, tyre[1], arm - up * float((point - com).dot(up)))
	return grounded


## The controls, the stall and the fin, as a torque.
static func _jet_torque(input: PackedFloat64Array, out: PackedFloat64Array, alpha: float, beta: float, grounded: bool) -> void:
	var p := PARAMS
	var rightward := _vec(input, RIGHT)
	var up := _vec(input, UP)
	var forward := -_vec(input, BACK)
	var w := _vec(input, ANGULAR)
	var speed := float(_vec(input, LINEAR).length())
	var mass := input[MASS]
	var g := input[GRAVITY]
	var area := input[p + 3]
	var stall := input[p + 8]
	var authority := clampf(speed / maxf(input[p + 7], 1.0), 0.0, 1.0)
	var stall_speed := sqrt(mass * g / maxf(0.6125 * area * (0.15 + 4.5 * stall), 0.001))
	var stalled := not grounded and (absf(alpha) > stall or speed < stall_speed * 0.95)
	if stalled:
		authority *= 0.4
	var pull := input[PITCH]
	if pull > 0.0 and alpha > stall * 0.9:
		pull = 0.0
	var wanted := rightward * (pull * input[p + 4] * authority)
	wanted += forward * (input[ROLL] * input[p + 5] * authority)
	wanted += up * (-input[YAW] * input[p + 6] * authority)
	var d := wanted - w
	var inertia := _vec(input, INERTIA)
	var torque := Vector3.ZERO
	if grounded:
		if input[PITCH] != 0.0:
			torque = rightward * (float(d.dot(rightward)) * float(inertia.x) * 5.0 * authority)
	else:
		var held := maxf(authority, 0.05) * 5.0
		torque = rightward * (float(d.dot(rightward)) * float(inertia.x) * held)
		torque += forward * (float(d.dot(forward)) * float(inertia.z) * held)
		torque += up * (float(d.dot(up)) * float(inertia.y) * held)
		# The fin: the nose follows where the aircraft is going.
		torque += up * (-beta * float(inertia.y) * 2.0 * authority)
		if stalled:
			torque += rightward * (-float(inertia.x) * 0.8)
	_torque(out, torque)


## One step of every turret. Rows of [constant MOUNT_ROW]: yaw, pitch, wanted yaw, wanted pitch, traverse (rad/s), yaw
## limit (PI or more: all round), lowest and highest pitch, seconds until it may fire, seconds of reload left, and a
## 1 written when a reload ended in this step.
static func mounts(rows: PackedFloat64Array, delta: float) -> PackedFloat64Array:
	var out := rows.duplicate()
	for at in range(0, out.size() - MOUNT_ROW + 1, MOUNT_ROW):
		var most := out[at + 4] * delta
		var limit := out[at + 5]
		if limit >= PI:
			var diff := wrapf(out[at + 2] - out[at], -PI, PI)
			out[at] = wrapf(out[at] + clampf(diff, -most, most), -PI, PI)
		else:
			out[at] = move_toward(out[at], clampf(wrapf(out[at + 2], -PI, PI), -limit, limit), most)
		out[at + 1] = move_toward(out[at + 1], clampf(out[at + 3], out[at + 6], out[at + 7]), most)
		out[at + 8] = maxf(out[at + 8] - delta, 0.0)
		out[at + 10] = 0.0
		if out[at + 9] > 0.0:
			out[at + 9] = maxf(out[at + 9] - delta, 0.0)
			if out[at + 9] == 0.0:
				out[at + 10] = 1.0
	return out
