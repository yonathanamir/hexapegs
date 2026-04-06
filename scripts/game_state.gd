extends Node

# --- Constants ---
const HEX_RADIUS: float = 40.0
const SQRT3: float = 1.7320508075688772
const PEG_RADIUS: float = 6.0
const PEG_GRAB_RADIUS: float = 20.0
const MAX_GRID_RADIUS: int = 50
const LATTICE_CONSTANT: float = SQRT3 * HEX_RADIUS  # ~69.28, distance between adjacent hex centers
const MAX_LINE_COST: int = 3

const HEX_NEIGHBORS = [
	Vector2i(1, 0), Vector2i(-1, 0),
	Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, -1), Vector2i(-1, 1),
]

const COLLAPSE_DIRECTIONS = [
	Vector2i(0, -1),   # N
	Vector2i(1, -1),   # NE
	Vector2i(1, 0),    # E
	Vector2i(0, 1),    # S
	Vector2i(-1, 1),   # SW
	Vector2i(-1, 0),   # W
]

const DIRECTION_NAMES = ["N", "NE", "E", "S", "SW", "W"]

# --- Peg data ---
var peg_id_counter: int = 0
var peg_positions: Dictionary = {}   # peg_id -> Vector2i
var grid: Dictionary = {}            # Vector2i -> peg_id

# --- Edge data ---
var edges: Dictionary = {}           # "minId-maxId" -> true
var adjacency: Dictionary = {}       # peg_id -> Array[peg_id]

# --- Game state ---
var score: int = 0
var ticks: int = 10
var collapse_direction: int = 0
var is_game_over: bool = false
var shape_history: Dictionary = {}   # canonical_key -> {"count": int, "coords": Array[Vector2i]}

# --- Animation ---
# anim_phase: 0=idle, 1=glow, 2=destroy (shrink into screen), 3=slide (fill gaps)
var anim_phase: int = 0
var anim_progress: float = 0.0      # 0→1 within current phase
var anim_moves: Dictionary = {}      # peg_id -> [old_coord, new_coord]
var cleared_peg_set: Dictionary = {} # peg_id -> true (pegs being destroyed)

var is_animating: bool:
	get: return anim_phase > 0

# --- Scoring visual ---
var scored_polygon: Array = []       # peg_ids forming the polygon
var scored_enclosed: Array = []      # Vector2i coords enclosed
var scored_acute_angles: Array = []  # [[pixel_pos, arc_start, arc_end], ...]

# --- Fibonacci cache ---
var _fib_cache: Array = [0, 1]

signal score_changed(new_score: int)
signal ticks_changed(new_ticks: int)
signal game_over_triggered()
signal animation_finished()


func _ready():
	_initialize_grid(12)


# ========================
# Grid initialization
# ========================

func _initialize_grid(radius: int):
	for q in range(-radius, radius + 1):
		for r in range(-radius, radius + 1):
			if abs(-q - r) <= radius:
				_create_peg(Vector2i(q, r))


func _create_peg(coord: Vector2i) -> int:
	var id = peg_id_counter
	peg_id_counter += 1
	peg_positions[id] = coord
	grid[coord] = id
	return id


func ensure_hex_exists(coord: Vector2i):
	if grid.has(coord):
		return
	var dist = maxi(maxi(abs(coord.x), abs(coord.y)), abs(-coord.x - coord.y))
	if dist > MAX_GRID_RADIUS:
		return
	_create_peg(coord)


# ========================
# Coordinate conversion
# ========================

func hex_to_pixel(coord: Vector2i) -> Vector2:
	return Vector2(
		HEX_RADIUS * 1.5 * coord.x,
		HEX_RADIUS * (SQRT3 * 0.5 * coord.x + SQRT3 * coord.y)
	)


func pixel_to_hex(pos: Vector2) -> Vector2i:
	var q = (2.0 / 3.0 * pos.x) / HEX_RADIUS
	var r = (-1.0 / 3.0 * pos.x + SQRT3 / 3.0 * pos.y) / HEX_RADIUS
	return _axial_round(q, r)


