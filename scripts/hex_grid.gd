extends Node2D

var hovered_hex: Vector2i = Vector2i(999999, 999999)


func _process(_delta: float):
	var mouse_world = get_global_mouse_position()
	var new_hover = GameState.pixel_to_hex(mouse_world)
	if new_hover != hovered_hex:
		hovered_hex = new_hover
		queue_redraw()

	if GameState.is_animating:
		queue_redraw()


func _draw():
	var ct = get_canvas_transform()
	var inv_ct = ct.affine_inverse()
	var vp_size = get_viewport_rect().size

	# Compute world-space bounds of the viewport
	var corners = [
		inv_ct * Vector2(0, 0),
		inv_ct * Vector2(vp_size.x, 0),
		inv_ct * Vector2(0, vp_size.y),
		inv_ct * Vector2(vp_size.x, vp_size.y),
	]
	var min_q = 999999
	var max_q = -999999
	var min_r = 999999
	var max_r = -999999
	for corner in corners:
		var h = GameState.pixel_to_hex(corner)
		min_q = mini(min_q, h.x)
		max_q = maxi(max_q, h.x)
		min_r = mini(min_r, h.y)
		max_r = maxi(max_r, h.y)

	# Margin for skewed coordinate system
	min_q -= 3
	max_q += 3
	min_r -= 3
	max_r += 3

	# Draw hexes and pegs
	for q in range(min_q, max_q + 1):
		for r in range(min_r, max_r + 1):
			var coord = Vector2i(q, r)
			GameState.ensure_hex_exists(coord)
			var peg_id = GameState.get_peg_at(coord)
			if peg_id < 0:
				continue

			var hex_center = GameState.hex_to_pixel(coord)

			# Cull if off-screen
			var screen_pos = ct * hex_center
			if screen_pos.x < -120 or screen_pos.x > vp_size.x + 120:
				continue
			if screen_pos.y < -120 or screen_pos.y > vp_size.y + 120:
				continue

			var corners_arr = GameState.hex_corners(hex_center)
			var destroy_t = GameState.get_destroy_progress(peg_id)

			# --- Phase 1: cleared pegs shrink "into the screen" ---
			if destroy_t > 0.0:
				var ease_t = destroy_t * destroy_t  # ease-in (accelerates)
				var s = 1.0 - ease_t
				var alpha = 1.0 - ease_t
				if s > 0.01:
					# Scale hex corners toward center
					var sc = PackedVector2Array()
					for c in corners_arr:
						sc.append(hex_center + (c - hex_center) * s)
					# Gold fill on shrinking hex
					draw_colored_polygon(sc, Color(1.0, 0.85, 0.0, 0.45 * alpha))
					var sc_closed = PackedVector2Array(sc)
					sc_closed.append(sc[0])
					draw_polyline(sc_closed, Color(0.5, 0.4, 0.15, alpha), 1.5, true)
					# Shrinking peg
					draw_circle(hex_center, GameState.PEG_RADIUS * s, Color(0.8, 0.7, 0.2, alpha))
				continue

			# --- Phase 2: cleared pegs at old position → draw empty cell ---
			if GameState.anim_phase == 2 and GameState.cleared_peg_set.has(peg_id):
				var closed = PackedVector2Array(corners_arr)
				closed.append(corners_arr[0])
				draw_polyline(closed, Color(0.25, 0.25, 0.3), 1.5, true)
				continue

			# --- Normal hex outline ---
			var closed = PackedVector2Array(corners_arr)
			closed.append(corners_arr[0])
			draw_polyline(closed, Color(0.25, 0.25, 0.3), 1.5, true)

			# --- Peg at (possibly animated) position ---
			var center = GameState.get_peg_pixel_pos(peg_id)
			var peg_color = Color(0.55, 0.55, 0.6)
			if coord == hovered_hex and not GameState.is_animating:
				peg_color = Color(0.95, 0.85, 0.3)
			draw_circle(center, GameState.PEG_RADIUS, peg_color)
