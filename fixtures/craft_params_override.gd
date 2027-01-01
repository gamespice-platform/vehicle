extends "res://addons/gs_vehicle/runtime/gs_vehicle_tracked.gd"

## A game's own numbers for a stock step.
var asked := 0


func _params(command: GSVehicleCommand, delta: float) -> PackedFloat64Array:  # hot-script: rules test fixture or QA tool, not shipped play. Per-tick work here: WRITE IT IN RUST.
	asked += 1
	return super(command, delta)