func _axial_round(qf: float, rf: float) -> Vector2i:
	var sf = -qf - rf
	var qi = round(qf)
	var ri = round(rf)
	var si = round(sf)
	if abs(qi - qf) > abs(ri - rf) and abs(qi - qf) > abs(si - sf):
		qi = -ri - si
	elif abs(ri - rf) > abs(si - sf):
		ri = -qi - si
	return Vector2i(int(qi), int(ri))


func get_peg_at(coord: Vector2i) -> int:
	return grid.get(coord, -1)


func get_peg_pixel_pos(peg_id: int) -> Vector2:
	if not peg_positions.has(peg_id):
		return Vector2.ZERO
	# Phase 3 (slide): interpolate non-cleared pegs; cleared stay at original pos
	if anim_phase == 3 and anim_moves.has(peg_id) and not cleared_peg_set.has(peg_id):
		var old_px = hex_to_pixel(anim_moves[peg_id][0])
		var new_px = hex_to_pixel(anim_moves[peg_id][1])
		return old_px.lerp(new_px, _ease_out(anim_progress))
	return hex_to_pixel(peg_positions[peg_id])


func get_destroy_progress(peg_id: int) -> float:
	## Returns 0.0 normally, or 0→1 during phase 2 for cleared pegs.
	if anim_phase == 2 and cleared_peg_set.has(peg_id):
		return anim_progress
	return 0.0


static func _ease_out(t: float) -> float:
	return 1.0 - (1.0 - t) * (1.0 - t)


func hex_corners(center: Vector2) -> PackedVector2Array:
	var corners = PackedVector2Array()
	for i in 6:
		var angle = PI / 3.0 * i
		corners.append(center + Vector2(cos(angle), sin(angle)) * HEX_RADIUS)
	return corners


# ========================
# Edge management
# ========================

func _edge_key(a: int, b: int) -> String:
	return "%d-%d" % [mini(a, b), maxi(a, b)]


func has_edge(a: int, b: int) -> bool:
	return edges.has(_edge_key(a, b))


func _peg_str(pid: int) -> String:
	if peg_positions.has(pid):
		var c = peg_positions[pid]
		return "%d(%d,%d)" % [pid, c.x, c.y]
	return "%d(?)" % pid


func add_edge(a: int, b: int) -> Array:
	## Add edge a-b, splitting only at pegs where an existing edge also crosses.
	## Returns array of [peg_a, peg_b] pairs that were newly added.
	if a == b or a < 0 or b < 0:
		return []
	if has_edge(a, b):
		print("[HP] add_edge REJECTED: %s <-> %s (duplicate)" % [_peg_str(a), _peg_str(b)])
		return []

	# Find pegs on the segment a-b, then filter to only those where
	# an existing edge ALSO passes through (actual crossing points)
	var on_segment = _find_pegs_on_segment(a, b)
	var split_pegs: Array = []
	for mid_id in on_segment:
		if _any_edge_passes_through(mid_id):
			split_pegs.append(mid_id)

	if not split_pegs.is_empty():
		print("[HP] add_edge: splitting %s <-> %s at crossings %s" % [
			_peg_str(a), _peg_str(b), split_pegs.map(_peg_str)])

	# Build chain: a -> split_pegs -> b
	var chain: Array = [a]
	chain.append_array(split_pegs)
	chain.append(b)

	var added: Array = []
	for i in range(chain.size() - 1):
		if _add_edge_raw(chain[i], chain[i + 1]):
			added.append([chain[i], chain[i + 1]])

	# Split existing edges at the crossing pegs
	for mid_id in split_pegs:
		_split_edges_through_peg(mid_id)

	# Also split any existing edges that pass through the endpoints
	# (handles case where an old long edge crosses a newly-connected peg)
	_split_edges_through_peg(a)
	_split_edges_through_peg(b)

	return added


