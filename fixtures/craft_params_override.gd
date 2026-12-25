extends "res://addons/gs_vehicle/runtime/gs_vehicle_tracked.gd"

## A game's own numbers for a stock step.
var asked := 0


func _params(command: GSVehicleCommand, delta: float) -> PackedFloat64Array:
	asked += 1
	return super(command, delta)
