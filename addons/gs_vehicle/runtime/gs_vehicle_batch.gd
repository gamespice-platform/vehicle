class_name GSVehicleBatch
extends RefCounted

## What GameSpice Sim ticks a spawner's vehicles with: a fleet, and one rig for each stock wheeled or hover vehicle. A
## vehicle without a rig (a craft, or a script that overrides a step) is ticked in Rust too, through the hooks it has.

const RIG_CLASS := &"GSSimVehicleRig"
const FLEET_CLASS := &"GSSimVehicleFleet"

## Overrides that keep a vehicle off its rig.
const VEHICLE_HOOKS: PackedStringArray = ["driver"]
const DEF_HOOKS: PackedStringArray = ["driver_seats"]
const SYSTEM := "vehicle commands"
const CHASSIS_HOOKS: PackedStringArray = ["parks_on_brake"]


## The fleet that ticks a spawner's vehicles; null without a GameSpice Sim that has one.
func make_fleet() -> RefCounted:
	if not ClassDB.class_exists(FLEET_CLASS):
		return null
	var fleet: RefCounted = ClassDB.instantiate(FLEET_CLASS)
	var _set: Variant = fleet.call(&"configure", GSVehicleCommand, GSVehicleSpawner.PARK_SPEED, _attach_vehicle)
	return fleet


## The rig the fleet drives [param vehicle] with; null when it has none or a script overrides a step. Asked once a
## vehicle.
func _attach_vehicle(vehicle: GSVehicleInstance) -> RefCounted:
	var chassis: GSVehicleChassis = vehicle.chassis
	if (
		GSNativeHooks.overridden(chassis, chassis._stock_script(), CHASSIS_HOOKS, SYSTEM)
		or GSNativeHooks.overridden(vehicle, GSVehicleInstance, VEHICLE_HOOKS, SYSTEM)
		or (vehicle.def != null and GSNativeHooks.overridden(vehicle.def, GSVehicleDef, DEF_HOOKS, SYSTEM))
	):
		return null
	return chassis.native_rig()