func _any_edge_passes_through(mid_id: int) -> bool:
	## Check if any existing edge in the graph passes through mid_id's center.
	var mid_px = hex_to_pixel(peg_positions[mid_id])
	for edge_key in edges:
		var parts = edge_key.split("-")
		var ea = int(parts[0])
		var eb = int(parts[1])
		if ea == mid_id or eb == mid_id:
			continue
		var ea_px = hex_to_pixel(peg_positions[ea])
		var eb_px = hex_to_pixel(peg_positions[eb])
		var d = eb_px - ea_px
		var len_sq = d.dot(d)
		if len_sq < 0.01:
			continue
		var t = (mid_px - ea_px).dot(d) / len_sq
		if t <= 0.001 or t >= 0.999:
			continue
		if mid_px.distance_to(ea_px + d * t) < 1.0:
			return true
	return false


func _add_edge_raw(a: int, b: int) -> bool:
	## Internal: add a single edge without splitting.
	if a == b or a < 0 or b < 0:
		return false
	var key = _edge_key(a, b)
	if edges.has(key):
		return false
	edges[key] = true
	if not adjacency.has(a):
		adjacency[a] = []
	adjacency[a].append(b)
	if not adjacency.has(b):
		adjacency[b] = []
	adjacency[b].append(a)
	print("[HP]   raw_edge: %s <-> %s" % [_peg_str(a), _peg_str(b)])
	return true


func _find_pegs_on_segment(a_id: int, b_id: int) -> Array:
	## Find peg IDs whose centers lie exactly on segment a-b (excluding endpoints).
	## Returned sorted by distance from a.
	var a_c = peg_positions[a_id]
	var b_c = peg_positions[b_id]
	var a_px = hex_to_pixel(a_c)
	var b_px = hex_to_pixel(b_c)
	var d = b_px - a_px
	var len_sq = d.dot(d)
	if len_sq < 0.01:
		return []

	var result: Array = []
	var qlo = mini(a_c.x, b_c.x) - 1
	var qhi = maxi(a_c.x, b_c.x) + 1
	var rlo = mini(a_c.y, b_c.y) - 1
	var rhi = maxi(a_c.y, b_c.y) + 1

	for q in range(qlo, qhi + 1):
		for r in range(rlo, rhi + 1):
			var coord = Vector2i(q, r)
			if coord == a_c or coord == b_c:
				continue
			if not grid.has(coord):
				continue
			var px = hex_to_pixel(coord)
			var t = (px - a_px).dot(d) / len_sq
			if t <= 0.001 or t >= 0.999:
				continue
			if px.distance_to(a_px + d * t) < 1.0:
				result.append(grid[coord])

	# Sort by distance from a
	result.sort_custom(func(p1: int, p2: int) -> bool:
		return hex_to_pixel(peg_positions[p1]).distance_squared_to(a_px) < \
			   hex_to_pixel(peg_positions[p2]).distance_squared_to(a_px))
	return result


func _split_edges_through_peg(mid_id: int):
	## Check all existing edges; if any pass through mid_id's center, split them.
	var mid_px = hex_to_pixel(peg_positions[mid_id])
	var to_split: Array = []

	for edge_key in edges:
		var parts = edge_key.split("-")
		var ea = int(parts[0])
		var eb = int(parts[1])
		if ea == mid_id or eb == mid_id:
			continue  # already connected
		var ea_px = hex_to_pixel(peg_positions[ea])
		var eb_px = hex_to_pixel(peg_positions[eb])
		var d = eb_px - ea_px
		var len_sq = d.dot(d)
		if len_sq < 0.01:
			continue
		var t = (mid_px - ea_px).dot(d) / len_sq
		if t <= 0.001 or t >= 0.999:
			continue
		if mid_px.distance_to(ea_px + d * t) < 1.0:
			to_split.append([ea, eb])

	for pair in to_split:
		print("[HP]   splitting existing edge %s <-> %s at %s" % [
			_peg_str(pair[0]), _peg_str(pair[1]), _peg_str(mid_id)])
		remove_edge(pair[0], pair[1])
		_add_edge_raw(pair[0], mid_id)
		_add_edge_raw(mid_id, pair[1])


func remove_edge(a: int, b: int):
	edges.erase(_edge_key(a, b))
	if adjacency.has(a):
		adjacency[a].erase(b)
	if adjacency.has(b):
		adjacency[b].erase(a)


# ========================
# Polygon detection (face-walk in planar graph)
# ========================

