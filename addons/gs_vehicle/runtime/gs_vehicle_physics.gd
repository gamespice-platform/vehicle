extends RefCounted

## The arithmetic of the tracked, bike, boat, jet and helicopter chassis, and of turret traverse, over flat arrays. No engine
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
## The brake and the sideways grip also carry the wheel's share of the weight down a slope, or a parked one creeps.
static func _tyre(point_v: Vector3, normal: Vector3, heading: Vector3, load_n: float, mu_long: float, mu_lat: float,
		target: float, servo: float, push: float, brake: float, share: float, dt: float, g: float,
		tracks: bool = false) -> Array[Vector3]:
	var along := (heading - normal * float(heading.dot(normal))).normalized()
	var across := along.cross(normal)
	var u := float(point_v.dot(along))
	var v := float(point_v.dot(across))
	var fx := push + clampf((target - u) * share / dt * 0.25, -servo, servo) + clampf(-u * share / dt * 0.5 + share * g * float(along.y), -brake, brake)
	var fy := -v * share / dt * 0.5 + share * g * float(across.y)
	# A skidding track scrubs far past its grip: capped first, so the demand cannot eat the drive that turns it.
	if tracks:
		fy = clampf(fy, -mu_lat * load_n, mu_lat * load_n)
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
	var g := input[GRAVITY]
	var n := (input.size() - ROWS) / ROW
	var share := mass / float(maxi(n, 1))
	var k := mass * g / (float(maxi(n, 1)) * maxf(input[p + 7], 0.01))
	var c := 1.2 * sqrt(k * share)
	var throttle := input[THROTTLE]
	var steer := input[STEER]
	var locked := input[HANDBRAKE] != 0.0
	var engaged := not locked and (absf(throttle) > 0.01 or absf(steer) > 0.01)
	var wanted := -steer * input[p + 5]
	var half := input[p]
	var top := input[p + 1]
	var trim := 0.0
	if engaged:
		trim = clampf(input[p + 10] + (wanted - float(w.dot(up))) * half * 2.0 * dt, -top * 0.5, top * 0.5)
	out[0] = trim
	var base := throttle * top if throttle >= 0.0 else throttle * top * input[p + 2]
	var stop := 1.0 if locked else input[BRAKE]
	# The foot brake slows both tracks and leaves the difference between them, so it still steers.
	base *= 1.0 - stop
	var turn := -(wanted * half + trim)
	var along := float(v.dot(forward))
	var still := absf(along) < 1.0
	if engaged and absf(steer) > 0.01:
		# Speeding up or slowing may use only part of what the tracks can push, or both slip alike and nothing turns.
		var push := minf(input[p + 3] + input[p + 4] * stop, input[p + 8] * mass * g)
		var reach := push * dt * 4.0 / mass * (1.0 - 0.5 * absf(steer))
		base = clampf(base, along - reach, along + reach)
	var left := 0
	var right := 0
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] != 0.0:
			if input[at + 8] < 0.0:
				left += 1
			else:
				right += 1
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
		if engaged:
			servo = input[p + 3] * 0.5 / float(maxi(left if side < 0.0 else right, 1))
			servo += input[p + 4] * stop / float(maxi(left + right, 1))
		elif stop > 0.0:
			brake = input[p + 4] * stop / float(maxi(left + right, 1))
		elif still:
			brake = input[p + 4] / float(maxi(left + right, 1))
		else:
			brake = 0.15 * mass * g / float(maxi(left + right, 1))
		var tyre := _tyre(point_v, normal, forward, load_n, input[p + 8], input[p + 9], target, servo, 0.0, brake, share, dt, g, true)
		_force(out, normal * load_n + tyre[0] + tyre[1], point - origin)
	return out


