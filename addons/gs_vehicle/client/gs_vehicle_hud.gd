extends GSSimVehicleHud

## The overlay for somebody in a vehicle: crosshair by weapon kind, the hull and turret
## indicator, health, ammunition and reload, the seats, and a pilot's speed, altitude and
## pitch ladder, with a compass tape, bank arc and collective where the game hands those over. Draws the values it is handed and reads no game.
##
## [codeblock]
## hud.show_state({
##     "name": "Tank", "health": 0.8, "kind": "cannon", "ammo": 12, "magazine": 20, "reload": 0.4,
##     "seats": [{"name": "Driver", "rider": "You", "mine": true}],
##     "hull_yaw": 0.0, "turret_yaw": 0.3, "view_yaw": 0.3,   # radians; turret absolute
##     "speed": 12.0, "altitude": 140.0, "pitch": 0.1, "roll": 0.0, "flies": false,
##     "heading": 90.0,      # pilot: compass degrees, draws the tape
##     "collective": 0.4,    # pilot of a helicopter: -1..1, draws the box under the speed
##     "warning": "",        # a red line under the compass, any seat
##     "optic": false,       # inside a closed hull: frame the view as a sight
##     "gun_mark": Vector2(960, 560),   # where the gun points on screen, if not the centre
## })
## [/codeblock]
##
## No `class_name`: preload this by path.

var ink := Color(0.92, 0.95, 0.9, 0.9)
var warn := Color(1.0, 0.45, 0.3, 0.95)
var shade := Color(0.0, 0.0, 0.0, 0.45)

var _state: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Offsets too: the anchors alone leave a new control at zero size, and everything drawn off the screen.
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func show_state(state: Dictionary) -> void:
	_state = state
	visible = not state.is_empty()
	queue_redraw()