func find_minimal_cycle(a: int, b: int) -> Array:
	print("[HP] find_cycle: edge %s <-> %s" % [_peg_str(a), _peg_str(b)])
	var face1 = _walk_face(a, b)
	var face2 = _walk_face(b, a)

	var area1 = absf(_signed_area(face1)) if face1.size() >= 3 else 0.0
	var area2 = absf(_signed_area(face2)) if face2.size() >= 3 else 0.0
	print("[HP]   face1(%d verts): %s  area=%.1f" % [face1.size(), face1.map(_peg_str), area1])
	print("[HP]   face2(%d verts): %s  area=%.1f" % [face2.size(), face2.map(_peg_str), area2])

	# Prefer the face with smallest positive area (natural planar face)
	var best: Array = []
	var best_area = INF
	for face in [face1, face2]:
		if face.size() >= 3:
			var area = absf(_signed_area(face))
			if area > 0.01 and area < best_area:
				best_area = area
				best = face

	# Fallback: accept any valid cycle even with area ≈ 0
	# (handles self-intersecting / bowtie shapes)
	if best.is_empty():
		var smallest: Array = []
		for face in [face1, face2]:
			if face.size() >= 3:
				if smallest.is_empty() or face.size() < smallest.size():
					smallest = face
		best = smallest

	print("[HP]   best: %s (area=%.1f)" % [best.map(_peg_str) if not best.is_empty() else "NONE", best_area if not best.is_empty() else 0.0])
	return best


func _walk_face(start_from: int, start_to: int) -> Array:
	var label = "walk(%s→%s)" % [_peg_str(start_from), _peg_str(start_to)]
	var path: Array = [start_from]
	var visited: Dictionary = {start_from: true}
	var prev = start_from
	var current = start_to
	var max_steps = mini(edges.size() * 2 + 10, 500)

	for _i in max_steps:
		if current == start_from:
			print("[HP]   %s step %d: reached start -> cycle complete, path=%s" % [label, _i, path.map(_peg_str)])
			break
		if visited.has(current):
			print("[HP]   %s step %d: %s already visited -> ABORT" % [label, _i, _peg_str(current)])
			return []  # non-simple cycle
		visited[current] = true
		path.append(current)

		var next_peg = _next_ccw(current, prev)
		if next_peg < 0:
			print("[HP]   %s step %d: dead end at %s -> ABORT" % [label, _i, _peg_str(current)])
			return []
		print("[HP]   %s step %d: at %s from %s -> next %s" % [label, _i, _peg_str(current), _peg_str(prev), _peg_str(next_peg)])
		prev = current
		current = next_peg

	if current != start_from or path.size() < 3:
		print("[HP]   %s FAILED: current=%s start=%s pathLen=%d" % [label, _peg_str(current), _peg_str(start_from), path.size()])
		return []
	return path


func _next_ccw(at: int, came_from: int) -> int:
	if not adjacency.has(at):
		return -1
	var nbrs: Array = adjacency[at]
	if nbrs.is_empty():
		return -1
	if nbrs.size() == 1:
		return nbrs[0]

	var at_pos = hex_to_pixel(peg_positions[at])
	var from_pos = hex_to_pixel(peg_positions[came_from])
	var ref_angle = (from_pos - at_pos).angle()

	var best = -1
	var best_diff = TAU + 1.0
	var angle_info: Array = []
	for nb in nbrs:
		if nb == came_from:
			continue
		var nb_pos = hex_to_pixel(peg_positions[nb])
		var nb_angle = (nb_pos - at_pos).angle()
		var diff = fmod(nb_angle - ref_angle + TAU, TAU)
		if diff < 0.001:
			diff = TAU
		angle_info.append("%s(a=%.2f d=%.2f)" % [_peg_str(nb), nb_angle, diff])
		if diff < best_diff:
			best_diff = diff
			best = nb
	var result = best if best >= 0 else came_from
	print("[HP]     ccw at %s from %s: ref=%.2f candidates=[%s] -> %s" % [
		_peg_str(at), _peg_str(came_from), ref_angle,
		", ".join(angle_info), _peg_str(result)])
	return result


