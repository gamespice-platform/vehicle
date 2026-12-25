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
var _safe: Dictionary[int, float] = {}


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
# hot-script: runs only while a vehicle is over min_speed.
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
		var back := inverse.basis * (velocity * -delta)
		var hull := vehicle.hull()
		var box := hull.merge(AABB(hull.position + back, hull.size)).grow(radius)
		var middle := vehicle.hull_centre()
		var weight := clampf(body.mass * 0.001, min_mass_scale, max_mass_scale)
		for i in feet.size():
			var id := ids[i]
			var at := inverse * feet[i]
			if at.y > hull.end.y - roof or at.y + height < hull.position.y:
				continue
			if at.x < box.position.x or at.x > box.end.x or at.z < box.position.z or at.z > box.end.z:
				continue
			if _now < _safe.get(id, 0.0):
				continue
			# Only what the vehicle is moving towards: its tail does not hit somebody it is leaving.
			var towards := feet[i] - middle
			towards.y = 0.0
			var flat := Vector3(velocity.x, 0.0, velocity.z)
			if flat.dot(towards) <= 0.0 or flat.length_squared() < min_speed * min_speed:
				continue
			_safe[id] = _now + cooldown
			hit_ids.append(id)
			hit_vehicles.append(vehicle.instance_id)
			hit_damage.append((flat.length() - min_speed * 0.5) * damage_per_speed * weight)
	return hit_ids.size()


## Moves the clock the cooldowns run on. Every tick, whether or not anything is moving.
func advance(delta: float) -> void:
	_now += delta
