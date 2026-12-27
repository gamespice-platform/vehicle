class_name GSVehicleBatch
extends RefCounted

## A tick's stock vehicles, driven in one call to GameSpice Sim when that is loaded. A chassis, tunables or vehicle
## whose script overrides a step stays on [method GSVehicleChassis.drive], which is the spec for both.

const DRIVE_CLASS := &"GSSimVehicles"
const RIG_CLASS := &"GSSimVehicleRig"
const FLEET_CLASS := &"GSSimVehicleFleet"

## Overrides that keep a spawner, a vehicle's command, or a chassis' share of the drive in script.
const SPAWNER_HOOKS: PackedStringArray = ["_command_for"]
const VEHICLE_HOOKS: PackedStringArray = ["driver"]
const DEF_HOOKS: PackedStringArray = ["driver_seats"]
const SYSTEM := "vehicle commands"
const CHASSIS_HOOKS: PackedStringArray = ["_add_inputs", "parks_on_brake"]

## Off: every vehicle is driven in script.
static var native_drive := true

var _native: RefCounted = null
var _idle := GSVehicleCommand.new()
var _waiting: Array[GSVehicleChassis] = []
var _rigs: Array[RefCounted] = []
var _inputs := PackedFloat64Array()


func _init() -> void:
	if ClassDB.class_exists(DRIVE_CLASS) and ClassDB.class_exists(RIG_CLASS):
		_native = ClassDB.instantiate(DRIVE_CLASS)


## Whether vehicles can be driven natively now.
func is_native() -> bool:
	return native_drive and _native != null


## A native fleet for [param spawner]'s stock vehicles; null without a GameSpice Sim that has one, or when the
## spawner's script picks commands its own way.
func make_fleet(spawner: GSVehicleSpawner) -> RefCounted:
	if not ClassDB.class_exists(FLEET_CLASS) or GSNativeHooks.overridden(spawner, GSVehicleSpawner, SPAWNER_HOOKS, SYSTEM):
		return null
	var fleet: RefCounted = ClassDB.instantiate(FLEET_CLASS)
	var _set: Variant = fleet.call(&"configure", GSVehicleCommand, GSVehicleSpawner.PARK_SPEED, _attach_vehicle)
	return fleet


## The rig the native fleet drives [param vehicle] with; null when a script overrides a step. Asked once a vehicle.
func _attach_vehicle(vehicle: GSVehicleInstance) -> RefCounted:
	var chassis: GSVehicleChassis = vehicle.chassis
	if (
		GSNativeHooks.overridden(chassis, chassis._stock_script(), CHASSIS_HOOKS, SYSTEM)
		or GSNativeHooks.overridden(vehicle, GSVehicleInstance, VEHICLE_HOOKS, SYSTEM)
		or (vehicle.def != null and GSNativeHooks.overridden(vehicle.def, GSVehicleDef, DEF_HOOKS, SYSTEM))
	):
		return null
	return chassis.native_rig()


## Drives [param chassis] by [param command] (null for nobody): at [method flush] when its rig is native, else now.
func drive(chassis: GSVehicleChassis, command: GSVehicleCommand, delta: float) -> void:
	var rig := chassis.native_rig() if is_native() else null
	if rig == null:
		chassis.drive(command, delta)
		return
	var cmd := (command if command != null else _idle).sanitise()
	_waiting.append(chassis)
	_rigs.append(rig)
	chassis._add_inputs(cmd, _inputs)


## Drives every vehicle [method drive] kept back.
func flush(delta: float) -> void:
	if _waiting.is_empty():
		return
	var step := 1.0 / float(maxi(Engine.physics_ticks_per_second, 1))
	var steered: PackedFloat64Array = _native.drive(_rigs, _inputs, delta, step)  # perf-lint: allow dynamic_call GameSpice Sim is optional, so its class is not typed
	for i in steered.size():
		_waiting[i].steering = steered[i]
	_waiting.clear()
	_rigs.clear()
	_inputs.clear()
