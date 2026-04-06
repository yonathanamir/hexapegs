extends Control

var meter_value: float = 0.0  # 0 = hidden, >0 = normalized distance

const BAR_WIDTH: float = 300.0
const BAR_HEIGHT: float = 16.0
const BAR_MARGIN_BOTTOM: float = 40.0
const MAX_SEGMENTS: int = 3

const COLOR_SEG1 = Color(0.3, 0.85, 0.4)   # green (cost 1)
const COLOR_SEG2 = Color(0.95, 0.8, 0.2)    # yellow (cost 2)
const COLOR_SEG3 = Color(0.95, 0.45, 0.2)   # orange (cost 3)
const COLOR_OVER = Color(0.9, 0.2, 0.2)     # red (too far)
const COLOR_BG = Color(0.15, 0.15, 0.18, 0.85)
const COLOR_TICK = Color(1.0, 1.0, 1.0, 0.7)
const COLOR_TEXT = Color(1.0, 1.0, 1.0, 0.6)


func set_meter_value(val: float):
	if val != meter_value:
		meter_value = val
		queue_redraw()


func _draw():
	if meter_value <= 0.001:
		return

	var vp_size = get_viewport_rect().size
	var bar_x = (vp_size.x - BAR_WIDTH) * 0.5
	var bar_y = vp_size.y - BAR_MARGIN_BOTTOM - BAR_HEIGHT
	var bar_rect = Rect2(bar_x, bar_y, BAR_WIDTH, BAR_HEIGHT)

	# Background
	draw_rect(Rect2(bar_x - 2, bar_y - 2, BAR_WIDTH + 4, BAR_HEIGHT + 4), COLOR_BG)

	# Fill
	var fill_frac = clampf(meter_value / MAX_SEGMENTS, 0.0, 1.0)
	var fill_width = BAR_WIDTH * fill_frac
	var fill_color: Color
	if meter_value > MAX_SEGMENTS:
		fill_color = COLOR_OVER
		fill_width = BAR_WIDTH
	elif meter_value <= 1.0:
		fill_color = COLOR_SEG1
	elif meter_value <= 2.0:
		fill_color = COLOR_SEG2
	else:
		fill_color = COLOR_SEG3
	draw_rect(Rect2(bar_x, bar_y, fill_width, BAR_HEIGHT), fill_color)

	# Tick marks and labels
	var font = ThemeDB.fallback_font
	var font_size = 12
	for i in range(1, MAX_SEGMENTS + 1):
		var tick_x = bar_x + BAR_WIDTH * (float(i) / MAX_SEGMENTS)
		# Vertical tick mark
		draw_line(Vector2(tick_x, bar_y - 3), Vector2(tick_x, bar_y + BAR_HEIGHT + 3),
			COLOR_TICK, 1.5)
		# Number label above
		var label = str(i)
		var label_size = font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
		draw_string(font, Vector2(tick_x - label_size.x * 0.5, bar_y - 6),
			label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, COLOR_TEXT)

	# Outline
	draw_rect(bar_rect, Color(0.4, 0.4, 0.45, 0.6), false, 1.0)
