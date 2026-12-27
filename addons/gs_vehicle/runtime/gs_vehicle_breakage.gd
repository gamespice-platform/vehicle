class_name GSVehicleBreakage
extends Node

## Makes a [GSVehicleDamage] physical on one vehicle body: it feels the hits, takes the parts
## off, and makes what is lost change the drive. A child of the body.
##
## [b]What it feels.[/b] Each physics step, the impulses on the body's own collision shapes
## (a rail, a rock, another truck, the road when it is on its side), summed and divided by the
## body's mass, are a change of speed at the impulse-weighted contact point; at
## [member hit_threshold] or more it is a hit. Wheels are rays and report no contact, so a wheel
## coming down on the road faster than [member landing_threshold] is a hit on that wheel.
##
## [b]What a loss does.[/b] A part's node is thrown (into [member debris], or hidden when there is
## none) and its mass leaves the body. A burst tyre rolls on a smaller radius with
## [member GSVehicleDamage.popped_grip] of its grip and thumps once a turn; a lost wheel's
## corner drops onto its hub ([member GSVehicleDamage.hub_radius]), stops driving, and drags
## (the pull to that side). The grip goes through [method GSVehicleWheeled.set_wheel_grip], so
## a game that changes the road's grip keeps the loss.
##
## [b]Who decides.[/b] [member simulate] is the server (or offline); a client's mirror sets it
## false, feels nothing, and is told what was lost through [method apply_state], which shows the
## same losses with the velocities the server sent. Nothing about it is predicted.

const CHANNEL := "vehicle.breakage"

## GameSpice Sim: what the body felt and the forces of its damaged wheels.
const FEEL_CLASS := &"GSSimVehicleBreakage"

## A part came off, a tyre burst or a wheel came away. [param event] is [GSVehicleDamage]'s
## with [code]at[/code] (world position) and [code]velocity[/code] (what the piece left with) added.
signal broke(event: Dictionary)

## Wheel [param wheel], burst or gone, is on the road at [param speed] m/s at [param at]: where a
## rim or a hub throws sparks. Every physics step while it lasts.
signal scraping(wheel: int, at: Vector3, speed: float)

## A hit of [param dv] m/s at [param local_at] (body frame) was felt, whether or not it broke
## anything: what a wreck counts its impacts by.
signal impact(local_at: Vector3, dv: float)

var damage: GSVehicleDamage = null
var body: RigidBody3D = null

## The chassis whose wheels' grip is written; null for a body something else drives.
var chassis: GSVehicleWheeled = null

## Where thrown parts go. Null (a dedicated server) hides them instead.
var debris: GSVehicleDebris = null

## False on a client's mirror: nothing is felt, losses arrive through [method apply_state].
var simulate: bool = true

## Returns false while hits must not break anything (spawn protection, a practice lap). Unset,
## every hit counts. A callable rather than a flag so the game's own rule is asked each hit.
var harm_gate: Callable = Callable()

## Every hit is multiplied by this before the damage model sees it: a wreck tumbling down a
## mountain sets it above 1 so each knock takes more off.
var hit_scale: float = 1.0

## The change of speed (m/s) in one step below which nothing is a hit.
var hit_threshold: float = 1.5

## How fast (m/s) a wheel may come down on the road before it is a hit on that wheel.
var landing_threshold: float = 6.0

## How hard a part is kicked away from what hit it, as a fraction of the hit, and at most.
var kick_share: float = 0.35
var kick_most: float = 6.0

## The body may not go lighter than this fraction of its mass at setup.
var min_mass_fraction: float = 0.2

## Kilograms the body has had taken off it by lost parts so far.
var mass_taken: float = 0.0

## The last hit felt (m/s, body frame), for a check.
var last_hit: float = 0.0
var last_hit_at: Vector3 = Vector3.ZERO

var _wheels: Array[VehicleWheel3D] = []
var _radius: Array[float] = []
var _parts: Dictionary = {}
var _start_mass: float = 0.0
var _native: RefCounted = null
var _native_damage: GSVehicleDamage = null


## Binds to [param p_body], its [param p_damage] and (for a wheeled body) its [param p_chassis].
## A damage with no wheels is given one per [VehicleWheel3D] child, at [param tyre_strength] and
## [param hub_strength]. Part nodes are looked up now by [member GSVehicleDamage.Part.node].
func setup(p_body: RigidBody3D, p_damage: GSVehicleDamage, p_chassis: GSVehicleWheeled = null, tyre_strength: float = 7.0, hub_strength: float = 12.0) -> GSResult:
	if p_body == null or p_damage == null:
		return GSResult.fail(GSError.CODE_INVALID, "Breakage needs a body and a damage model.")

	body = p_body
	damage = p_damage
	chassis = p_chassis
	_start_mass = body.mass
	_wheels.clear()

	for child in body.get_children():
		if child is VehicleWheel3D:
			_wheels.append(child)

	if damage.wheels.is_empty():
		for wheel in _wheels:
			var _i := damage.add_wheel(wheel.position - Vector3(0, wheel.wheel_rest_length, 0), tyre_strength, hub_strength, wheel.wheel_radius * 2.0)

	for wheel in _wheels:
		_radius.append(wheel.wheel_radius)

	for id: StringName in damage.parts:
		var part: GSVehicleDamage.Part = damage.parts[id]
		if not part.node.is_empty():
			var node := body.get_node_or_null(part.node) as Node3D
			if node != null:
				_parts[id] = node
			else:
				GSLog.warn(CHANNEL, "part node not found; it will not be hidden or thrown", {"part": str(id), "path": str(part.node)})

	if simulate:
		body.contact_monitor = true
		body.max_contacts_reported = maxi(body.max_contacts_reported, 8)

	_native = _twin()

	return GSResult.success(self)


