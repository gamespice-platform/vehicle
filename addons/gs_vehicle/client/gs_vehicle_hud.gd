extends Control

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


func _draw() -> void:
	if _state.is_empty():
		return
	var k := clampf(minf(size.x / 1280.0, size.y / 720.0), 0.5, 3.0)
	var centre := size * 0.5
	var kind := str(_state.get("kind", ""))
	if bool(_state.get("optic", false)):
		_optic(centre)
	if not kind.is_empty():
		_crosshair(centre, kind, k)
		var mark: Variant = _state.get("gun_mark")
		if mark is Vector2:
			draw_arc(mark, 7.0 * k, 0.0, TAU, 24, ink, 1.5 * k)
	_panel(k)
	_seats(k)
	if _state.has("turret_yaw"):
		_indicator(Vector2(centre.x, size.y - 90.0 * k), k)
	if bool(_state.get("flies", false)):
		_flight(centre, k)
	var warning := str(_state.get("warning", ""))
	if not warning.is_empty():
		_text(Vector2(centre.x - 200.0 * k, size.y * 0.24), warning, k, warn, 26.0)


## The inside of a closed hull: everything black but the sight's window.
func _optic(centre: Vector2) -> void:
	var half := Vector2(minf(size.x * 0.4, size.y * 0.68), size.y * 0.36)
	var open := Rect2(centre - half, half * 2.0)
	var metal := Color(0.015, 0.018, 0.015)
	draw_rect(Rect2(0.0, 0.0, size.x, open.position.y), metal)
	draw_rect(Rect2(0.0, open.end.y, size.x, size.y - open.end.y), metal)
	draw_rect(Rect2(0.0, open.position.y, open.position.x, open.size.y), metal)
	draw_rect(Rect2(open.end.x, open.position.y, size.x - open.end.x, open.size.y), metal)
	# Cut corners and a rim, so it reads as a sight and not a letterbox.
	var cut := half.y * 0.22
	for x: float in [-1.0, 1.0]:
		for y: float in [-1.0, 1.0]:
			var corner := centre + half * Vector2(x, y)
			draw_colored_polygon(PackedVector2Array([corner, corner - Vector2(x * cut, 0.0), corner - Vector2(0.0, y * cut)]), metal)
	draw_rect(open, Color(ink, 0.25), false, 2.0)


func _crosshair(at: Vector2, kind: String, k: float) -> void:
	var gap := (10.0 if kind == "cannon" else 6.0) * k
	var reach := (26.0 if kind == "cannon" else 16.0) * k
	for way: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		draw_line(at + way * gap, at + way * reach, ink, 1.5 * k)
	if kind == "cannon":
		# Range drops below the aim point.
		for i in range(1, 4):
			var y := reach + i * 12.0 * k
			draw_line(at + Vector2(-6.0 * k, y), at + Vector2(6.0 * k, y), ink, 1.0 * k)
	elif kind == "missile":
		draw_arc(at, 40.0 * k, 0.0, TAU, 32, ink, 1.0 * k)
	draw_circle(at, 1.5 * k, ink)


func _text(at: Vector2, text: String, k: float, colour: Color, px: float = 18.0) -> void:
	var font := get_theme_default_font()
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, int(px * k), colour)


## Bottom centre-right: name, health, ammunition.
func _panel(k: float) -> void:
	var at := Vector2(size.x * 0.5 + 90.0 * k, size.y - 120.0 * k)
	draw_rect(Rect2(at - Vector2(10.0, 24.0) * k, Vector2(240.0, 100.0) * k), shade)
	_text(at, str(_state.get("name", "")), k, ink)
	var health := clampf(float(_state.get("health", 1.0)), 0.0, 1.0)
	var bar := Rect2(at + Vector2(0.0, 12.0) * k, Vector2(220.0, 10.0) * k)
	draw_rect(bar, shade)
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * health, bar.size.y)), warn if health < 0.3 else ink)
	if _state.has("ammo"):
		var reload := float(_state.get("reload", 0.0))
		var line := "RELOADING %.1f" % reload if reload > 0.0 else "%d / %d" % [int(_state["ammo"]), int(_state.get("magazine", 0))]
		_text(at + Vector2(0.0, 52.0) * k, line, k, warn if reload > 0.0 else ink, 24.0)


