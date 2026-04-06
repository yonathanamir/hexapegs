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

		# Phase 1: fade lines touching cleared pegs
		if GameState.anim_phase == 1 and (a_cleared or b_cleared):
			var t = GameState.anim_progress
			var alpha = 1.0 - t * t
			if alpha > 0.01:
				var pos_a = GameState.get_peg_pixel_pos(a)
				var pos_b = GameState.get_peg_pixel_pos(b)
				draw_line(pos_a, pos_b, Color(0.2, 0.7, 0.9, alpha), 3.0, true)
			continue

		# Phase 2: hide lines touching cleared pegs (they reappear after collapse)
		if GameState.anim_phase == 2 and (a_cleared or b_cleared):
			continue

		var pos_a = GameState.get_peg_pixel_pos(a)
		var pos_b = GameState.get_peg_pixel_pos(b)
		draw_line(pos_a, pos_b, Color(0.2, 0.7, 0.9), 3.0, true)

	# Phase 1: scored polygon edges shrink with pegs (gold, fading)
	if GameState.anim_phase == 1 and not GameState.scored_polygon.is_empty():
		var t = GameState.anim_progress
		var alpha = 1.0 - t * t
		var poly = GameState.scored_polygon
		for i in poly.size():
			var pa = GameState.get_peg_pixel_pos(poly[i])
			var pb = GameState.get_peg_pixel_pos(poly[(i + 1) % poly.size()])
			draw_line(pa, pb, Color(1.0, 0.85, 0.0, 0.8 * alpha), 4.0, true)

	# Draw drag preview line
	if drag_active and drag_start_peg >= 0:
		var start_pos = GameState.get_peg_pixel_pos(drag_start_peg)
		draw_line(start_pos, mouse_world_pos, Color(0.2, 0.7, 0.9, 0.4), 2.0, true)