## The node drawn for part [param id], if any.
func part_node(id: StringName) -> Node3D:
	return _parts.get(id, null)


## Hits the body at [param local_at] (its own frame) by [param dv] m/s, as a contact would: for a
## game's own hazards and for a check. Returns the events, already applied.
func hit(local_at: Vector3, dv: float) -> Array[Dictionary]:
	last_hit = dv
	last_hit_at = local_at
	if harm_gate.is_valid() and not bool(harm_gate.call()):
		return []
	impact.emit(local_at, dv)
	var scaled := dv * hit_scale
	var events := damage.hit(local_at, scaled)
	show_events(events, local_at, scaled)
	return events


## Makes [param events] (from [member damage]) physical: the pieces fly, the drive changes.
## For a game that took a part off through the model itself.
func show_events(events: Array[Dictionary], local_at: Vector3 = Vector3.ZERO, dv: float = 0.0) -> void:
	_show(events, local_at, dv)


## A server's [method GSVehicleDamage.to_dict], shown. [param velocities] is part id or
## "wheel<i>" -> the [Vector3] the piece left with (the server's [code]velocity[/code]).
func apply_state(state: Dictionary, velocities: Dictionary = {}) -> Array[Dictionary]:
	var events := damage.apply_dict(state)

	for e in events:
		var key := str(e.get("id", "wheel%d" % int(e.get("wheel", -1))))
		if velocities.has(key):
			e["velocity"] = velocities[key]

	_show(events, Vector3.ZERO, 0.0)

	if events.is_empty() and damage.lost_parts().is_empty():
		_restore_all()

	return events


## Everything whole again: the parts come back from wherever they went (a respawn).
func repair() -> void:
	damage.repair()
	_restore_all()


func _physics_process(delta: float) -> void:
	if _native == null or body == null or damage == null:
		return

	if damage != _native_damage:
		_take_damage_model()

	if simulate:
		_feel_native()

	_drive_wheels_native(delta)


## The library's watch on this body, or null when GameSpice Sim is not loaded.
func _twin() -> RefCounted:
	if not ClassDB.class_exists(FEEL_CLASS):
		return null
	var twin: RefCounted = ClassDB.instantiate(FEEL_CLASS)
	_native_damage = damage
	return twin if twin.load(body, damage, _wheels) else null


## A game put another [member damage] in after [method setup].
func _take_damage_model() -> void:
	_native_damage = damage
	_native.set_damage(damage)


func _feel_native() -> void:
	var felt: PackedFloat64Array = _native.feel(hit_threshold, landing_threshold)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed

	if felt.size() == 5:
		var _e := hit(body.to_local(Vector3(felt[1], felt[2], felt[3])), felt[4])
		felt = _native.land(0, landing_threshold)  # perf-lint: allow dynamic_call only after a hit

	while felt.size() == 2:
		var i := int(felt[0])
		_landed(i, felt[1])
		felt = _native.land(i + 1, landing_threshold)  # perf-lint: allow dynamic_call only after a landing


func _drive_wheels_native(delta: float) -> void:
	var sparks: PackedFloat64Array = _native.drag(delta, simulate)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed

	for at in range(0, sparks.size(), 5):
		scraping.emit(int(sparks[at]), Vector3(sparks[at + 1], sparks[at + 2], sparks[at + 3]), sparks[at + 4])  # perf-lint: allow emit_in_loop one public signal per wheel that is scraping


## Wheel [param i] came down on the road at [param down] m/s, [member landing_threshold] or more.
func _landed(i: int, down: float) -> void:
	if harm_gate.is_valid() and not bool(harm_gate.call()):  # perf-lint: allow dynamic_call the game's own Callable, only on a landing
		return
	last_hit = down
	last_hit_at = _wheels[i].position
	_show(damage.hit_wheel(i, down), last_hit_at, down)


func _show(events: Array[Dictionary], local_at: Vector3, dv: float) -> void:
	for e in events:
		match str(e.get("kind", "")):
			"part":
				_lose_part(e, local_at, dv)
			"popped", "worn":
				_set_wheel(int(e["wheel"]), e)
			"lost":
				_set_wheel(int(e["wheel"]), e)
				_throw_wheel(int(e["wheel"]), e, local_at, dv)

		broke.emit(e)


