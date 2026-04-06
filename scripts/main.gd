extends Node2D

@onready var camera: Camera2D = $Camera2D
@onready var hex_grid: Node2D = $HexGrid
@onready var line_layer = $LineLayer
@onready var score_label: Label = $UI/ScoreLabel
@onready var direction_label: Label = $UI/DirectionLabel
@onready var ticks_label: Label = $UI/TicksLabel
@onready var game_over_overlay: Control = $UI/GameOverOverlay
@onready var final_score_label: Label = $UI/GameOverOverlay/VBox/FinalScoreLabel
@onready var restart_button: Button = $UI/GameOverOverlay/VBox/RestartButton
@onready var cost_meter: Control = $UI/CostMeter
@onready var shapes_button: Button = $UI/ShapesButton
@onready var shape_history_popup: Control = $UI/ShapeHistoryPopup

var is_panning: bool = false
var drag_peg_id: int = -1

const ZOOM_SPEED: float = 0.1
const MIN_ZOOM: float = 0.2
const MAX_ZOOM: float = 3.0
const GLOW_DURATION: float = 1.0
const DESTROY_DURATION: float = 0.5
const SLIDE_DURATION: float = 0.7


func _ready():
	camera.make_current()
	GameState.score_changed.connect(_on_score_changed)
	GameState.ticks_changed.connect(_on_ticks_changed)
	GameState.game_over_triggered.connect(_on_game_over)
	GameState.animation_finished.connect(_on_animation_finished)
	restart_button.pressed.connect(_on_restart)
	shapes_button.pressed.connect(_on_shapes_button)
	game_over_overlay.visible = false
	shape_history_popup.visible = false
	_update_direction_label()


func _process(delta: float):
	# Update cost meter during drag
	if drag_peg_id >= 0:
		var start_px = GameState.get_peg_pixel_pos(drag_peg_id)
		var mouse_px = get_global_mouse_position()
		var norm_dist = GameState.get_normalized_distance(start_px, mouse_px)
		cost_meter.set_meter_value(norm_dist)
	elif cost_meter.meter_value > 0.0:
		cost_meter.set_meter_value(0.0)

	if GameState.anim_phase == 1:  # glow
		GameState.anim_progress += delta / GLOW_DURATION
		if GameState.anim_progress >= 1.0:
			GameState.anim_progress = 1.0
			GameState.start_destroy_phase()
		hex_grid.queue_redraw()
		line_layer.queue_redraw()
	elif GameState.anim_phase == 2:  # destroy
		GameState.anim_progress += delta / DESTROY_DURATION
		if GameState.anim_progress >= 1.0:
			GameState.anim_progress = 1.0
			GameState.start_slide_phase()
		hex_grid.queue_redraw()
		line_layer.queue_redraw()
	elif GameState.anim_phase == 3:  # slide
		GameState.anim_progress += delta / SLIDE_DURATION
		if GameState.anim_progress >= 1.0:
			GameState.anim_progress = 1.0
			GameState.finish_collapse()
		hex_grid.queue_redraw()
		line_layer.queue_redraw()


func _unhandled_input(event: InputEvent):
	if GameState.is_animating or GameState.is_game_over or shape_history_popup.visible:
		return

	if event is InputEventMouseButton:
		_handle_mouse_button(event)
	elif event is InputEventMouseMotion:
		_handle_mouse_motion(event)


func _handle_mouse_button(event: InputEventMouseButton):
	# Zoom
	if event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_zoom(ZOOM_SPEED)
		get_viewport().set_input_as_handled()
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_zoom(-ZOOM_SPEED)
		get_viewport().set_input_as_handled()
		return

	# Pan (right-click)
	if event.button_index == MOUSE_BUTTON_RIGHT:
		is_panning = event.pressed
		get_viewport().set_input_as_handled()
		return

	# Line drawing (left-click)
	if event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_start_drag()
		else:
			_end_drag()
		get_viewport().set_input_as_handled()


func _handle_mouse_motion(event: InputEventMouseMotion):
	if is_panning:
		camera.position -= event.relative / camera.zoom
		hex_grid.queue_redraw()
		line_layer.queue_redraw()


func _zoom(amount: float):
	var new_zoom = clampf(camera.zoom.x + amount, MIN_ZOOM, MAX_ZOOM)
	camera.zoom = Vector2(new_zoom, new_zoom)
	hex_grid.queue_redraw()
	line_layer.queue_redraw()