func _signed_area(poly_ids: Array) -> float:
	var area = 0.0
	var n = poly_ids.size()
	for i in n:
		var p1 = hex_to_pixel(peg_positions[poly_ids[i]])
		var p2 = hex_to_pixel(peg_positions[poly_ids[(i + 1) % n]])
		area += p1.x * p2.y - p2.x * p1.y
	return area * 0.5


# ========================
# Enclosed hex counting
# ========================

func compute_enclosed_hexes(poly_ids: Array) -> Array:
	var pixel_poly = PackedVector2Array()
	var poly_coords: Dictionary = {}
	var min_q = 999999
	var max_q = -999999
	var min_r = 999999
	var max_r = -999999

	for pid in poly_ids:
		var c = peg_positions[pid]
		pixel_poly.append(hex_to_pixel(c))
		poly_coords[c] = true
		min_q = mini(min_q, c.x)
		max_q = maxi(max_q, c.x)
		min_r = mini(min_r, c.y)
		max_r = maxi(max_r, c.y)

	var enclosed: Array = []
	for q in range(min_q - 2, max_q + 3):
		for r in range(min_r - 2, max_r + 3):
			var coord = Vector2i(q, r)
			if poly_coords.has(coord) or not grid.has(coord):
				continue
			if _point_in_polygon(hex_to_pixel(coord), pixel_poly):
				enclosed.append(coord)
	return enclosed


func _point_in_polygon(point: Vector2, poly: PackedVector2Array) -> bool:
	var n = poly.size()
	var inside = false
	var j = n - 1
	for i in n:
		var pi = poly[i]
		var pj = poly[j]
		if ((pi.y > point.y) != (pj.y > point.y)) and \
		   (point.x < (pj.x - pi.x) * (point.y - pi.y) / (pj.y - pi.y) + pi.x):
			inside = not inside
		j = i
	return inside


# ========================
# Pierced hex detection
# ========================

func _find_pierced_hexes(polygon_ids: Array) -> Array:
	## Find hex centers that lie exactly on a polygon edge segment
	## (excluding the polygon's own vertices).
	var poly_coords: Dictionary = {}
	for pid in polygon_ids:
		poly_coords[peg_positions[pid]] = true

	var pierced: Dictionary = {}  # Vector2i -> true
	var n = polygon_ids.size()
	for i in n:
		var a_c = peg_positions[polygon_ids[i]]
		var b_c = peg_positions[polygon_ids[(i + 1) % n]]
		var a_px = hex_to_pixel(a_c)
		var b_px = hex_to_pixel(b_c)
		var d = b_px - a_px
		var len_sq = d.dot(d)
		if len_sq < 0.01:
			continue

		# Check hexes in the bounding box of this edge
		var qlo = mini(a_c.x, b_c.x) - 1
		var qhi = maxi(a_c.x, b_c.x) + 1
		var rlo = mini(a_c.y, b_c.y) - 1
		var rhi = maxi(a_c.y, b_c.y) + 1

		for q in range(qlo, qhi + 1):
			for r in range(rlo, rhi + 1):
				var coord = Vector2i(q, r)
				if poly_coords.has(coord) or pierced.has(coord):
					continue
				if not grid.has(coord):
					continue
				var px = hex_to_pixel(coord)
				# Project onto segment: t in (0,1) means strictly between endpoints
				var t = (px - a_px).dot(d) / len_sq
				if t <= 0.001 or t >= 0.999:
					continue
				var closest = a_px + d * t
				if px.distance_to(closest) < 1.0:
					pierced[coord] = true

	return pierced.keys()


# ========================
# Fibonacci
# ========================

func fibonacci(n: int) -> int:
	if n <= 0:
		return 0
	while _fib_cache.size() <= n:
		var s = _fib_cache.size()
		_fib_cache.append(_fib_cache[s - 1] + _fib_cache[s - 2])
	return _fib_cache[n]


# ========================
# Scoring
# ========================

