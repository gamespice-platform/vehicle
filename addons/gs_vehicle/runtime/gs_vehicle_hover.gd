class_name GSVehicleHover
extends GSVehicleChassis

## A hovercraft: held above the ground by raycast springs, steered by torque.
##
## [b]It exists to prove the abstraction, and it is the honest second kind.[/b] A boat
## and a hovercraft are the same problem — a body with no wheels, held up by something,
## turned by a yaw torque rather than by steered contact patches — and neither of them
## can be a [VehicleBody3D]. If [GSVehicleWheeled] were the only chassis, "subclass
## `GSVehicleChassis`" would be an untested promise, which in this family is the same
## thing as a bug.
##
## The suspension here IS ours, unlike the wheeled case: four downward rays from the
## body's corners, a spring along each, damped by the velocity at the contact point. It
## is the same model Godot's wheels use, minus the friction — which is the point, since
## a hovercraft is a vehicle with no grip.

## How far above the ground it floats, in metres. From [GSVehicleTunables] via
## [member GSVehicleTunables.suspension_travel], so it retunes with everything else.
var ride_height: float = 1.0

## Sideways damping, as a fraction of the sideways velocity removed per second.
##
## [b]Not zero, and not one.[/b] Zero is a puck that never stops sliding sideways and
## cannot be aimed; one is a car with no wheels. Somewhere in between is a hovercraft,
## and this is the number a game actually tunes.
var lateral_damping: float = 1.4

## Physics mask the ground rays use.
var ground_mask: int = 1

## Where the springs push from, in body space. Four corners by default.
var _mounts: Array[Vector3] = []



func _setup() -> GSResult:
	var body := vehicle.body()

	if body == null:
		return GSResult.fail(
			GSError.CODE_INVALID,
			"A hover vehicle needs a RigidBody3D at the root of its scene.",
			String(vehicle.def.id) if vehicle.def != null else "?"
		)

	ride_height = maxf(tunables.suspension_travel * 4.0, 0.3)

	# Derived from the body's own collision shape rather than from a constant, so one
	# chassis serves a skiff and a barge. A constant here would put the springs inside
	# a large hull and outside a small one, and the small one would flip on its first
	# turn while the large one would not respond at all.
	var extent := _body_extent(body)

	_mounts = [
		Vector3(-extent.x, 0.0, -extent.z),
		Vector3(extent.x, 0.0, -extent.z),
		Vector3(-extent.x, 0.0, extent.z),
		Vector3(extent.x, 0.0, extent.z),
	]

	return GSResult.success(self)


## The springs, the thrust, the brakes, the turn and the lateral damper are gs-sim's GSSimVehicleRig.push. Nothing under it
## means no thrust: a hovercraft that could drive in mid-air is a different vehicle. The turn is scaled by speed, so it
## cannot spin on the spot as a turret.
func _drive(command: GSVehicleCommand, delta: float) -> void:
	var rig := _push_rig()
	if rig == null:
		return
	var row := PackedFloat64Array()
	_add_inputs(command, row)
	rig.push(row, engine_force_for(command.throttle), vehicle.forward_speed(), 0.0, delta)


func _stock_script() -> Script:
	return GSVehicleHover


func _make_rig() -> RefCounted:
	var body := vehicle.body()
	if body == null:
		return null
	var rig := GSNativeHooks.make(GSVehicleBatch.RIG_CLASS, "a hovercraft does not drive")
	return rig if rig != null and rig.set_hover(body, tunables, PackedVector3Array(_mounts)) else null


func _add_inputs(command: GSVehicleCommand, to: PackedFloat64Array) -> void:
	var _a := to.append(command.throttle)
	var _b := to.append(command.steer)
	var _c := to.append(command.brake)
	var _d := to.append(1.0 if command.handbrake else 0.0)
	var _e := to.append(steering)
	var _f := to.append(ride_height)
	var _g := to.append(lateral_damping)
	var _h := to.append(float(ground_mask))


func describe() -> Dictionary:
	var out := super.describe()
	out["mounts"] = _mounts.size()
	out["ride_height"] = "%.2f m" % ride_height
	return out
