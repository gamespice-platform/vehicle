extends RefCounted

## One bot pilot: where to look, and the stick that flies the aircraft somewhere without flying into anything. Made by
## [code]crew/gs_vehicle_crew.gd[/code] per vehicle, which casts what [method looks] asks for.
##
## [codeblock]
## var pilot := preload("res://addons/gs_vehicle/crew/gs_vehicle_pilot.gd").new()
## pilot.begin(true, vehicle.position().y)                    # a helicopter, from this height
## pilot.found(metres_clear_along(pilot.looks(frame, velocity)))   # ten times a second or so
## var stick := pilot.fly(frame, goal, GOAL, delta)           # throttle, pitch, roll, yaw, gun bears
## [/codeblock]
##
## No `class_name`: preload this by path.
##
## The flying is gs-sim's GSSimVehiclePilot where that is in; a script that extends this one keeps the script path, so
## an override of any step of it is the one that runs.

const NATIVE_CLASS := &"GSSimVehiclePilot"

## What [method fly] is told about its destination: nowhere, somewhere to be, an enemy.
const NOWHERE := 0
const GOAL := 1
const ENEMY := 2

## A jet's height above where it took off.
const CRUISE := 90.0
## A helicopter's: lower, and the metres out from which it circles a target with its left door to it.
const HOVER := 45.0
const ORBIT := 70.0
## Seconds ahead a helicopter and a jet look, and the least and most metres that comes to.
const HELI_AHEAD := 4.0
const HELI_LEAST := 25.0
const HELI_MOST := 90.0
const JET_AHEAD := 3.0
const JET_LEAST := 60.0
const JET_MOST := 300.0
## Metres looked down and up.
const BELOW := 60.0
const ABOVE := 25.0
## A helicopter goes this far above its own height at a time to clear what is ahead, sinks back this fast once it is
## has been clear for some seconds (metres a second), and keeps this far over whatever is under it.
const LIFT := 15.0
const SINK := 3.0
const HOLD_FOR := 6.0
const OVER := 15.0
## Something ahead stops it: radians leaned against each metre a second of drift, at most this many, and it backs off
## this fast from what is nearer than this.
const BRAKE := 0.06
const BRAKE_MOST := 0.3
const BACK := 2.0
const NEAR := 20.0
## A roof this near overhead is not climbed into.
const ROOF := 8.0
## A jet pulls up this steeply, radians, for this long after it last saw something ahead, and stays this far up.
const PULL := 0.7
const PULL_FOR := 1.0
const LOW := 40.0
## Less than this under it and an aircraft has not left the ground.
const AIRBORNE := 6.0
## How far off its nose, as a cosine, a jet's gun still bears (0.12 radians).
const BEARS := 0.9928086358538663
## Cosine and sine of 40 degrees, the looks to each side.
const SIDE_COS := 0.766044443118978
const SIDE_SIN := 0.6427876096865393

## Off to run the script twin: read once, as a pilot is made, so it never changes hands in the air.
static var native := true

var _solver: Object = null
var _heli := false
var _ground := 0.0
var _last := NAN
var _lift := 0.0
var _pull := 0.0
## The side being passed on: -1 left, 1 right, 0 none.
var _side := 0.0
var _reach := 0.0
## Metres a second along the nose and to the right, as last looked.
var _along := 0.0
var _across := 0.0
var _ahead := INF
var _left := INF
var _right := INF
var _down := INF
var _up := INF


func _init() -> void:
	if native and ClassDB.class_exists(NATIVE_CLASS) and (get_script() as Script).get_base_script() == null:
		_solver = ClassDB.instantiate(NATIVE_CLASS)


func begin(heli: bool, ground: float) -> void:
	_heli = heli
	_ground = ground
	if _solver != null:
		_solver.call(&"begin", heli, ground)


## The ends of the five lines to look along from [param at]: ahead, ahead to the left and right, down and up.
# hot-script: ten times a second for each bot pilot.
# native-twin: GSSimVehiclePilot.looks
func looks(at: Transform3D, velocity: Vector3) -> PackedVector3Array:
	if _solver != null:
		return _solver.call(&"looks", at, velocity)  # perf-lint: allow dynamic_call ten times a second for a bot pilot
	var x := velocity.x
	var y := 0.0 if _heli else velocity.y
	var z := velocity.z
	var speed := sqrt(x * x + y * y + z * z)
	_along = -(velocity.x * at.basis.z.x + velocity.z * at.basis.z.z)
	_across = velocity.x * at.basis.x.x + velocity.z * at.basis.x.z
	var size := speed
	if speed < 3.0:
		x = -at.basis.z.x
		y = 0.0 if _heli else -at.basis.z.y
		z = -at.basis.z.z
		size = maxf(sqrt(x * x + y * y + z * z), 0.001)
	_reach = clampf(speed * HELI_AHEAD, HELI_LEAST, HELI_MOST) if _heli else clampf(speed * JET_AHEAD, JET_LEAST, JET_MOST)
	x = x / size * _reach
	y = y / size * _reach
	z = z / size * _reach
	var from := at.origin
	return PackedVector3Array([
		from + Vector3(x, y, z),
		from + Vector3(x * SIDE_COS + z * SIDE_SIN, y, z * SIDE_COS - x * SIDE_SIN),
		from + Vector3(x * SIDE_COS - z * SIDE_SIN, y, z * SIDE_COS + x * SIDE_SIN),
		from + Vector3(0.0, -BELOW, 0.0),
		from + Vector3(0.0, ABOVE, 0.0),
	])