func _kick(from_local: Vector3, centre_local: Vector3, dv: float) -> Vector3:
	var away := body.global_basis * (centre_local - from_local)
	away.y = maxf(away.y, 0.0) + 0.5
	return away.normalized() * minf(dv * kick_share, kick_most)


func _point_velocity(local: Vector3) -> Vector3:
	return body.linear_velocity + body.angular_velocity.cross(body.global_basis * local)


func _lose_part(e: Dictionary, local_at: Vector3, dv: float) -> void:
	var part: GSVehicleDamage.Part = damage.parts[e["id"]]
	e["at"] = body.to_global(part.centre)

	if not e.has("velocity"):
		e["velocity"] = _point_velocity(part.centre) + (_kick(local_at, part.centre, dv) if dv > 0.0 else Vector3.ZERO)

	if part.mass > 0.0 and simulate:
		var floor_mass := _start_mass * min_mass_fraction
		var take := minf(part.mass, maxf(body.mass - floor_mass, 0.0))
		body.mass -= take
		mass_taken += take

	var node: Node3D = _parts.get(part.id, null)

	if node == null or not is_instance_valid(node) or not node.visible:
		return

	_throw_copy(node, e["velocity"], body.global_basis * Vector3(2.0, 1.0, -1.5), maxf(part.mass, 15.0))


## The drawn [param node] is hidden and a copy of it thrown, so a repair only has to show it
## again, whatever the debris has done with the copy since.
func _throw_copy(node: Node3D, velocity: Vector3, spin: Vector3, mass: float) -> void:
	if debris != null and node.is_inside_tree():
		var copy := node.duplicate() as Node3D
		node.get_parent().add_child(copy)
		copy.transform = node.transform
		var _b := debris.throw(copy, velocity, spin, mass)

	node.visible = false


func _set_wheel(i: int, _e: Dictionary) -> void:
	if i < 0 or i >= _wheels.size():
		return

	var wheel := _wheels[i]
	var state := damage.wheel_state(i)
	_e["at"] = wheel.global_position

	match state:
		GSVehicleDamage.Wheel.POPPED:
			wheel.wheel_radius = _radius[i] * damage.popped_radius
		GSVehicleDamage.Wheel.LOST:
			wheel.wheel_radius = _radius[i] * damage.hub_radius
			if not wheel.has_meta(&"gs_breakage_traction"):
				wheel.set_meta(&"gs_breakage_traction", wheel.use_as_traction)
			wheel.use_as_traction = false
		_:
			wheel.wheel_radius = _radius[i]

	if chassis != null:
		chassis.set_wheel_grip(wheel, damage.grip_of(i))
	else:
		wheel.wheel_friction_slip *= damage.grip_of(i)

	# The drawn tyre goes down with the radius.
	for child in wheel.get_children():
		if child is Node3D:
			if not child.has_meta(&"gs_breakage_scale"):
				child.set_meta(&"gs_breakage_scale", (child as Node3D).scale)
			var base: Vector3 = child.get_meta(&"gs_breakage_scale")
			(child as Node3D).scale = base * (damage.popped_radius if state == GSVehicleDamage.Wheel.POPPED else 1.0 - 0.1 * damage.wear_of(i))


func _throw_wheel(i: int, e: Dictionary, local_at: Vector3, dv: float) -> void:
	if i < 0 or i >= _wheels.size():
		return

	var wheel := _wheels[i]
	var local := wheel.position

	if not e.has("velocity"):
		# A wheel that comes off rolls on: the body's speed there, and away from the hit.
		e["velocity"] = _point_velocity(local) + (_kick(local_at, local, dv) if dv > 0.0 else Vector3.ZERO) * 0.5

	for child in wheel.get_children():
		var drawn := child as Node3D

		if drawn == null or not drawn.visible:
			continue

		var spin := body.global_basis * Vector3(-(e["velocity"] as Vector3).length() / maxf(_radius[i], 0.1), 0.0, 0.0)
		_throw_copy(drawn, e["velocity"], spin, 60.0)


## Puts every thrown or hidden part back where it was drawn (a respawn).
func _restore_all() -> void:
	for id: StringName in _parts:
		var node: Node3D = _parts[id]
		if is_instance_valid(node):
			node.visible = true

	for i in _wheels.size():
		var wheel := _wheels[i]
		_set_wheel(i, {})
		wheel.use_as_traction = bool(wheel.get_meta(&"gs_breakage_traction", wheel.use_as_traction))
		wheel.remove_meta(&"gs_breakage_traction")
		for child in wheel.get_children():
			if child is Node3D:
				(child as Node3D).visible = true

	if simulate and mass_taken > 0.0:
		body.mass += mass_taken
		mass_taken = 0.0


func describe() -> Dictionary:
	var out := damage.describe() if damage != null else {}
	out["simulate"] = simulate
	out["mass_taken"] = mass_taken
	return out


func describe_lines() -> PackedStringArray:
	return damage.describe_lines() if damage != null else PackedStringArray()
