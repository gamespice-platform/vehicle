extends "res://addons/gs_vehicle/runtime/gs_vehicle_tracked.gd"

## A game's own tank: its solve must run with GameSpice Sim on.

var solved := 0


func _solve(input: PackedFloat64Array) -> PackedFloat64Array:
	solved += 1
	return super._solve(input)