## The metres clear along each of [method looks]' lines, INF where nothing was met.
# native-twin: GSSimVehiclePilot.found
func found(clear: PackedFloat64Array) -> void:
	if _solver != null:
		_solver.call(&"found", clear)  # perf-lint: allow dynamic_call ten times a second for a bot pilot
		return
	if clear.size() != 5:
		return
	_ahead = clear[0]
	_left = clear[1]
	_right = clear[2]
	_down = clear[3]
	_up = clear[4]


## This tick's throttle, pitch, roll and yaw, and 1 where a gun along the nose bears on [param to].
# hot-script: once a tick for each bot pilot.
# native-twin: GSSimVehiclePilot.fly
func fly(at: Transform3D, to: Vector3, mode: int, delta: float) -> PackedFloat64Array:
	if _solver != null:
		return _solver.call(&"fly", at, to, mode, delta)  # perf-lint: allow dynamic_call one native call a bot pilot
	if not (_ahead < _reach and _down > AIRBORNE):
		_side = 0.0
	elif _side == 0.0:
		_side = -1.0 if _left > _right else 1.0
	return _hover(at, to, mode, delta) if _heli else _cruise(at, to, mode, delta)


## The collective holds the height wanted, the nose goes down to get somewhere, and near an enemy it circles so that
## the left door bears. Something ahead is climbed over, or passed on the clearer side under a roof.
func _hover(at: Transform3D, to: Vector3, mode: int, delta: float) -> PackedFloat64Array:
	var here := at.origin
	var forward := -at.basis.z
	var height := here.y - _ground
	var rise := 0.0 if is_nan(_last) else (here.y - _last) / maxf(delta, 0.001)
	_last = here.y
	var roofed := _up < ROOF
	if height < HOVER * 0.5 and not roofed:
		# Straight up until clear of what stands around the pad.
		return PackedFloat64Array([1.0, 0.0, 0.0, 0.0, 0.0])
	if _side != 0.0:
		_lift = height + LIFT - HOVER
		_pull = HOLD_FOR
	else:
		_pull = maxf(_pull - delta, 0.0)
		if _pull == 0.0:
			_lift = maxf(_lift - SINK * delta, 0.0)
	var wish := maxf(HOVER + _lift, height - _down + OVER)
	if roofed:
		wish = minf(wish, height - 1.0)
	var throttle := 1.0 if _side != 0.0 and not roofed else clampf((wish - height) * 0.08 - rise * 0.25, -1.0, 1.0)

	var heading := atan2(-forward.x, -forward.z)
	var want := heading
	var nose := 0.0
	var lean := 0.0
	var line := to - here
	var away := sqrt(line.x * line.x + line.z * line.z)
	if mode != NOWHERE:
		var bearing := atan2(-line.x, -line.z)
		if away > ORBIT * 1.3:
			want = bearing
			nose = -0.25
		elif mode == ENEMY:
			want = bearing - PI * 0.5
			nose = -0.08
		elif away > 5.0:
			want = bearing
	if _side != 0.0:
		nose = clampf((_along + (BACK if _ahead < NEAR else 0.0)) * BRAKE, -BRAKE_MOST, BRAKE_MOST)
		lean = clampf(_across * BRAKE, -BRAKE_MOST, BRAKE_MOST)
		if roofed:
			want = heading - _side * 0.8
	var turn := angle_difference(heading, want)
	return PackedFloat64Array([
		throttle,
		clampf((nose - asin(clampf(forward.y, -1.0, 1.0))) * 2.0, -1.0, 1.0),
		clampf(at.basis.x.y - clampf(turn, -1.0, 1.0) * 0.25 - lean, -1.0, 1.0),
		clampf(-turn, -1.0, 1.0),
		0.0,
	])


## Full power, up to [constant CRUISE], banked towards the enemy or the goal. Whatever is ahead ends a gun run: it
## pulls up, turning to the clearer side unless it is the ground it was diving at.
func _cruise(at: Transform3D, to: Vector3, mode: int, delta: float) -> PackedFloat64Array:
	var here := at.origin
	var forward := -at.basis.z
	var heading := atan2(-forward.x, -forward.z)
	var height := here.y - _ground
	var want := heading
	var climb := 0.0
	var bears := 0.0
	if mode != NOWHERE:
		var line := to - (here + Vector3(0.0, 2.0, 0.0) if mode == ENEMY else here)
		want = atan2(-line.x, -line.z)
		if mode == ENEMY:
			climb = atan2(line.y, sqrt(line.x * line.x + line.z * line.z))
			var size := maxf(line.length(), 0.001)
			bears = 1.0 if forward.dot(line) / size > BEARS else 0.0
	if height < CRUISE * 0.5:
		climb = 0.35
	elif mode != ENEMY:
		climb = clampf((CRUISE - height) * 0.005, -0.25, 0.25)

	_pull = PULL_FOR if _side != 0.0 else maxf(_pull - delta, 0.0)
	var turn := angle_difference(heading, want)
	if _pull > 0.0:
		climb = PULL
		bears = 0.0
		turn = 0.0 if _side == 0.0 or forward.y < -0.1 else -_side * 0.6
	elif _down > AIRBORNE and _down < LOW:
		climb = maxf(climb, 0.15)
	var bank := clampf(-turn, -1.0, 1.0) if height > CRUISE * 0.3 or _side != 0.0 else 0.0
	return PackedFloat64Array([
		1.0,
		clampf((climb - asin(clampf(forward.y, -1.0, 1.0))) * 2.0, -1.0, 1.0),
		# Positive roll is right wing down; basis.x.y is the right wing's height.
		clampf(bank + at.basis.x.y, -1.0, 1.0),
		clampf(-turn, -1.0, 1.0) * 0.3,
		bears,
	])