func _start_drag():
	var world_pos = get_global_mouse_position()
	var hex = GameState.pixel_to_hex(world_pos)
	var peg_id = GameState.get_peg_at(hex)
	var peg_coord = GameState.peg_positions.get(peg_id, Vector2i(-999, -999))
	var peg_pos = GameState.get_peg_pixel_pos(peg_id) if peg_id >= 0 else Vector2.ZERO
	var dist = world_pos.distance_to(peg_pos) if peg_id >= 0 else -1.0
	print("[HP] _start_drag: mouse_world=%s hex=%s peg=%s coord=%s peg_px=%s dist=%.1f" % [
		world_pos, hex, peg_id, peg_coord, peg_pos, dist])
	if peg_id < 0:
		print("[HP]   -> no peg at hex, ignoring")
		return

	if dist > GameState.PEG_GRAB_RADIUS:
		print("[HP]   -> too far (%.1f > %.1f), ignoring" % [dist, GameState.PEG_GRAB_RADIUS])
		return

	print("[HP]   -> grabbed peg %s" % GameState._peg_str(peg_id))
	drag_peg_id = peg_id
	line_layer.drag_active = true
	line_layer.drag_start_peg = peg_id
	line_layer.mouse_world_pos = world_pos
	line_layer.queue_redraw()


func _end_drag():
	if drag_peg_id < 0:
		line_layer.drag_active = false
		line_layer.queue_redraw()
		return

	var world_pos = get_global_mouse_position()
	var hex = GameState.pixel_to_hex(world_pos)
	var target_peg = GameState.get_peg_at(hex)
	var target_coord = GameState.peg_positions.get(target_peg, Vector2i(-999, -999))
	var target_pos = GameState.get_peg_pixel_pos(target_peg) if target_peg >= 0 else Vector2.ZERO
	var dist = world_pos.distance_to(target_pos) if target_peg >= 0 else -1.0
	print("[HP] _end_drag: from=%s mouse_world=%s hex=%s target=%s coord=%s target_px=%s dist=%.1f" % [
		GameState._peg_str(drag_peg_id), world_pos, hex, target_peg, target_coord, target_pos, dist])

	if target_peg >= 0 and target_peg != drag_peg_id:
		var peg_pos = GameState.get_peg_pixel_pos(target_peg)
		if world_pos.distance_to(peg_pos) <= GameState.PEG_GRAB_RADIUS:
			# Check line cost before committing
			var cost = GameState.compute_line_cost(drag_peg_id, target_peg)
			if cost > GameState.MAX_LINE_COST:
				print("[HP] _end_drag: line too long (cost %d > %d), rejected" % [cost, GameState.MAX_LINE_COST])
			else:
				var added_pairs = GameState.add_edge(drag_peg_id, target_peg)
				if not added_pairs.is_empty():
					# Check for polygon completion FIRST (so the closing line can score)
					var score_results: Array = []
					var seen_polys: Dictionary = {}
					for pair in added_pairs:
						var result = GameState.try_score_polygon(pair[0], pair[1])
						if not result.is_empty():
							var key_arr = result["polygon"].duplicate()
							key_arr.sort()
							var key = str(key_arr)
							if not seen_polys.has(key):
								seen_polys[key] = true
								score_results.append(result)
					if not score_results.is_empty():
						GameState.execute_scores(score_results)
					# Spend ticks AFTER scoring (acute angles may have added ticks)
					GameState.spend_ticks(cost)

	drag_peg_id = -1
	line_layer.drag_active = false
	line_layer.queue_redraw()
	hex_grid.queue_redraw()


func _on_score_changed(new_score: int):
	score_label.text = "Score: %d" % new_score


func _on_ticks_changed(new_ticks: int):
	ticks_label.text = "Ticks: %d" % new_ticks


func _on_game_over():
	final_score_label.text = "Score: %d" % GameState.score
	game_over_overlay.visible = true


func _on_shapes_button():
	shape_history_popup.visible = not shape_history_popup.visible
	shape_history_popup.queue_redraw()


func _on_restart():
	game_over_overlay.visible = false
	shape_history_popup.visible = false
	GameState.reset_game()
	_update_direction_label()
	hex_grid.queue_redraw()
	line_layer.queue_redraw()


func _on_animation_finished():
	_update_direction_label()
	hex_grid.queue_redraw()
	line_layer.queue_redraw()


func _update_direction_label():
	direction_label.text = "Next: %s" % GameState.DIRECTION_NAMES[GameState.collapse_direction]
