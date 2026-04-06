extends Node2D

var drag_active: bool = false
var drag_start_peg: int = -1
var mouse_world_pos: Vector2 = Vector2.ZERO


func _process(_delta: float):
	if drag_active:
		var new_pos = get_global_mouse_position()
		if new_pos != mouse_world_pos:
			mouse_world_pos = new_pos
			queue_redraw()

	if GameState.is_animating:
		queue_redraw()


func _draw():
	# Draw all committed edges
	for edge_key in GameState.edges:
		var parts = edge_key.split("-")
		var a = int(parts[0])
		var b = int(parts[1])

		var a_cleared = GameState.cleared_peg_set.has(a)
		var b_cleared = GameState.cleared_peg_set.has(b)

		# Phase 2 (destroy): fade lines touching cleared pegs
		if GameState.anim_phase == 2 and (a_cleared or b_cleared):
			var t = GameState.anim_progress
			var alpha = 1.0 - t * t
			if alpha > 0.01:
				var pos_a = GameState.get_peg_pixel_pos(a)
				var pos_b = GameState.get_peg_pixel_pos(b)
				draw_line(pos_a, pos_b, Color(0.2, 0.7, 0.9, alpha), 3.0, true)
			continue

		# Phase 3 (slide): hide lines touching cleared pegs
		if GameState.anim_phase == 3 and (a_cleared or b_cleared):
			continue

		var pos_a = GameState.get_peg_pixel_pos(a)
		var pos_b = GameState.get_peg_pixel_pos(b)
		draw_line(pos_a, pos_b, Color(0.2, 0.7, 0.9), 3.0, true)

	# --- Phase 1 (glow): bright polygon edges + angle markers ---
	if GameState.anim_phase == 1 and not GameState.scored_polygon.is_empty():
		var pulse = 0.5 + 0.5 * sin(GameState.anim_progress * TAU * 2.0)

		# Draw each polygon separately
		for poly in GameState.scored_polygon:
			# Glow halo (thick, semi-transparent)
			for i in poly.size():
				var pa = GameState.get_peg_pixel_pos(poly[i])
				var pb = GameState.get_peg_pixel_pos(poly[(i + 1) % poly.size()])
				draw_line(pa, pb, Color(1.0, 0.9, 0.3, 0.25 + 0.15 * pulse), 8.0, true)
			# Bright core line
			for i in poly.size():
				var pa = GameState.get_peg_pixel_pos(poly[i])
				var pb = GameState.get_peg_pixel_pos(poly[(i + 1) % poly.size()])
				draw_line(pa, pb, Color(1.0, 0.95, 0.6, 0.8 + 0.2 * pulse), 3.5, true)

		# Acute angle arc markers (green)
		for angle_data in GameState.scored_acute_angles:
			var center: Vector2 = angle_data[0]
			var arc_start: float = angle_data[1]
			var arc_end: float = angle_data[2]
			draw_arc(center, 14.0, arc_start, arc_end, 12,
				Color(0.3, 1.0, 0.4, 0.7 + 0.3 * pulse), 2.5, true)
			draw_circle(center, 4.0, Color(0.3, 1.0, 0.4, 0.8))

	# --- Phase 2 (destroy): scored polygon edges fade ---
	if GameState.anim_phase == 2 and not GameState.scored_polygon.is_empty():
		var t = GameState.anim_progress
		var alpha = 1.0 - t * t
		for poly in GameState.scored_polygon:
			for i in poly.size():
				var pa = GameState.get_peg_pixel_pos(poly[i])
				var pb = GameState.get_peg_pixel_pos(poly[(i + 1) % poly.size()])
				draw_line(pa, pb, Color(1.0, 0.85, 0.0, 0.8 * alpha), 4.0, true)
		# Fade the angle markers too
		for angle_data in GameState.scored_acute_angles:
			var center: Vector2 = angle_data[0]
			var arc_start: float = angle_data[1]
			var arc_end: float = angle_data[2]
			draw_arc(center, 14.0, arc_start, arc_end, 12,
				Color(0.3, 1.0, 0.4, 0.7 * alpha), 2.5, true)

	# Draw drag preview line (color reflects cost)
	if drag_active and drag_start_peg >= 0:
		var start_pos = GameState.get_peg_pixel_pos(drag_start_peg)
		var norm_dist = GameState.get_normalized_distance(start_pos, mouse_world_pos)
		var preview_color: Color
		if norm_dist > GameState.MAX_LINE_COST:
			preview_color = Color(0.9, 0.2, 0.2, 0.4)  # red — too far
		elif norm_dist > 2.0:
			preview_color = Color(0.95, 0.45, 0.2, 0.4)  # orange
		elif norm_dist > 1.0:
			preview_color = Color(0.95, 0.8, 0.2, 0.4)   # yellow
		else:
			preview_color = Color(0.2, 0.7, 0.9, 0.4)     # cyan — normal
		draw_line(start_pos, mouse_world_pos, preview_color, 2.0, true)
