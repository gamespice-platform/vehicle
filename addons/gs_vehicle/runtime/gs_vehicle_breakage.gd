class_name GSVehicleBreakage
extends GSSimVehicleBreakageNode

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


## Everything whole again: the parts come back from wherever they went (a respawn).
func repair() -> void:
	damage.repair()
	_restore_all()


## The library's watch on this body, or null when GameSpice Sim is not loaded.
func _twin() -> RefCounted:
	if not ClassDB.class_exists(FEEL_CLASS):
		return null
	var twin: RefCounted = ClassDB.instantiate(FEEL_CLASS)
	_native_damage = damage
	return twin if twin.load(body, damage, _wheels) else null


func describe() -> Dictionary:
	var out := damage.describe() if damage != null else {}
	out["simulate"] = simulate
	out["mass_taken"] = mass_taken
	return out


func describe_lines() -> PackedStringArray:
	return damage.describe_lines() if damage != null else PackedStringArray()
