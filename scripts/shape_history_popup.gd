extends Control

const PANEL_W: float = 420.0
const PANEL_H: float = 460.0
const CELL_SIZE: float = 90.0
const COLS: int = 4
const SHAPE_SCALE: float = 10.0  # pixels per hex unit for mini shapes


func _draw():
	if not visible:
		return

	var vp = get_viewport_rect().size
	var px = (vp.x - PANEL_W) / 2
	var py = (vp.y - PANEL_H) / 2

	# Dim background
	draw_rect(Rect2(0, 0, vp.x, vp.y), Color(0, 0, 0, 0.65))

	# Panel background
	draw_rect(Rect2(px, py, PANEL_W, PANEL_H), Color(0.1, 0.1, 0.13))
	draw_rect(Rect2(px, py, PANEL_W, PANEL_H), Color(0.35, 0.35, 0.4), false, 2.0)

	var font = ThemeDB.fallback_font

	# Title
	draw_string(font, Vector2(px + 20, py + 32), "Shape History",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color.WHITE)

	# Shapes grid
	var history = GameState.get_shape_history_list()
	var grid_x = px + 15
	var grid_y = py + 55

	if history.is_empty():
		draw_string(font, Vector2(px + 20, grid_y + 30),
			"No shapes scored yet.", HORIZONTAL_ALIGNMENT_LEFT, -1, 16,
			Color(0.5, 0.5, 0.55))
	else:
		for idx in history.size():
			var entry = history[idx]
			var col = idx % COLS
			var row = idx / COLS
			var cx = grid_x + col * CELL_SIZE + CELL_SIZE / 2
			var cy = grid_y + row * CELL_SIZE + CELL_SIZE / 2
			_draw_shape_entry(Vector2(cx, cy), entry["coords"], entry["count"])

	# Close hint
	draw_string(font, Vector2(px + PANEL_W / 2 - 60, py + PANEL_H - 15),
		"Click anywhere to close", HORIZONTAL_ALIGNMENT_CENTER, -1, 14,
		Color(0.45, 0.45, 0.5))


func _draw_shape_entry(center: Vector2, coords: Array, count: int):
	# Convert hex coords to mini pixel positions centered on `center`
	var points = PackedVector2Array()
	var centroid = Vector2.ZERO
	for c in coords:
		var px = Vector2(
			GameState.HEX_RADIUS * 1.5 * c.x,
			GameState.HEX_RADIUS * (GameState.SQRT3 * 0.5 * c.x + GameState.SQRT3 * c.y)
		) * (SHAPE_SCALE / GameState.LATTICE_CONSTANT)
		points.append(px)
		centroid += px
	centroid /= points.size()

	# Center the shape
	for i in points.size():
		points[i] = center + (points[i] - centroid)

	# Draw filled polygon (subtle)
	if points.size() >= 3:
		draw_colored_polygon(points, Color(0.2, 0.5, 0.7, 0.15))

	# Draw outline
	if points.size() >= 2:
		var closed = PackedVector2Array(points)
		closed.append(points[0])
		draw_polyline(closed, Color(0.3, 0.75, 0.95), 2.0, true)

	# Draw vertex dots
	for p in points:
		draw_circle(p, 2.5, Color(0.5, 0.85, 1.0))

	# Count badge
	var font = ThemeDB.fallback_font
	var badge_color = Color(0.8, 0.8, 0.8) if count <= 2 else Color(0.95, 0.6, 0.2)
	draw_string(font, Vector2(center.x + 22, center.y + 30),
		"%sx" % count, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, badge_color)


func _gui_input(event: InputEvent):
	if visible and event is InputEventMouseButton and event.pressed:
		visible = false
		queue_redraw()
		get_viewport().set_input_as_handled()