## Params: engine force now, brake force, steering (rad, right positive), wheelbase, ray length, sag, grip, wheelie
## angle, most lean, air pitch rate, centre of mass to rear wheel (unused). Side: 1 front wheel, -1 rear.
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
	var ground := WORLD_UP
	var tipping := 0.0
	var pitching := 0.0
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] == 0.0:
			continue
		grounded = true
		var front := input[at + 8] > 0.0
		var point := _vec(input, at) - up * input[at + 4]
		var normal := _vec(input, at + 5)
		if not front:
			rear = true
			ground = normal
		var point_v := v + w.cross(point - com)
		var load_n := _load(input, at, point_v, normal, input[p + 4], k, c)
		var heading := forward * cos(steering) + rightward * sin(steering) if front else forward
		var tyre := _tyre(point_v, normal, heading, load_n, input[p + 6], input[p + 6], 0.0, 0.0,
			0.0 if front else input[p], input[p + 1] * stop / float(maxi(n, 1)), share, dt, g)
		var arm := point - origin
		var push := normal * load_n + tyre[0]
		_force(out, push, arm)
		# Cornering force at the centre of mass' height, so only the lean below rolls the machine.
		_force(out, tyre[1], arm - up * float((point - com).dot(up)))
		tipping += float((point - com).cross(push).dot(forward))
		pitching += float((point - com).cross(push).dot(rightward))
	var inertia := _vec(input, INERTIA)
	var u := float(v.dot(forward))
	var roll := atan2(-rightward.y, up.y)
	var torque := Vector3.ZERO
	if grounded:
		var yaw_rate := u * tan(steering) / maxf(input[p + 3], 0.1)
		var target := clampf(atan2(u * yaw_rate, g), -input[p + 8], input[p + 8])
		var lean := float(inertia.z) * (40.0 * (target - roll) - 12.0 * float(w.dot(forward))) - tipping
		torque += forward * lean
	else:
		var rolling := float(w.dot(forward))
		var level := -5.0 * rolling
		if float(v.length()) < 3.0:
			# Lying on its side: strong enough to lift it back onto its wheels.
			level = -40.0 * roll - 12.0 * rolling
		elif up.y > 0.25:
			level = -10.0 * roll - 5.0 * rolling
		torque += forward * (float(inertia.z) * level)
		var air := float(inertia.x) * 4.0 * (input[PITCH] * input[p + 9] - float(w.dot(rightward)))
		torque += rightward * air
	# The ground's own pitching moment is taken out, so a wheelie holds its angle instead of flipping over.
	if input[STUNT] != 0.0 and rear:
		var nose := asin(clampf(float(forward.dot(ground)), -1.0, 1.0))
		var lift := float(inertia.x) * (30.0 * (input[p + 7] - nose) - 10.0 * float(w.dot(rightward))) - pitching
		torque += rightward * (lift * clampf(absf(u) / 3.0, 0.0, 1.0))
	_torque(out, torque)
	return out


## Params: engine force now, draft, sideways damping (1/s), drag along (1/m), steering (rad), rudder (1/s), heave
## damping, stern distance, vertical speed one step ago (state). Rows: a hull point, whether it is over water, the water's height; side 1 at the stern.
static func boat(input: PackedFloat64Array) -> PackedFloat64Array:
	var out := _out()
	var p := PARAMS
	var up := _vec(input, UP)
	var back := _vec(input, BACK)
	var v := _vec(input, LINEAR)
	out[0] = v.y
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
		# Aground (something holds it up, or it would be falling freely): the hull sits where it is, whatever the
		# throttle says.
		if v.y - input[p + 8] > -0.5 * g * dt:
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
	if up.y < 0.5:
		# The hull points alone float it just as well upside down.
		var roll := atan2(-float(_vec(input, RIGHT).y), up.y)
		torque += -back * (float(inertia.z) * -8.0 * roll)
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


## The jet's three wheels; true when two are down. On one it still flies: its controls and damping stay.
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
	var down := 0
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] == 0.0:
			continue
		down += 1
		var point := _vec(input, at) - up * input[at + 4]
		var normal := _vec(input, at + 5)
		var point_v := v + w.cross(point - com)
		var load_n := _load(input, at, point_v, normal, input[p + 9], k, c)
		var heading := forward * cos(nose) + rightward * sin(nose) if input[at + 8] > 0.0 else forward
		var brake := (input[p + 11] * stop + 0.02 * mass * g) / float(maxi(n, 1))
		var tyre := _tyre(point_v, normal, heading, load_n, 0.8, 0.8, 0.0, 0.0, 0.0, brake, share, dt, g)
		var arm := point - origin
		_force(out, normal * load_n + tyre[0], arm)
		_force(out, tyre[1], arm - up * float((point - com).dot(up)))
	return down >= 2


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
	if (pull > 0.0 and alpha > stall * 0.9) or (pull < 0.0 and alpha < -stall * 0.9):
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