func try_score_polygon(a: int, b: int) -> Dictionary:
	print("[HP] === try_score_polygon: %s <-> %s ===" % [_peg_str(a), _peg_str(b)])
	var polygon = find_minimal_cycle(a, b)
	if polygon.is_empty():
		print("[HP] === NO POLYGON FOUND ===")
		return {}
	var enclosed = compute_enclosed_hexes(polygon)
	var pierced = _find_pierced_hexes(polygon)
	print("[HP]   enclosed=%s  pierced=%s" % [enclosed, pierced])
	# Merge enclosed + pierced (deduplicated)
	var extra_set: Dictionary = {}
	for c in enclosed:
		extra_set[c] = true
	for c in pierced:
		extra_set[c] = true
	var all_extra: Array = extra_set.keys()
	var n = polygon.size() + all_extra.size()
	var pts = fibonacci(n)
	print("[HP] === SCORE: polygon=%s N=%d fib=%d ===" % [polygon.map(_peg_str), n, pts])
	return {
		"polygon": polygon,
		"enclosed": all_extra,
		"n": n,
		"points": pts,
	}


func spend_ticks(amount: int) -> bool:
	## Spend ticks for drawing a line. Returns false if game over.
	ticks -= amount
	ticks_changed.emit(ticks)
	if ticks <= 0:
		is_game_over = true
		game_over_triggered.emit()
		return false
	return true


func compute_line_cost(a_id: int, b_id: int) -> int:
	## Compute tick cost for a line between two pegs: ceil(distance / lattice_constant), capped.
	var dist = hex_to_pixel(peg_positions[a_id]).distance_to(hex_to_pixel(peg_positions[b_id]))
	return clampi(ceili(dist / LATTICE_CONSTANT - 0.001), 1, MAX_LINE_COST)


func get_normalized_distance(from_px: Vector2, to_px: Vector2) -> float:
	## Raw normalized distance for the cost meter (0.0 = same point, 1.0 = one lattice unit).
	return from_px.distance_to(to_px) / LATTICE_CONSTANT


func _count_acute_angles(polygon_ids: Array) -> int:
	## Count vertices where the angle is acute (< 90°).
	## Also appends visualization data to scored_acute_angles.
	var count = 0
	var n = polygon_ids.size()
	if n < 3:
		return 0
	for i in n:
		var prev_px = hex_to_pixel(peg_positions[polygon_ids[(i - 1 + n) % n]])
		var curr_px = hex_to_pixel(peg_positions[polygon_ids[i]])
		var next_px = hex_to_pixel(peg_positions[polygon_ids[(i + 1) % n]])
		var v1 = (prev_px - curr_px).normalized()
		var v2 = (next_px - curr_px).normalized()
		if v1.dot(v2) > 0.001:  # cos(angle) > 0 → angle < 90°
			count += 1
			# Store arc data for rendering: [center, arc_start_angle, arc_end_angle]
			var a1 = v1.angle()
			var a2 = v2.angle()
			var diff = fmod(a2 - a1 + TAU, TAU)
			if diff > PI:
				# Swap so arc spans the acute angle (< PI)
				scored_acute_angles.append([curr_px, a2, a2 + (TAU - diff)])
			else:
				scored_acute_angles.append([curr_px, a1, a1 + diff])
	return count


static func _hex_rotate(coord: Vector2i, rot: int) -> Vector2i:
	## Rotate a hex axial coordinate by rot * 60° around the origin.
	var q = coord.x
	var r = coord.y
	match rot:
		0: return Vector2i(q, r)
		1: return Vector2i(-r, q + r)
		2: return Vector2i(-q - r, q)
		3: return Vector2i(-q, -r)
		4: return Vector2i(r, -q - r)
		5: return Vector2i(q + r, -q)
	return coord


func _canonicalize_polygon(polygon_ids: Array) -> String:
	## Canonical shape key invariant to translation, rotation, and reflection.
	var n = polygon_ids.size()
	var coords: Array = []
	for pid in polygon_ids:
		coords.append(peg_positions[pid])

	var best_key = ""

	# Try forward and reverse winding (handles reflection)
	for reverse in [false, true]:
		var ordered = coords.duplicate()
		if reverse:
			ordered.reverse()
		for start in n:
			var origin = ordered[start]
			var relative: Array = []
			for j in n:
				relative.append(ordered[(start + j) % n] - origin)
			for rot in 6:
				var parts: PackedStringArray = PackedStringArray()
				for v in relative:
					var rv = _hex_rotate(v, rot)
					parts.append("%d,%d" % [rv.x, rv.y])
				var key = "|".join(parts)
				if best_key == "" or key < best_key:
					best_key = key
	return best_key