## Left, above the bottom corner.
func _seats(k: float) -> void:
	var seats: Array = _state.get("seats", [])
	var at := Vector2(24.0 * k, size.y * 0.62)
	for i in seats.size():
		var seat: Dictionary = seats[i]
		var rider := str(seat.get("rider", ""))
		var line := "%d  %s%s" % [i + 1, str(seat.get("name", "")), ("  " + rider) if not rider.is_empty() else ""]
		_text(at + Vector2(0.0, i * 22.0 * k), line, k, ink if bool(seat.get("mine", false)) else Color(ink, 0.55), 16.0)


## The hull and where the turret points on it, turned so up is where the player looks.
func _indicator(at: Vector2, k: float) -> void:
	var view := float(_state.get("view_yaw", 0.0))
	var hull := view - float(_state.get("hull_yaw", 0.0))
	var turret := view - float(_state.get("turret_yaw", 0.0))
	draw_circle(at, 46.0 * k, shade)
	var corners := PackedVector2Array()
	for corner: Vector2 in [Vector2(-14, -24), Vector2(14, -24), Vector2(14, 24), Vector2(-14, 24), Vector2(-14, -24)]:
		corners.append(at + (corner * k).rotated(hull))
	draw_polyline(corners, ink, 1.5 * k)
	draw_line(at, at + Vector2(0.0, -40.0 * k).rotated(turret), ink, 3.0 * k)
	draw_circle(at, 8.0 * k, ink)


func _flight(centre: Vector2, k: float) -> void:
	_text(centre + Vector2(-230.0, 6.0) * k, "%d km/h" % int(float(_state.get("speed", 0.0)) * 3.6), k, ink, 22.0)
	_text(centre + Vector2(160.0, 6.0) * k, "ALT %d" % int(float(_state.get("altitude", 0.0))), k, ink, 22.0)
	var pitch := float(_state.get("pitch", 0.0))
	var roll := float(_state.get("roll", 0.0))
	if _state.has("collective"):
		var box := Rect2(centre + Vector2(-230.0, 20.0) * k, Vector2(70.0, 24.0) * k)
		draw_rect(box, ink, false, 1.0 * k)
		_text(box.position + Vector2(6.0, 18.0) * k, "%d%%" % int(float(_state["collective"]) * 100.0), k, ink)
	if _state.has("heading"):
		_compass(Vector2(centre.x, 40.0 * k), float(_state["heading"]), k)
	# Bank scale: ticks over the centre and a pointer that rolls with the airframe.
	draw_arc(centre, 190.0 * k, -PI * 0.5 - PI / 3.0, -PI * 0.5 + PI / 3.0, 32, Color(ink, 0.4), 1.0 * k)
	for tick in range(-2, 3):
		var way := Vector2.UP.rotated(deg_to_rad(tick * 30.0))
		draw_line(centre + way * 190.0 * k, centre + way * 198.0 * k, ink, 1.0 * k)
	draw_line(centre + Vector2.UP.rotated(roll) * 176.0 * k, centre + Vector2.UP.rotated(roll) * 188.0 * k, ink, 3.0 * k)
	for rung in range(-6, 7):
		var y := (pitch - deg_to_rad(rung * 10.0)) * 320.0 * k
		if absf(y) > 170.0 * k:
			continue
		var half := (90.0 if rung == 0 else 45.0) * k
		for side: float in [-1.0, 1.0]:
			var from := Vector2(side * 30.0 * k, y).rotated(roll)
			var to := Vector2(side * (30.0 * k + half), y).rotated(roll)
			draw_line(centre + from, centre + to, ink, 1.0 * k)


## Ninety degrees of the compass across the top, the heading in the middle.
func _compass(at: Vector2, heading: float, k: float) -> void:
	var wide := 3.5 * k
	var first := ceili((heading - 45.0) / 15.0)
	for n in range(first, first + 6):
		var degrees := posmod(n * 15, 360)
		var x := (n * 15.0 - heading) * wide
		draw_line(at + Vector2(x, 0.0), at + Vector2(x, 8.0 * k), ink, 1.0 * k)
		var label := str(degrees)
		if degrees % 90 == 0:
			label = "NESW"[degrees / 90]
		_text(at + Vector2(x - 8.0 * k, -4.0 * k), label, k, ink, 14.0)
	draw_line(at + Vector2(0.0, 10.0 * k), at + Vector2(0.0, 20.0 * k), ink, 2.0 * k)