## Params: rotor spool (state), most thrust (0: no cap), crew aboard (1), spool up and down rates, extra thrust at full
## collective up, thrust given up at full down, heave damping, forward drag, ray length, sag, pitch, roll and yaw rates
## (rad/s), most tilt (rad), self levelling. Commands: throttle is the collective, pitch and roll the cyclic, yaw the
## pedals. A neutral collective holds height level; tilted, it loses a little.
static func heli(input: PackedFloat64Array) -> PackedFloat64Array:
	var out := _out()
	var p := PARAMS
	var up := _vec(input, UP)
	var mass := input[MASS]
	var g := input[GRAVITY]
	var wanted_spool := 1.0 if input[p + 2] != 0.0 else 0.0
	var rate := input[p + 3] if wanted_spool > input[p] else input[p + 4]
	var spool := move_toward(clampf(input[p], 0.0, 1.0), wanted_spool, rate * input[DT])
	out[0] = spool
	var grounded := _heli_skids(input, out) >= 2
	var collective := clampf(input[THROTTLE], -1.0, 1.0)
	var factor := 1.0 + collective * (input[p + 5] if collective > 0.0 else input[p + 6])
	if grounded:
		# Sat on its skids until the collective is pulled.
		factor = lerpf(0.75, 1.0 + input[p + 5], maxf(collective, 0.0))
	var thrust := mass * g * spool * spool * factor
	if input[p + 1] > 0.0:
		thrust = minf(thrust, input[p + 1])
	var v := _vec(input, LINEAR)
	var centre := _vec(input, COM) - _vec(input, ORIGIN)
	_force(out, up * thrust - up * (float(v.dot(up)) * mass * input[p + 7] * spool), centre)
	var forward := -_vec(input, BACK)
	var rightward := _vec(input, RIGHT)
	var along := float(v.dot(forward))
	var across := float(v.dot(rightward))
	var drag := forward * (-mass * (input[p + 8] * along * absf(along) + 0.03 * along))
	drag += rightward * (-mass * (input[p + 8] * 6.0 * across * absf(across) + 0.2 * across))
	_force(out, drag, centre)
	var light := 1.0
	if grounded:
		light = clampf((thrust / maxf(mass * g, 0.001) - 0.8) / 0.2, 0.0, 1.0)
	_heli_torque(input, out, spool * spool * light, grounded)
	return out


## The skids' sprung points, which hold where they stand; how many touch.
static func _heli_skids(input: PackedFloat64Array, out: PackedFloat64Array) -> int:
	var p := PARAMS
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
	var brake := mass * g / float(maxi(n, 1))
	var down := 0
	for i in n:
		var at := ROWS + i * ROW
		if input[at + 3] == 0.0:
			continue
		down += 1
		var point := _vec(input, at) - up * input[at + 4]
		var normal := _vec(input, at + 5)
		var point_v := v + w.cross(point - com)
		var load_n := _load(input, at, point_v, normal, input[p + 9], k, c)
		var skid := _tyre(point_v, normal, forward, load_n, 0.8, 0.8, 0.0, 0.0, 0.0, brake, share, dt, g)
		var arm := point - origin
		_force(out, normal * load_n + skid[0], arm)
		_force(out, skid[1], arm - up * float((point - com).dot(up)))
	return down


## The cyclic and pedals as rates, held inside the most tilt, a gentle self levelling and the tail fin.
static func _heli_torque(input: PackedFloat64Array, out: PackedFloat64Array, authority: float, grounded: bool) -> void:
	var p := PARAMS
	var rightward := _vec(input, RIGHT)
	var up := _vec(input, UP)
	var forward := -_vec(input, BACK)
	var most := input[p + 14]
	var nose := asin(clampf(float(forward.y), -1.0, 1.0))
	var bank := atan2(-float(rightward.y), float(up.y))
	var pull := clampf(input[PITCH], -1.0, 1.0)
	if (pull > 0.0 and nose >= most) or (pull < 0.0 and nose <= -most):
		pull = 0.0
	var lean := clampf(input[ROLL], -1.0, 1.0)
	if (lean > 0.0 and bank >= most) or (lean < 0.0 and bank <= -most):
		lean = 0.0
	var pitch_rate := pull * input[p + 11]
	var roll_rate := lean * input[p + 12]
	if not grounded:
		if absf(pull) < 0.05:
			pitch_rate += clampf(-nose, -0.5, 0.5) * input[p + 15]
		if absf(lean) < 0.05:
			roll_rate += clampf(-bank, -1.0, 1.0) * input[p + 15]
	var wanted := rightward * pitch_rate
	wanted += forward * roll_rate
	wanted += up * (-input[YAW] * input[p + 13])
	var d := wanted - _vec(input, ANGULAR)
	var inertia := _vec(input, INERTIA)
	var held := authority * 4.0
	var torque := rightward * (float(d.dot(rightward)) * float(inertia.x) * held)
	torque += forward * (float(d.dot(forward)) * float(inertia.z) * held)
	torque += up * (float(d.dot(up)) * float(inertia.y) * held)
	if not grounded:
		var v := _vec(input, LINEAR)
		var along := float(v.dot(forward))
		if along > 1.0:
			var slip := atan2(float(v.dot(rightward)), along)
			torque += up * (-slip * float(inertia.y) * 1.2 * minf(along / 30.0, 1.0) * authority)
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
		# What is left below zero is kept for one tick, so a held trigger fires at its own rate.
		out[at + 8] = out[at + 8] - delta if out[at + 8] > 0.0 else 0.0
		out[at + 10] = 0.0
		if out[at + 9] > 0.0:
			out[at + 9] = maxf(out[at + 9] - delta, 0.0)
			if out[at + 9] == 0.0:
				out[at + 10] = 1.0
	return out
