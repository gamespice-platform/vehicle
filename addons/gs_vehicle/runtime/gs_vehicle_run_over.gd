extends RefCounted

## Who a moving vehicle has just driven into, and how hard. The host hands over the people on
## foot and applies the damage; nothing here knows teams, health or players.
##
## [codeblock]
## var run_over := preload("res://addons/gs_vehicle/runtime/gs_vehicle_run_over.gd").new()
## var fast := run_over.moving(spawner.all_vehicles())      # empty most ticks: stop there
## for i in run_over.step(fast, ids, feet, delta):
##     hurt(run_over.hit_ids[i], run_over.hit_damage[i], run_over.hit_vehicles[i])
## [/codeblock]
##
## No `class_name`: preload this by path.
##
## The loop over people is gs-sim's GSSimVehicleRunOver; without the library nobody is run over.

const NATIVE_CLASS := &"GSSimVehicleRunOver"

## Speed, m/s, under which a vehicle only pushes past.
var min_speed := 4.0
## Damage for each m/s over half of [member min_speed], for a vehicle of 1000 kg.
var damage_per_speed := 8.0
## The share a light and a heavy vehicle's mass (in tonnes) is held to.
var min_mass_scale := 0.3
var max_mass_scale := 3.0
## Seconds before the same person can be hit again.
var cooldown := 0.5
## A person's radius and height, metres.
var radius := 0.35
var height := 1.8
## Feet this far under the top of the hull or higher are standing on it, not in front of it.
var roof := 0.4

## The last step's hits, by index.
var hit_ids := PackedInt64Array()
var hit_vehicles := PackedInt64Array()
var hit_damage := PackedFloat32Array()

var _now := 0.0
## Person id -> the time they can be hit again.
var _safe: Dictionary = {}  # perf-lint: allow untyped_array passed to a Rust #[func] VarDictionary param (typed fails)
var _solver: Object = null
var _reach := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])


func _init() -> void:
	if ClassDB.class_exists(NATIVE_CLASS):
		_solver = ClassDB.instantiate(NATIVE_CLASS)


## The vehicles fast enough to hurt anybody.
# hot-script: a handful of vehicles and one speed each; people are only gathered when one is fast.
func moving(vehicles: Array) -> Array[GSVehicleInstance]:
	var out: Array[GSVehicleInstance] = []
	for vehicle: GSVehicleInstance in vehicles:
		if vehicle.velocity().length_squared() >= min_speed * min_speed:
			out.append(vehicle)
	return out


## Nobody hits [param id] for [param seconds]: for somebody just put out of a seat.
func spare(id: int, seconds: float) -> void:
	_safe[id] = maxf(_safe.get(id, 0.0), _now + seconds)


func forget(id: int) -> void:
	_safe.erase(id)


## Fills the hit lists and returns how many there are. [param feet] are the people on foot, in the
## order of [param ids]; [param delta] is the time since the last step, so a fast hull is swept.
# hot-script: runs only while a vehicle is over min_speed; the loop over people is GSSimVehicleRunOver.step.
func step(fast: Array[GSVehicleInstance], ids: PackedInt64Array, feet: PackedVector3Array, delta: float) -> int:
	hit_ids.clear()
	hit_vehicles.clear()
	hit_damage.clear()
	for vehicle: GSVehicleInstance in fast:
		var body := vehicle.body()
		if body == null:
			continue
		var velocity := body.linear_velocity
		var inverse := body.global_transform.affine_inverse()
		var hull := vehicle.hull()
		var middle := vehicle.hull_centre()
		var hit := _sweep(inverse, velocity, hull, middle, ids, feet, delta)
		var weight := clampf(body.mass * 0.001, min_mass_scale, max_mass_scale)
		var speed := Vector3(velocity.x, 0.0, velocity.z).length()
		var damage := (speed - min_speed * 0.5) * damage_per_speed * weight
		for i: int in hit:
			hit_ids.append(ids[i])
			hit_vehicles.append(vehicle.instance_id)
			hit_damage.append(damage)
	return hit_ids.size()


## The indices into [param feet] one vehicle runs over now. A subclass may replace it.
# native-twin: GSSimVehicleRunOver.step
func _sweep(inverse: Transform3D, velocity: Vector3, hull: AABB, middle: Vector3, ids: PackedInt64Array, feet: PackedVector3Array, delta: float) -> PackedInt32Array:
	if _solver == null:
		return PackedInt32Array()
	_reach[0] = min_speed
	_reach[1] = radius
	_reach[2] = height
	_reach[3] = roof
	return _solver.call(&"step", inverse, velocity, hull, middle, ids, feet, _safe, _now, delta, cooldown, _reach)  # perf-lint: allow dynamic_call one native call a fast vehicle


## Moves the clock the cooldowns run on. Every tick, whether or not anything is moving.
func advance(delta: float) -> void:
	_now += delta