func _parse_shape_coords(key: String) -> Array:
	## Parse a canonical key back into Array[Vector2i].
	var coords: Array = []
	for part in key.split("|"):
		var xy = part.split(",")
		coords.append(Vector2i(int(xy[0]), int(xy[1])))
	return coords


func get_shape_history_list() -> Array:
	## Returns sorted array of {"key": String, "coords": Array, "count": int}.
	var result: Array = []
	for key in shape_history:
		result.append({
			"key": key,
			"coords": shape_history[key]["coords"],
			"count": shape_history[key]["count"],
		})
	result.sort_custom(func(a, b): return a["count"] > b["count"])
	return result


func reset_game():
	## Reset all state for a new game.
	peg_id_counter = 0
	peg_positions.clear()
	grid.clear()
	edges.clear()
	adjacency.clear()
	score = 0
	ticks = 10
	collapse_direction = 0
	is_game_over = false
	shape_history.clear()
	anim_phase = 0
	anim_progress = 0.0
	anim_moves.clear()
	cleared_peg_set.clear()
	scored_polygon.clear()
	scored_enclosed.clear()
	scored_acute_angles.clear()
	_initialize_grid(12)
	score_changed.emit(score)
	ticks_changed.emit(ticks)


func execute_scores(results: Array):
	## Score one or more polygons simultaneously.
	var total_points: int = 0
	var all_polygon_pids: Dictionary = {}   # peg_id -> true
	var all_enclosed_coords: Dictionary = {} # Vector2i -> true

	for result in results:
		total_points += result["points"]
		var poly: Array = result["polygon"]
		for pid in poly:
			all_polygon_pids[pid] = true
		for coord in result["enclosed"]:
			all_enclosed_coords[coord] = true

	# Remove ALL edges connected to any cleared peg (polygon + enclosed)
	var cleared_pids: Dictionary = all_polygon_pids.duplicate()
	for coord in all_enclosed_coords:
		var pid = grid.get(coord, -1)
		if pid >= 0:
			cleared_pids[pid] = true
	for pid in cleared_pids:
		if adjacency.has(pid):
			var neighbors = adjacency[pid].duplicate()
			for nb in neighbors:
				remove_edge(pid, nb)

	# Count acute angles, apply shape variety diminish, earn ticks
	scored_acute_angles.clear()
	var ticks_earned: int = 0
	for result in results:
		var poly = result["polygon"]
		var acute = _count_acute_angles(poly)
		# Shape variety: repeated shapes earn fewer ticks
		var key = _canonicalize_polygon(poly)
		var prev_count = shape_history[key]["count"] if shape_history.has(key) else 0
		var diminished = maxi(0, acute - prev_count)
		ticks_earned += diminished
		# Record in history
		if not shape_history.has(key):
			shape_history[key] = {"count": 1, "coords": _parse_shape_coords(key)}
		else:
			shape_history[key]["count"] += 1
		print("[HP] shape %s: %d acute, seen %d times before, ticks earned: %d" % [
			key.left(30), acute, prev_count, diminished])
	# Multi-shape combo bonus: scoring N>=2 shapes from one line earns N bonus ticks
	var num_shapes = results.size()
	if num_shapes >= 2:
		ticks_earned += num_shapes
		print("[HP] multi-shape combo: %d shapes = +%d bonus ticks" % [num_shapes, num_shapes])
	ticks += ticks_earned
	ticks_changed.emit(ticks)
	print("[HP] total ticks earned: %d (ticks now %d)" % [ticks_earned, ticks])

	score += total_points
	score_changed.emit(score)

	var polygon_list: Array = all_polygon_pids.keys()
	var enclosed_list: Array = all_enclosed_coords.keys()

	# Collect all cleared hex positions
	var cleared: Array = []
	for pid in polygon_list:
		cleared.append(peg_positions[pid])
	cleared.append_array(enclosed_list)

	# Store for visual highlighting (array of polygon arrays, not flattened)
	scored_polygon = []
	for result in results:
		scored_polygon.append(result["polygon"])
	scored_enclosed = enclosed_list

	# Build cleared peg set
	cleared_peg_set.clear()
	for pid in polygon_list:
		cleared_peg_set[pid] = true
	for coord in enclosed_list:
		var pid = grid.get(coord, -1)
		if pid >= 0:
			cleared_peg_set[pid] = true

	# Compute collapse and start destroy phase
	var moves = _compute_collapse(cleared)
	_start_animation(moves)


