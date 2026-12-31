extends "res://addons/gs_vehicle/runtime/gs_vehicle_craft.gd"

## A boat: buoyancy at points along the bottom of its collision shape, drag that resists going sideways, a screw and
## rudder at the stern. Out of the water it does not move; who stays seated is the ride's business, not this.

## The water: [code]func(x: float, z: float) -> float[/code], the surface's height, or NAN where there is none. The
## game sets it. Without it, [member water_level] is used.
var water_height: Callable = Callable()

## A flat sea's height when no [member water_height] is given; NAN is no water at all.
var water_level: float = NAN

## How deep the bottom sits at rest, metres.
var draft: float = 0.4
var side_damping: float = 2.5
var drag_along: float = 0.002
var rudder: float = 0.6
var heave_damping: float = 0.5


func _kind() -> int:
	return 2


func _stock_script() -> Script:
	return load("res://addons/gs_vehicle/runtime/gs_vehicle_boat.gd")


func _layout() -> void:
	_mounts.clear()
	_sides.clear()
	for i in 5:
		var z := lerpf(-0.9, 0.9, float(i) / 4.0) * _extent.z
		for x: float in [-0.85, 0.0, 0.85]:
			_mounts.append(Vector3(x * _extent.x, -_extent.y, z))
			_sides.append(1.0 if i == 4 else 0.0)