# ========================
# Collapse mechanic
# ========================

func _get_lane_key(coord: Vector2i, direction: Vector2i) -> int:
	# Two hexes are in the same lane iff they differ by a multiple of direction
	if direction.x == 0:       # (0,-1) or (0,1)  → lanes identified by q
		return coord.x
	elif direction.y == 0:     # (1,0) or (-1,0)   → lanes identified by r
		return coord.y
	else:                      # (1,-1) or (-1,1)  → lanes identified by q+r
		return coord.x + coord.y


func _compute_collapse(cleared_coords: Array) -> Dictionary:
	var direction = COLLAPSE_DIRECTIONS[collapse_direction]
	var movement = Vector2i(-direction.x, -direction.y)
	var movement_pixel = hex_to_pixel(movement)

	var cleared_set: Dictionary = {}
	for c in cleared_coords:
		cleared_set[c] = true

	# Find which lanes are affected
	var affected_keys: Dictionary = {}
	for c in cleared_coords:
		affected_keys[_get_lane_key(c, direction)] = true

	var moves: Dictionary = {}

	for lane_key in affected_keys:
		# Collect every grid position in this lane
		var lane_pos: Array = []
		for coord in grid:
			if _get_lane_key(coord, direction) == lane_key:
				lane_pos.append(coord)

		# Sort: destination end first (highest dot with movement direction)
		lane_pos.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return hex_to_pixel(a).dot(movement_pixel) > hex_to_pixel(b).dot(movement_pixel)
		)

		# Separate non-cleared and cleared pegs (preserving sorted order)
		var non_cleared: Array = []
		var cleared_pegs: Array = []
		for pos in lane_pos:
			var pid = grid.get(pos, -1)
			if pid < 0:
				continue
			if cleared_set.has(pos):
				cleared_pegs.append(pid)
			else:
				non_cleared.append(pid)

		# Non-cleared fill from destination end; cleared go to source end
		var all_pegs = non_cleared + cleared_pegs
		for i in mini(all_pegs.size(), lane_pos.size()):
			var pid = all_pegs[i]
			var old_coord = peg_positions[pid]
			var new_coord = lane_pos[i]
			if old_coord != new_coord:
				moves[pid] = [old_coord, new_coord]

	return moves


func _start_animation(moves: Dictionary):
	anim_moves = moves
	anim_progress = 0.0
	anim_phase = 1  # start with glow phase
	if cleared_peg_set.is_empty():
		start_destroy_phase()


func start_destroy_phase():
	## Transition from glow phase to destroy phase.
	anim_progress = 0.0
	anim_phase = 2
	if cleared_peg_set.is_empty():
		start_slide_phase()


func start_slide_phase():
	## Transition from destroy phase to slide phase.
	anim_progress = 0.0
	anim_phase = 3
	if anim_moves.is_empty():
		finish_collapse()


func finish_collapse():
	# Clear old positions
	for pid in anim_moves:
		var old_c: Vector2i = anim_moves[pid][0]
		if grid.get(old_c, -1) == pid:
			grid.erase(old_c)
	# Assign new positions
	for pid in anim_moves:
		var new_c: Vector2i = anim_moves[pid][1]
		peg_positions[pid] = new_c
		grid[new_c] = pid

	collapse_direction = (collapse_direction + 1) % 6
	anim_moves.clear()
	anim_progress = 0.0
	anim_phase = 0
	cleared_peg_set.clear()
	scored_polygon.clear()
	scored_enclosed.clear()
	scored_acute_angles.clear()
	animation_finished.emit()
