extends RefCounted
## Builds the organic 1,418 x 2,836 m tabletop metropolis around the preserved central
## twelve lots, following the v3 blueprint:
##
##   river    a Y-shaped curve cutting through the city, with three road bridges
##   roads    two long curved arterials plus per-district local street grids; the old
##            uniform 36 m checkerboard is gone
##   cbd      a compact skyscraper cluster rotated 24 degrees, butting into the
##            north-south street grids of the outer wards
##   green    an organic river park belt, a lake park, a south-east green corner and
##            pocket parks inside the ordinary blocks
##   civic    one circular stadium and one large white convention centre
##
## Every destructible kit building is still a `damageable.gd` node batched by
## `scenes/district_batches.gd`; ground paint, water, roads and bridges are merged into a
## handful of map-wide meshes so the whole city costs a few draw calls beyond the
## buildings. The land stays a clean rectangle: the +Z edge is the pinned tabletop edge and
## every metre added by the expansion grows toward -Z.

const DAMAGEABLE_SCRIPT := preload("res://scenes/damageable.gd")
const CityNightLights := preload("res://scenes/city_night_lights.gd")

const KENNEY_ROOT := "res://assets/kenney/"
const SEED := 20261130

# ---------------------------------------------------------------------------
# Blueprint mapping: SVG (110..370, 46..566) = the 1,418 x 2,836 m land.
# ---------------------------------------------------------------------------
const BP_SCALE := 1418.0 / 260.0
const BP_ORIGIN := Vector2(240.0, 306.0)
const LAND_CENTER_Z := -709.0
const LAND_HALF_X := 709.0
const LAND_NORTH := -2127.0
const LAND_SOUTH := 709.0
const PLAY_EDGE_X := 704.0
const PLAY_EDGE_NORTH := -2122.0
const PLAY_EDGE_SOUTH := 704.0

# ---------------------------------------------------------------------------
# Skeleton geometry (all in world metres; blueprint-derived where applicable)
# ---------------------------------------------------------------------------
const RIVER_MAIN_HALF := 62.0
const RIVER_BRANCH_HALF := 40.0
const RIVER_STONE := 5.0
const GREEN_BELT := 82.0
const ARTERIAL_HALF := 15.0
const ARTERIAL_BRIDGE_HALF := 17.5
const LOCAL_HALF := 8.0
const LOCAL_BRIDGE_HALF := 10.0
const CBD_CENTER := Vector2(121.0, -36.5)
const CBD_HALF := Vector2(398.0, 431.0)
const CBD_ROT := -0.4188790204786391 # -24 degrees in the (x, z) plane
const CORE_POCKET := Rect2(-48.0, -48.0, 96.0, 96.0)
const STADIUM_CENTER := Vector2(-414.5, -392.7)
const STADIUM_PLAZA := 150.0
const STADIUM_RADIUS := 121.0
const CONVENTION_CENTER := Vector2(474.0, -1227.0)
const CONVENTION_YAW := -0.1126
const CONVENTION_HALF := Vector2(142.0, 74.0)
const LAKE_CENTER := Vector2(-480.0, -1854.0)
const LAKE_RX := 185.0
const LAKE_RZ := 120.0

# ---------------------------------------------------------------------------
# Kenney kit catalogs (no port hardware: commercial blocks, houses and the civic kit)
# ---------------------------------------------------------------------------
const CBD_TOWERS: PackedStringArray = [
	"commercial/building-skyscraper-a",
	"commercial/building-skyscraper-b",
	"commercial/building-skyscraper-c",
	"commercial/building-skyscraper-d",
	"commercial/building-skyscraper-e",
]
const CBD_PODIUMS: PackedStringArray = [
	"commercial/building-l", "commercial/building-m", "commercial/building-n",
]
const CAMPUS_BLOCKS: PackedStringArray = [
	"commercial/building-a", "commercial/building-b", "commercial/building-c",
	"commercial/building-d", "commercial/building-g", "commercial/building-h",
	"commercial/building-i", "commercial/building-m", "commercial/building-n",
]
const MIXED_BLOCKS: PackedStringArray = [
	"commercial/building-a", "commercial/building-b", "commercial/building-c",
	"commercial/building-d", "commercial/building-e", "commercial/building-f",
	"commercial/building-g", "commercial/building-h", "commercial/building-i",
	"commercial/building-l", "commercial/building-m",
]
const HOUSES: PackedStringArray = [
	"suburban/building-type-a", "suburban/building-type-b", "suburban/building-type-c",
	"suburban/building-type-d", "suburban/building-type-e", "suburban/building-type-f",
	"suburban/building-type-g", "suburban/building-type-h", "suburban/building-type-i",
	"suburban/building-type-j",
]
const PARK_TREES: PackedStringArray = ["suburban/tree-large", "suburban/tree-small"]
const STREET_LIGHTS: PackedStringArray = ["roads/light-curved", "roads/light-square"]
const PARKED_CARS: PackedStringArray = [
	"car/sedan", "car/suv", "car/taxi", "car/van", "car/delivery",
	"car/truck", "car/police", "car/firetruck", "car/ambulance",
]

const KIT_SCALE_TREE := 11.0
const KIT_SCALE_LIGHT := 12.0
const KIT_SCALE_PLANTER := 12.0
const KIT_SCALE_CAR := 1.25

const RUIN_COLORS: Array[Color] = [
	Color("#b9b4a9"), Color("#c6c0b3"), Color("#aab4bc"),
	Color("#d0c7b6"), Color("#b7a78f"), Color("#9fa9b1"),
]

# ---------------------------------------------------------------------------
# Per-zone block fill recipes
# ---------------------------------------------------------------------------
const RESIDENTIAL_COLS := 4
const RESIDENTIAL_ROWS := 4
const RESIDENTIAL_GAP := 2.0
const CAMPUS_COLS := 4
const CAMPUS_ROWS := 4
const CAMPUS_GAP := 4.0
const MIXED_COLS := 3
const MIXED_ROWS := 4
const MIXED_GAP := 4.2
const CBD_COLS := 2
const CBD_ROWS := 2
const CBD_GAP := 5.0

const OCC_CELL := 16.0
## Scenery props stream in chunks of this size (district.gd keeps the chunk table).
const RENDER_CHUNK_SIZE := 108.0

static var _mats: Dictionary = {}
static var _kit_scenes: Dictionary = {}
static var _kit_aabbs: Dictionary = {}
static var _surface_grain: NoiseTexture2D
static var _zones_cache: Dictionary = {}
static var _river_main_cache := PackedVector2Array()
static var _river_branch_cache := PackedVector2Array()
static var _arterial_east_cache := PackedVector2Array()
static var _arterial_west_cache := PackedVector2Array()
static var _occupied: Dictionary = {}
static var _next_id := 1
static var _spawn_points := PackedVector3Array()


static func populate(district: Node3D, micro_ground: bool, half_width: float,
		south_edge: float, north_edge: float) -> PackedVector3Array:
	_ensure_materials()
	_occupied.clear()
	_spawn_points = PackedVector3Array()
	_next_id = 1

	var roads_node: Node3D = district.get_node("Roads")
	var targets_node: Node3D = district.get_node("Targets")
	for child in roads_node.get_children():
		roads_node.remove_child(child)
		child.queue_free()

	var scenery := Node3D.new()
	scenery.name = "Scenery"
	district.add_child(scenery)
	var batches := Node3D.new()
	batches.name = "Batches"
	district.add_child(batches)

	var rng := RandomNumberGenerator.new()
	rng.seed = SEED

	# Reserve the preserved core lots and their twelve historic buildings before any new
	# massing is placed, so the old town pocket keeps its open square.
	for existing: Node3D in targets_node.get_children():
		if existing.get("kind") == "building":
			_reserve_existing(existing)

	var groups: Dictionary = {}
	var trees: Array[Transform3D] = []
	var tree_scales: Array[float] = []
	var lamps: Array[Transform3D] = []
	var cars: Dictionary[String, Array] = {}

	_paint_ground(groups)
	_paint_water(groups)
	var arterial_east := _arterial_east()
	var arterial_west := _arterial_west()
	_build_arterials(groups, arterial_east, arterial_west, lamps, cars)
	_build_bridges(groups, cars)
	_build_districts(groups, targets_node, scenery, rng, trees, tree_scales, lamps, cars)
	_build_landmark_pads(groups)
	_build_landmarks(targets_node, scenery)
	_build_sandbox_frame(district, half_width, south_edge, north_edge)
	_build_green_scatter(rng, trees, tree_scales)
	_flush_groups(batches, groups, micro_ground)

	_build_tree_multimesh(batches, trees, tree_scales)
	_build_lamp_multimesh(batches, lamps)
	_build_car_multimesh(batches, cars)
	return _spawn_points


# ---------------------------------------------------------------------------
# Blueprint helpers
# ---------------------------------------------------------------------------

## Maps an SVG blueprint point (110..370, 46..566) onto the world land rectangle.
static func bp(sx: float, sy: float) -> Vector2:
	return Vector2((sx - BP_ORIGIN.x) * BP_SCALE, LAND_CENTER_Z + (sy - BP_ORIGIN.y) * BP_SCALE)


static func _rot2(p: Vector2, angle: float) -> Vector2:
	var c := cos(angle)
	var s := sin(angle)
	return Vector2(p.x * c - p.y * s, p.x * s + p.y * c)


## Node yaw for a (x, z) plane rotation: the node's +X axis has to follow the local X.
static func _yaw_of(angle: float) -> float:
	return -angle


static func _v2(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


static func _inside_land(p: Vector2, margin: float) -> bool:
	return p.x > -LAND_HALF_X + margin and p.x < LAND_HALF_X - margin \
			and p.y > LAND_NORTH + margin and p.y < LAND_SOUTH - margin


static func _inside_play(p: Vector2) -> bool:
	return absf(p.x) < PLAY_EDGE_X and p.y < PLAY_EDGE_SOUTH and p.y > PLAY_EDGE_NORTH


static func _poly_contains(poly: PackedVector2Array, p: Vector2) -> bool:
	return Geometry2D.is_point_in_polygon(p, poly)


## Blueprint zone polygons, already mapped to world metres.
static func zones() -> Dictionary:
	if not _zones_cache.is_empty():
		return _zones_cache
	var z := {}
	z["nw"] = PackedVector2Array([
		bp(110, 46), bp(270, 46), bp(245, 210), bp(110, 235),
	])
	z["ne"] = PackedVector2Array([
		bp(270, 46), bp(370, 46), bp(370, 220), bp(245, 210),
	])
	z["sw"] = PackedVector2Array([
		bp(110, 295), bp(215, 315), bp(205, 566), bp(110, 566),
	])
	z["se_green"] = PackedVector2Array([
		bp(295, 510), bp(332, 490), bp(370, 500), bp(370, 566), bp(285, 566),
	])
	z["convention"] = PackedVector2Array([
		bp(304, 186), bp(356, 192), bp(350, 236), bp(298, 230),
	])
	_zones_cache = z
	return z


## True while a point sits inside the rotated CBD rectangle.
static func in_cbd(p: Vector2) -> bool:
	var local := _rot2(p - CBD_CENTER, -CBD_ROT)
	return absf(local.x) <= CBD_HALF.x and absf(local.y) <= CBD_HALF.y


static func _in_stadium(p: Vector2, margin: float) -> bool:
	return p.distance_to(STADIUM_CENTER) <= STADIUM_PLAZA + margin


static func _in_convention(p: Vector2, margin: float) -> bool:
	var local := _rot2(p - CONVENTION_CENTER, -0.1126)
	return absf(local.x) <= CONVENTION_HALF.x + margin and absf(local.y) <= CONVENTION_HALF.y + margin


static func _in_lake(p: Vector2, margin: float) -> bool:
	var d := (p - LAKE_CENTER) / Vector2(LAKE_RX + margin, LAKE_RZ + margin)
	return d.length_squared() <= 1.0


## Distance to a polyline centre line.
static func _polyline_distance(p: Vector2, pts: PackedVector2Array) -> float:
	var best := INF
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var length_sq := ab.length_squared()
		var t := 0.0
		if length_sq > 0.000001:
			t = clampf((p - a).dot(ab) / length_sq, 0.0, 1.0)
		best = minf(best, p.distance_to(a + ab * t))
	return best


# ---------------------------------------------------------------------------
# Curves
# ---------------------------------------------------------------------------

static func _append_quad(pts: PackedVector2Array, p0: Vector2, ctrl: Vector2, p1: Vector2,
		steps: int, keep_first := true) -> void:
	for i in steps + 1:
		if i == 0 and not keep_first:
			continue
		var t := float(i) / float(steps)
		var u := 1.0 - t
		pts.append(p0 * (u * u) + ctrl * (2.0 * u * t) + p1 * (t * t))


static func _sample_curve(p0: Vector2, ctrl: Vector2, p1: Vector2, steps: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	_append_quad(pts, p0, ctrl, p1, steps)
	return pts


## The main river: a lazy S-curve from the west rim to the east rim.
static func river_main() -> PackedVector2Array:
	if not _river_main_cache.is_empty():
		return _river_main_cache
	# Blueprint: M 100 255 Q 168 238 218 286 T 382 308, sampled at ~7 m.
	var pts := PackedVector2Array()
	_append_quad(pts, bp(98, 256), bp(168, 238), bp(218, 286), 22)
	_append_quad(pts, bp(218, 286), bp(268, 334), bp(384, 307), 24, false)
	_river_main_cache = _trim_to_land(pts)
	return _river_main_cache


## The northern branch of the Y, running up to the far rim.
static func river_branch() -> PackedVector2Array:
	if not _river_branch_cache.is_empty():
		return _river_branch_cache
	var pts := PackedVector2Array()
	_append_quad(pts, bp(218, 286), bp(238, 190), bp(282, 38), 30)
	_river_branch_cache = _trim_to_land(pts)
	return _river_branch_cache


static func _trim_to_land(pts: PackedVector2Array) -> PackedVector2Array:
	var kept := PackedVector2Array()
	for p in pts:
		if _inside_land(p, -8.0):
			kept.append(p)
	if kept.size() == pts.size():
		return pts
	return kept


## The long curving south-west to north-east arterial.
static func _arterial_east() -> PackedVector2Array:
	if not _arterial_east_cache.is_empty():
		return _arterial_east_cache
	var pts := PackedVector2Array()
	_append_quad(pts, bp(102, 478), bp(186, 420), bp(226, 322), 20)
	_append_quad(pts, bp(226, 322), bp(266, 224), bp(346, 42), 26, false)
	_arterial_east_cache = _trim_to_land(pts)
	return _arterial_east_cache


## The gently curving northern cross-town arterial.
static func _arterial_west() -> PackedVector2Array:
	if not _arterial_west_cache.is_empty():
		return _arterial_west_cache
	var pts := PackedVector2Array()
	_append_quad(pts, bp(102, 152), bp(210, 176), bp(378, 142), 30)
	_arterial_west_cache = _trim_to_land(pts)
	return _arterial_west_cache


static func _in_river(p: Vector2) -> bool:
	return _polyline_distance(p, river_main()) <= RIVER_MAIN_HALF + 1.0 \
			or _polyline_distance(p, river_branch()) <= RIVER_BRANCH_HALF + 1.0


static func _near_river(p: Vector2, margin: float) -> bool:
	return _polyline_distance(p, river_main()) <= RIVER_MAIN_HALF + margin \
			or _polyline_distance(p, river_branch()) <= RIVER_BRANCH_HALF + margin


static func _near_arterial(p: Vector2) -> bool:
	return _polyline_distance(p, _arterial_east()) <= ARTERIAL_HALF + 1.0 \
			or _polyline_distance(p, _arterial_west()) <= ARTERIAL_HALF + 1.0


# ---------------------------------------------------------------------------
# Surface groups: every flat painted layer becomes one map-wide mesh
# ---------------------------------------------------------------------------

static func _group(groups: Dictionary, key: String) -> Dictionary:
	var found: Dictionary = groups.get(key, {})
	if found.is_empty():
		found = {"v": PackedVector3Array(), "n": PackedVector3Array(), "i": PackedInt32Array()}
		groups[key] = found
	return found


static func _tri(groups: Dictionary, key: String, a: Vector2, b: Vector2, c: Vector2, y: float) -> void:
	var g := _group(groups, key)
	var base: int = g["v"].size()
	g["v"].append(_v2(a, y))
	g["v"].append(_v2(b, y))
	g["v"].append(_v2(c, y))
	g["n"].append(Vector3.UP)
	g["n"].append(Vector3.UP)
	g["n"].append(Vector3.UP)
	g["i"].append(base)
	g["i"].append(base + 1)
	g["i"].append(base + 2)


static func _quad(groups: Dictionary, key: String, a: Vector2, b: Vector2, c: Vector2, d: Vector2,
		y: float) -> void:
	_tri(groups, key, a, b, c, y)
	_tri(groups, key, a, c, d, y)


static func _rect(groups: Dictionary, key: String, center: Vector2, size: Vector2, angle: float,
		y: float) -> void:
	var h := size * 0.5
	var corners := [
		_rot2(Vector2(-h.x, -h.y), angle) + center,
		_rot2(Vector2(h.x, -h.y), angle) + center,
		_rot2(Vector2(h.x, h.y), angle) + center,
		_rot2(Vector2(-h.x, h.y), angle) + center,
	]
	_quad(groups, key, corners[0], corners[1], corners[2], corners[3], y)


static func _poly_pad(groups: Dictionary, key: String, poly: PackedVector2Array, y: float) -> void:
	var indices := Geometry2D.triangulate_polygon(poly)
	if indices.is_empty():
		return
	for i in range(0, indices.size(), 3):
		var a := poly[indices[i]]
		var b := poly[indices[i + 1]]
		var c := poly[indices[i + 2]]
		_tri(groups, key, a, b, c, y)


static func _disc_poly(center: Vector2, radius: float, segments: int = 28) -> PackedVector2Array:
	var poly := PackedVector2Array()
	for i in segments:
		var a := TAU * float(i) / float(segments)
		poly.append(center + Vector2(cos(a), sin(a)) * radius)
	return poly


static func _ellipse_poly(center: Vector2, rx: float, rz: float, segments: int = 36) -> PackedVector2Array:
	var poly := PackedVector2Array()
	for i in segments:
		var a := TAU * float(i) / float(segments)
		poly.append(center + Vector2(cos(a) * rx, sin(a) * rz))
	return poly


## Mitered ribbon along a polyline, with an optional segment mask.
static func _ribbon(groups: Dictionary, key: String, pts: PackedVector2Array, half: float,
		y: float, mask: Callable = Callable()) -> void:
	if pts.size() < 2:
		return
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for i in pts.size():
		var prev_t: Vector2
		var next_t: Vector2
		if i == 0:
			prev_t = (pts[1] - pts[0]).normalized()
		else:
			prev_t = (pts[i] - pts[i - 1]).normalized()
		if i == pts.size() - 1:
			next_t = prev_t
		else:
			next_t = (pts[i + 1] - pts[i]).normalized()
		var tangent := (prev_t + next_t).normalized()
		if tangent.length_squared() < 0.000001:
			tangent = prev_t
		var normal := Vector2(-tangent.y, tangent.x)
		var join := normal.dot(Vector2(-prev_t.y, prev_t.x))
		var miter := 1.0 / maxf(0.4, join)
		miter = minf(miter, 2.0)
		left.append(pts[i] + normal * half * miter)
		right.append(pts[i] - normal * half * miter)
	for i in range(pts.size() - 1):
		if mask.is_valid():
			var mid := (pts[i] + pts[i + 1]) * 0.5
			if not bool(mask.call(mid)):
				continue
		_quad(groups, key, left[i], left[i + 1], right[i + 1], right[i], y)


# ---------------------------------------------------------------------------
# Ground paint and water
# ---------------------------------------------------------------------------

static func _paint_ground(groups: Dictionary) -> void:
	var z := zones()
	# One soft base sheet keeps every square metre of the tray on the same calm tone.
	_rect(groups, "urban", Vector2(0.0, LAND_CENTER_Z),
			Vector2(LAND_HALF_X * 2.0, LAND_SOUTH - LAND_NORTH), 0.0, -0.062)
	_poly_pad(groups, "residential", z["nw"], -0.054)
	_poly_pad(groups, "campus", z["ne"], -0.054)
	_poly_pad(groups, "mixed", z["sw"], -0.054)
	_rect(groups, "cbd", CBD_CENTER, CBD_HALF * 2.0, CBD_ROT, -0.052)
	# South-east corner green.
	_poly_pad(groups, "grass", z["se_green"], -0.046)
	# River park belt follows both river arms.
	_ribbon(groups, "grass", river_main(), RIVER_MAIN_HALF + GREEN_BELT, -0.045)
	_ribbon(groups, "grass", river_branch(), RIVER_BRANCH_HALF + GREEN_BELT, -0.045)
	# The north-west lake park is an organic oval, not another rectangular block.
	_poly_pad(groups, "grass", _ellipse_poly(LAKE_CENTER, LAKE_RX, LAKE_RZ), -0.044)
	# Stone shoreline strip under the water.
	_ribbon(groups, "shore", river_main(), RIVER_MAIN_HALF + RIVER_STONE, -0.036)
	_ribbon(groups, "shore", river_branch(), RIVER_BRANCH_HALF + RIVER_STONE, -0.036)


static func _paint_water(groups: Dictionary) -> void:
	_ribbon(groups, "water", river_main(), RIVER_MAIN_HALF, -0.019)
	_ribbon(groups, "water", river_branch(), RIVER_BRANCH_HALF, -0.019)
	_poly_pad(groups, "water", _ellipse_poly(LAKE_CENTER, LAKE_RX * 0.58, LAKE_RZ * 0.54), -0.017)


# ---------------------------------------------------------------------------
# Road skeleton
# ---------------------------------------------------------------------------

## Spawn points stay clear of the boundary walls even when a road runs along the rim.
static func _add_spawn(p: Vector2) -> void:
	if absf(p.x) > 696.0 or p.y > 696.0 or p.y < -2114.0:
		return
	_spawn_points.append(Vector3(p.x, 0.02, p.y))


static func _road_segment(groups: Dictionary, key: String, a: Vector2, b: Vector2, half: float,
		y: float) -> void:
	var d := (b - a).normalized()
	if d.length_squared() < 0.000001:
		return
	var n := Vector2(-d.y, d.x) * half
	_quad(groups, key, a + n, b + n, b - n, a - n, y)


## Paints one road polyline, turning river crossings into bridges and adding centre dashes.
static func _paint_road_polyline(groups: Dictionary, pts: PackedVector2Array, half: float,
		with_dashes: bool) -> void:
	var dash_clock := 0.0
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var mid := (a + b) * 0.5
		if not _inside_land(mid, 2.0):
			continue
		if _in_river(mid):
			_road_segment(groups, "bridge", a, b, half + 2.5, 0.0055)
			# Bridge parapets.
			var d := (b - a).normalized()
			var n := Vector2(-d.y, d.x)
			for side: float in [-1.0, 1.0]:
				var off := n * (half + 3.4) * side
				_road_segment(groups, "bridge_rail", a + off, b + off, 1.6, 0.0065)
			continue
		_road_segment(groups, "asphalt", a, b, half, 0.005)
		_add_spawn(mid)
		if with_dashes:
			dash_clock += a.distance_to(b)
			if dash_clock >= 16.0:
				dash_clock = 0.0
				var tangent := (b - a).normalized()
				var normal := Vector2(-tangent.y, tangent.x)
				_quad(groups, "marking", mid - tangent * 2.6 + normal * 0.45,
						mid + tangent * 2.6 + normal * 0.45,
						mid + tangent * 2.6 - normal * 0.45,
						mid - tangent * 2.6 - normal * 0.45, 0.007)


static func _build_arterials(groups: Dictionary, east: PackedVector2Array,
		west: PackedVector2Array, lamps: Array[Transform3D],
		cars: Dictionary[String, Array]) -> void:
	_paint_road_polyline(groups, east, ARTERIAL_HALF, true)
	_paint_road_polyline(groups, west, ARTERIAL_HALF, true)
	for pair: Array in [[east, 9], [west, 13]]:
		var pts: PackedVector2Array = pair[0]
		var stride: int = pair[1]
		for i in range(6, pts.size() - 6, stride):
			var p := pts[i]
			if not _inside_land(p, 24.0) or _in_river(p):
				continue
			var tangent := (pts[i + 1] - pts[i - 1]).normalized()
			var normal := Vector2(-tangent.y, tangent.x)
			var yaw := _yaw_of(atan2(tangent.y, tangent.x))
			for side: float in [-1.0, 1.0]:
				var at := p + normal * (ARTERIAL_HALF + 9.0) * side
				if not _inside_land(at, 8.0) or _in_river(at):
					continue
				lamps.append(Transform3D(Basis(Vector3.UP, yaw + PI * 0.5 * side),
						Vector3(at.x, 0.0, at.y)))
			if posmod(i, stride * 3) == 0 and _inside_land(p, 30.0):
				var model: String = PARKED_CARS[posmod(i * 7 + int(p.x), PARKED_CARS.size())]
				var lane := p + normal * (ARTERIAL_HALF - 4.0)
				var group: Array = cars.get_or_add(model, [])
				var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(lane.x, 0.03, lane.y))
				pose.basis = pose.basis.scaled(Vector3.ONE * KIT_SCALE_CAR)
				group.append(pose)


## A short local street crossing the main river on the second blueprint bridge.
static func _build_bridges(groups: Dictionary, cars: Dictionary[String, Array]) -> void:
	var a := bp(286, 286)
	var b := bp(314, 330)
	var d := (b - a).normalized()
	var pts := PackedVector2Array()
	for i in range(-32, 33):
		pts.append(a + d * (float(i) * 9.0))
	_paint_road_polyline(groups, pts, LOCAL_HALF, false)
	# Stone abutments at both ends of the local crossing.
	for point: Vector2 in [a, b]:
		_rect(groups, "shore", point, Vector2(34.0, 26.0), _yaw_of(atan2(d.y, d.x)), 0.008)


# ---------------------------------------------------------------------------
# Districts: north-south street grids plus the rotated CBD
# ---------------------------------------------------------------------------

static func _build_districts(groups: Dictionary, targets: Node3D, scenery: Node3D,
		rng: RandomNumberGenerator, trees: Array[Transform3D], tree_scales: Array[float],
		lamps: Array[Transform3D], cars: Dictionary[String, Array]) -> void:
	var z := zones()
	# Each district owns an axis-aligned grid; the CBD owns the rotated one.
	# origin = the north-west corner of the first block cell.
	_axis_district(groups, targets, scenery, rng, "residential", Vector2(-709.0, -2127.0),
			z["nw"], 86.0, 14.0, trees, tree_scales, lamps, cars)
	_axis_district(groups, targets, scenery, rng, "campus", Vector2(-709.0, -2127.0),
			z["ne"], 96.0, 16.0, trees, tree_scales, lamps, cars)
	_axis_district(groups, targets, scenery, rng, "mixed", Vector2(-709.0, -2127.0),
			z["sw"], 92.0, 16.0, trees, tree_scales, lamps, cars)
	_cbd_district(groups, targets, scenery, rng, trees, tree_scales, lamps, cars)
	# The stadium sits in a green ring; its white apron is painted with the other landmarks.
	_poly_pad(groups, "grass", _disc_poly(STADIUM_CENTER, STADIUM_PLAZA + 26.0), -0.05)


## A north-south local street grid clipped to one blueprint polygon.
static func _axis_district(groups: Dictionary, targets: Node3D, scenery: Node3D,
		rng: RandomNumberGenerator, zone: String, origin: Vector2, poly: PackedVector2Array,
		pitch: float, street: float, trees: Array[Transform3D],
		tree_scales: Array[float], lamps: Array[Transform3D], cars: Dictionary[String, Array]) -> void:
	var district_mask := func(p: Vector2) -> bool:
		return _poly_contains(poly, p) and not in_cbd(p)
	var cols := int(ceil((LAND_HALF_X * 2.0) / pitch))
	var rows := int(ceil((LAND_SOUTH - LAND_NORTH) / pitch))
	# Street lines first, so buildings can never sit on top of one.
	for i in cols + 1:
		var x := origin.x + float(i) * pitch
		var start := Vector2(x, origin.y - pitch * 0.5)
		_walk_street(groups, "asphalt", start, Vector2.DOWN, float(rows + 1) * pitch,
				street * 0.5, district_mask, lamps, cars, rng)
	for j in rows + 1:
		var y := origin.y + float(j) * pitch
		var start := Vector2(origin.x - pitch * 0.5, y)
		_walk_street(groups, "asphalt", start, Vector2.RIGHT, float(cols + 1) * pitch,
				street * 0.5, district_mask, lamps, cars, rng)
	for j in rows:
		for i in cols:
			var center := origin + Vector2((float(i) + 0.5) * pitch, (float(j) + 0.5) * pitch)
			if not _poly_contains(poly, center) or in_cbd(center):
				continue
			if not _block_allowed(center, pitch * 0.5, zone):
				continue
			if _pocket_park(groups, center, i, j, zone, scenery, rng, trees, tree_scales):
				continue
			_fill_block(targets, zone, center, pitch - street, 0.0, rng)


## The compact 24-degree CBD: four towers per block, butting into the outer grids.
static func _cbd_district(groups: Dictionary, targets: Node3D, scenery: Node3D,
		rng: RandomNumberGenerator, trees: Array[Transform3D], tree_scales: Array[float],
		lamps: Array[Transform3D], cars: Dictionary[String, Array]) -> void:
	var pitch := 96.0
	var street := 16.0
	var cols := int((CBD_HALF.x * 2.0) / pitch) + 1
	var rows := int((CBD_HALF.y * 2.0) / pitch) + 1
	var origin := CBD_CENTER - _rot2(Vector2(CBD_HALF.x, CBD_HALF.y), CBD_ROT)
	var basis_x := _rot2(Vector2.RIGHT, CBD_ROT)
	var basis_z := _rot2(Vector2.DOWN, CBD_ROT)
	var cbd_mask := func(p: Vector2) -> bool:
		return in_cbd(p) and _inside_land(p, 4.0)
	for i in cols + 1:
		var start := origin + basis_x * (float(i) * pitch - pitch * 0.5)
		_walk_street(groups, "asphalt", start, basis_z, float(rows + 1) * pitch,
				street * 0.5, cbd_mask, lamps, cars, rng)
	for j in rows + 1:
		var start := origin + basis_z * (float(j) * pitch - pitch * 0.5)
		_walk_street(groups, "asphalt", start, basis_x, float(cols + 1) * pitch,
				street * 0.5, cbd_mask, lamps, cars, rng)
	for j in rows:
		for i in cols:
			var center := origin + basis_x * ((float(i) + 0.5) * pitch) \
					+ basis_z * ((float(j) + 0.5) * pitch)
			if not in_cbd(center) or not _inside_land(center, 10.0):
				continue
			if not _block_allowed(center, pitch * 0.5, "cbd"):
				continue
			if _pocket_park(groups, center, i, j, "cbd", scenery, rng, trees, tree_scales):
				continue
			_fill_block(targets, "cbd", center, pitch - street, CBD_ROT, rng)


## Walks one street line and paints the runs that stay inside the district.
static func _walk_street(groups: Dictionary, key: String, start: Vector2, dir: Vector2,
		length: float, half: float, mask: Callable, lamps: Array[Transform3D],
		cars: Dictionary[String, Array], rng: RandomNumberGenerator) -> void:
	var step := 8.0
	var run := PackedVector2Array()
	var travelled := 0.0
	while travelled <= length + 0.001:
		var p := start + dir * travelled
		var ok: bool = _inside_land(p, 3.0) and not _in_river(p) \
				and not _in_stadium(p, 10.0) and not _in_convention(p, 8.0) \
				and not _in_lake(p, 8.0) and not CORE_POCKET.grow(8.0).has_point(p) \
				and not _poly_contains(zones()["se_green"], p) \
				and bool(mask.call(p))
		if ok:
			run.append(p)
		else:
			_flush_street_run(groups, key, run, half, lamps, cars, rng)
			run = PackedVector2Array()
		travelled += step
	_flush_street_run(groups, key, run, half, lamps, cars, rng)


static func _flush_street_run(groups: Dictionary, key: String, run: PackedVector2Array,
		half: float, lamps: Array[Transform3D], cars: Dictionary[String, Array],
		rng: RandomNumberGenerator) -> void:
	if run.size() < 2:
		return
	_ribbon(groups, key, run, half, 0.004 if key == "asphalt" else 0.0045)
	for i in range(0, run.size(), 3):
		_add_spawn(run[i])
	if run.size() >= 9 and rng.randf() < 0.42:
		var at := run[run.size() / 2]
		var dir := (run[run.size() - 1] - run[0]).normalized()
		var normal := Vector2(-dir.y, dir.x)
		var yaw := _yaw_of(atan2(dir.y, dir.x))
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var lamp_at := at + normal * (half + 3.2) * side
		if _inside_land(lamp_at, 5.0):
			lamps.append(Transform3D(Basis(Vector3.UP, yaw + PI * 0.5 * side),
					Vector3(lamp_at.x, 0.0, lamp_at.y)))
	if run.size() >= 11 and rng.randf() < 0.16:
		var at := run[run.size() / 3]
		var dir := (run[run.size() - 1] - run[0]).normalized()
		var normal := Vector2(-dir.y, dir.x)
		var yaw := _yaw_of(atan2(dir.y, dir.x))
		var model: String = PARKED_CARS[posmod(int(at.x + at.y * 3.0), PARKED_CARS.size())]
		var lane := at + normal * (half - 2.0) * (1.0 if (run[0].x + run[0].y) > 0.0 else -1.0)
		var group: Array = cars.get_or_add(model, [])
		var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(lane.x, 0.03, lane.y))
		pose.basis = pose.basis.scaled(Vector3.ONE * KIT_SCALE_CAR)
		group.append(pose)


## True when a block may receive buildings.
static func _block_allowed(center: Vector2, radius: float, zone: String) -> bool:
	if not _inside_land(center, 18.0):
		return false
	if CORE_POCKET.has_point(center) or CORE_POCKET.grow(10.0).has_point(center):
		return false
	# Only blocks whose lots could actually reach the river park belt are dropped; the
	# belt itself is painted above the base sheets, so a block centre just outside it is
	# still fine.
	if _near_river(center, GREEN_BELT + radius * 0.6 + 4.0):
		return false
	if _in_stadium(center, 24.0) or _in_convention(center, 18.0) or _in_lake(center, 12.0):
		return false
	var z := zones()
	if _poly_contains(z["se_green"], center):
		return false
	if zone != "cbd" and in_cbd(center):
		return false
	if zone == "cbd" and not in_cbd(center):
		return false
	return true


## Every ninth block becomes a small irregular pocket park instead of more massing.
static func _pocket_park(groups: Dictionary, center: Vector2, i: int, j: int, zone: String,
		scenery: Node3D, rng: RandomNumberGenerator, trees: Array[Transform3D],
		tree_scales: Array[float]) -> bool:
	var hash := posmod(i * 7 + j * 11 + zone.hash(), 9)
	if hash != 0:
		return false
	var radius := 24.0 + rng.randf_range(0.0, 8.0)
	if _near_arterial(center) or not _inside_land(center, radius + 6.0):
		return false
	# Two overlapping organic lobes read as a designed pocket, not a perfect disc.
	_poly_pad(groups, "grass", _disc_poly(center, radius), -0.038)
	_poly_pad(groups, "grass", _disc_poly(center + Vector2(radius * 0.55, -radius * 0.35),
			radius * 0.62), -0.038)
	_rect(groups, "plaza", center, Vector2(radius * 0.9, 4.0), rng.randf_range(0.0, TAU), -0.032)
	for k in 8:
		var angle := TAU * float(k) / 6.0 + rng.randf_range(-0.3, 0.3)
		var at := center + Vector2(cos(angle), sin(angle)) * radius * rng.randf_range(0.45, 0.85)
		trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)),
				Vector3(at.x, 0.02, at.y)))
		tree_scales.append(rng.randf_range(0.75, 1.15))
	# A bench keeps a little individual scenery in the district.
	var bench := _make_box(Vector3(4.2, 0.9, 1.2), Vector3(center.x, 0.45, center.y - radius * 0.4),
			_mats["concrete_warm"], false)
	scenery.add_child(bench)
	return true


## Fills one block with a tightly packed lot grid.
static func _fill_block(targets: Node3D, zone: String, center: Vector2, usable: float,
		rot: float, rng: RandomNumberGenerator) -> void:
	var cols := RESIDENTIAL_COLS
	var rows := RESIDENTIAL_ROWS
	var gap := RESIDENTIAL_GAP
	var kits: PackedStringArray = HOUSES
	var min_h := 10.0
	var max_h := 22.0
	match zone:
		"campus":
			cols = CAMPUS_COLS
			rows = CAMPUS_ROWS
			gap = CAMPUS_GAP
			kits = CAMPUS_BLOCKS
			min_h = 16.0
			max_h = 38.0
		"mixed":
			cols = MIXED_COLS
			rows = MIXED_ROWS
			gap = MIXED_GAP
			kits = MIXED_BLOCKS
			min_h = 22.0
			max_h = 64.0
		"cbd":
			cols = CBD_COLS
			rows = CBD_ROWS
			gap = CBD_GAP
			kits = CBD_TOWERS
			min_h = 90.0
			max_h = 210.0
	var cell := usable / float(cols)
	var cell_z := usable / float(rows)
	var basis_x := _rot2(Vector2.RIGHT, rot)
	var basis_z := _rot2(Vector2.DOWN, rot)
	for r in rows:
		for c in cols:
			var local := Vector2((float(c) + 0.5 - float(cols) * 0.5) * cell,
					(float(r) + 0.5 - float(rows) * 0.5) * cell_z)
			var at := center + _rot2(local, rot) + Vector2(rng.randf_range(-1.2, 1.2),
					rng.randf_range(-1.2, 1.2))
			if _near_arterial(at):
				continue
			if not _inside_land(at, 10.0):
				continue
			if CORE_POCKET.grow(6.0).has_point(at):
				continue
			if _in_stadium(at, 6.0) or _in_convention(at, 6.0) or _in_lake(at, 4.0):
				continue
			if _poly_contains(zones()["se_green"], at):
				continue
			if zone != "cbd" and in_cbd(at):
				continue
			var width := minf(cell, cell_z) - gap
			if zone == "cbd":
				width = cell - gap
			var height := rng.randf_range(min_h, max_h)
			if zone == "cbd":
				# Tallest towers near the middle of the cluster, shorter toward the seams.
				var radial := at.distance_to(CBD_CENTER) / maxf(CBD_HALF.x, CBD_HALF.y)
				height = lerpf(210.0, 95.0, clampf(radial * 1.4, 0.0, 1.0))
				height *= rng.randf_range(0.82, 1.12)
			var spec: String = kits[posmod(rng.randi(), kits.size())]
			if zone == "cbd" and rng.randf() < 0.28:
				spec = CBD_PODIUMS[posmod(rng.randi(), CBD_PODIUMS.size())]
				height = rng.randf_range(18.0, 40.0)
			var yaw := _yaw_of(rot) + (PI * 0.5 * float(rng.randi_range(0, 3)) if rng.randf() < 0.35 else 0.0)
			var style := zone
			var ruin: Color = RUIN_COLORS[posmod(int(at.x * 0.137 + at.y * 0.271), RUIN_COLORS.size())]
			_place_building(targets, at, yaw, spec, width, height, style, ruin)


## Spawns one kit building fitted to a target width/height and reserves its footprint.
static func _place_building(targets: Node3D, at: Vector2, yaw: float, spec: String,
		width: float, height: float, style: String, ruin: Color) -> Node3D:
	var raw := _kit_aabb(spec)
	var widest := maxf(raw.size.x, raw.size.z)
	if widest < 0.0001:
		return null
	var magnification := width / widest
	var half := Vector2(raw.size.x, raw.size.z) * magnification * 0.5
	if not _occ_test(at, half, yaw):
		return null
	var node := _spawn_kit_building(targets, "City_%04d" % _next_id,
			Vector3(at.x, 0.02, at.y), yaw, Vector3(100000.0, height, 100000.0),
			spec, magnification, style, ruin)
	_next_id += 1
	if node == null:
		return null
	var real: Vector3 = node.footprint
	_occ_reserve(at, Vector2(real.x, real.z) * 0.5, yaw)
	return node


static func _rotated_bounds(at: Vector2, size: Vector3, yaw: float) -> Rect2:
	var c := absf(cos(yaw))
	var s := absf(sin(yaw))
	var half_x := (size.x * c + size.z * s) * 0.5
	var half_z := (size.x * s + size.z * c) * 0.5
	return Rect2(at.x - half_x, at.y - half_z, half_x * 2.0, half_z * 2.0)


static func _reserve_existing(node: Node3D) -> void:
	var footprint: Vector3 = node.footprint
	var at := Vector2(node.position.x, node.position.z)
	_occ_reserve(at, Vector2(footprint.x, footprint.z) * 0.5, node.rotation.y)


static func _occ_clear() -> void:
	_occupied.clear()


## Oriented-box test: rotated CBD towers can sit 5 m apart without their conservative
## axis-aligned boxes overlapping each other.
static func _occ_test(center: Vector2, half: Vector2, yaw: float) -> bool:
	var box := _obb_bounds(center, half, yaw)
	var from_x := floori(box.position.x / OCC_CELL)
	var to_x := floori(box.end.x / OCC_CELL)
	var from_z := floori(box.position.y / OCC_CELL)
	var to_z := floori(box.end.y / OCC_CELL)
	for cx in range(from_x, to_x + 1):
		for cz in range(from_z, to_z + 1):
			var bucket: Array = _occupied.get(Vector2i(cx, cz), [])
			for other: Dictionary in bucket:
				if _obb_overlap(center, half, yaw, other["c"], other["h"], other["yaw"]):
					return false
	return true


static func _occ_reserve(center: Vector2, half: Vector2, yaw: float) -> void:
	var entry := {"c": center, "h": half, "yaw": yaw}
	var box := _obb_bounds(center, half, yaw)
	var from_x := floori(box.position.x / OCC_CELL)
	var to_x := floori(box.end.x / OCC_CELL)
	var from_z := floori(box.position.y / OCC_CELL)
	var to_z := floori(box.end.y / OCC_CELL)
	for cx in range(from_x, to_x + 1):
		for cz in range(from_z, to_z + 1):
			var bucket: Array = _occupied.get_or_add(Vector2i(cx, cz), [])
			bucket.append(entry)


static func _obb_bounds(center: Vector2, half: Vector2, yaw: float) -> Rect2:
	var ex := absf(cos(yaw)) * half.x + absf(sin(yaw)) * half.y
	var ez := absf(sin(yaw)) * half.x + absf(cos(yaw)) * half.y
	return Rect2(center - Vector2(ex, ez), Vector2(ex, ez) * 2.0)


static func _obb_overlap(ac: Vector2, ah: Vector2, ay: float,
		bc: Vector2, bh: Vector2, by: float) -> bool:
	var axes := [
		Vector2(cos(ay), -sin(ay)), Vector2(sin(ay), cos(ay)),
		Vector2(cos(by), -sin(by)), Vector2(sin(by), cos(by)),
	]
	var delta := bc - ac
	for axis: Vector2 in axes:
		var ra := absf(axis.dot(Vector2(cos(ay), -sin(ay)))) * ah.x \
				+ absf(axis.dot(Vector2(sin(ay), cos(ay)))) * ah.y
		var rb := absf(axis.dot(Vector2(cos(by), -sin(by)))) * bh.x \
				+ absf(axis.dot(Vector2(sin(by), cos(by)))) * bh.y
		if absf(axis.dot(delta)) > ra + rb:
			return false
	return true


# ---------------------------------------------------------------------------
# Civic landmarks: circular stadium and the white convention centre
# ---------------------------------------------------------------------------

static func _build_landmark_pads(groups: Dictionary) -> void:
	# The stadium apron is one big ring; the convention centre sits on its blueprint pad.
	_poly_pad(groups, "plaza", _disc_poly(STADIUM_CENTER, STADIUM_PLAZA + 8.0), -0.048)
	_poly_pad(groups, "plaza", zones()["convention"], -0.047)


static func _build_landmarks(targets: Node3D, scenery: Node3D) -> void:
	_build_stadium(targets, scenery)
	_build_convention_center(targets, scenery)


static func _build_stadium(targets: Node3D, scenery: Node3D) -> void:
	var vis := Node3D.new()
	vis.name = "IntactModel"
	vis.add_child(_make_cyl_seg(131.0, 136.0, 3.0, Vector3(0.0, 1.5, 0.0),
			_mats["concrete_light"], true, 40))
	# Open drum wall: the caps would otherwise hide the bowl from above.
	vis.add_child(_make_open_cyl(120.0, 126.0, 25.0, Vector3(0.0, 15.5, 0.0),
			_mats["concrete_light"], true, 40))
	# Sloped seating bowl from the outer rim down to the pitch.
	vis.add_child(_make_ring(70.0, 118.0, 3.2, 27.0, 48, _mats["stadium_seat"]))
	var field := _make_cyl_seg(68.0, 68.0, 0.7, Vector3(0.0, 3.05, 0.0),
			_mats["stadium_field"], false, 40)
	field.scale.z = 0.74
	vis.add_child(field)
	# White roof ring, open above the pitch.
	vis.add_child(_make_ring(92.0, 123.0, 30.5, 27.0, 48, _mats["landmark_white"]))
	for k in 12:
		var angle := TAU * float(k) / 12.0
		var rib := _make_box(Vector3(3.0, 1.2, 58.0),
				Vector3(cos(angle) * 96.0, 29.2, sin(angle) * 96.0), _mats["landmark_white"], false)
		rib.rotation.y = -angle
		vis.add_child(rib)
	for k in 4:
		var angle := TAU * (float(k) + 0.5) / 4.0
		var at := Vector3(cos(angle) * 104.0, 0.0, sin(angle) * 104.0)
		vis.add_child(_make_box(Vector3(4.5, 46.0, 4.5), at + Vector3.UP * 23.0,
				_mats["steel_light"], true))
		vis.add_child(_make_box(Vector3(13.0, 3.0, 3.0), at + Vector3.UP * 47.0,
				_mats["landmark_white"], false))
	_spawn_procedural_building(targets, "CircularStadium",
			Vector3(STADIUM_CENTER.x, 0.02, STADIUM_CENTER.y), 0.0,
			Vector3(272.0, 56.0, 272.0), vis, "stadium", Color("#b9b6ae"))
	for k in 4:
		var angle := TAU * float(k) / 4.0 + PI * 0.25
		var at := STADIUM_CENTER + Vector2(cos(angle), sin(angle)) * (STADIUM_PLAZA + 18.0)
		scenery.add_child(_make_box(Vector3(6.0, 2.0, 6.0), Vector3(at.x, 1.0, at.y),
				_mats["concrete_light"], false))


static func _build_convention_center(targets: Node3D, scenery: Node3D) -> void:
	var vis := Node3D.new()
	vis.name = "IntactModel"
	vis.add_child(_make_box(Vector3(236.0, 26.0, 124.0), Vector3(0.0, 13.0, 0.0),
			_mats["landmark_white"], true))
	# Five white barrel vaults riding the long axis.
	for k in 5:
		var barrel := _make_cyl_seg(15.0, 15.0, 238.0,
				Vector3(0.0, 26.0, -52.0 + float(k) * 26.0), _mats["landmark_white"], true, 18)
		barrel.rotation.z = PI * 0.5
		vis.add_child(barrel)
	# Glazed south front and the shaded entrance canopy.
	vis.add_child(_make_box(Vector3(228.0, 17.0, 2.4), Vector3(0.0, 12.5, 63.0),
			_mats["glass_blue"], true))
	vis.add_child(_make_box(Vector3(82.0, 2.2, 30.0), Vector3(0.0, 17.0, 80.0),
			_mats["landmark_white"], false))
	for x: float in [-34.0, -12.0, 12.0, 34.0]:
		vis.add_child(_make_box(Vector3(3.0, 17.0, 3.0), Vector3(x, 8.5, 80.0),
				_mats["steel_light"], false))
	# Roof logo ring reads as the civic crown from the air.
	vis.add_child(_make_cyl_seg(16.0, 16.0, 2.0, Vector3(0.0, 45.0, 0.0),
			_mats["steel_light"], false, 24))
	_spawn_procedural_building(targets, "ConventionCenter",
			Vector3(CONVENTION_CENTER.x, 0.02, CONVENTION_CENTER.y), CONVENTION_YAW,
			Vector3(250.0, 48.0, 152.0), vis, "expo", Color("#c7c3b9"))
	for k in 4:
		var at := CONVENTION_CENTER + _rot2(Vector2(-120.0 + float(k) * 80.0, 128.0), -CONVENTION_YAW)
		scenery.add_child(_make_box(Vector3(2.0, 24.0, 2.0), Vector3(at.x, 12.0, at.y),
				_mats["steel_light"], false))


# ---------------------------------------------------------------------------
# Green scatter: river banks, lake park, green corner, street trees
# ---------------------------------------------------------------------------

static func _build_green_scatter(rng: RandomNumberGenerator,
		trees: Array[Transform3D], tree_scales: Array[float]) -> void:
	# Both banks of both river arms.
	for pair: Array in [[river_main(), RIVER_MAIN_HALF], [river_branch(), RIVER_BRANCH_HALF]]:
		var pts: PackedVector2Array = pair[0]
		var half: float = pair[1]
		for i in range(2, pts.size() - 2):
			var tangent := (pts[i + 1] - pts[i - 1]).normalized()
			var normal := Vector2(-tangent.y, tangent.x)
			for side: float in [-1.0, 1.0]:
				for k in 3:
					var offset := half + RIVER_STONE + rng.randf_range(16.0, GREEN_BELT - 6.0)
					var at := pts[i] + normal * offset * side + tangent * rng.randf_range(-6.0, 6.0)
					if not _inside_land(at, 8.0) or _near_arterial(at):
						continue
					trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)),
							Vector3(at.x, 0.02, at.y)))
					tree_scales.append(rng.randf_range(0.72, 1.28))
	# Lake park ring and the south-east green corner.
	for k in 84:
		var angle := TAU * float(k) / 84.0 + rng.randf_range(-0.05, 0.05)
		var radius := rng.randf_range(0.42, 0.98)
		var at := LAKE_CENTER + Vector2(cos(angle) * LAKE_RX * radius, sin(angle) * LAKE_RZ * radius)
		if _in_lake(at, -24.0):
			continue
		trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)),
				Vector3(at.x, 0.02, at.y)))
		tree_scales.append(rng.randf_range(0.72, 1.2))
	var se: PackedVector2Array = zones()["se_green"]
	for k in 90:
		var at := Vector2(rng.randf_range(260.0, 700.0), rng.randf_range(320.0, 700.0))
		if not _poly_contains(se, at):
			continue
		trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)),
				Vector3(at.x, 0.02, at.y)))
		tree_scales.append(rng.randf_range(0.75, 1.25))
	# Street trees along the two arterials.
	for pts: PackedVector2Array in [_arterial_east(), _arterial_west()]:
		for i in range(4, pts.size() - 4, 3):
			var p := pts[i]
			if not _inside_land(p, 20.0) or _in_river(p):
				continue
			var tangent := (pts[i + 1] - pts[i - 1]).normalized()
			var normal := Vector2(-tangent.y, tangent.x)
			for side: float in [-1.0, 1.0]:
				var at := p + normal * (ARTERIAL_HALF + 7.0) * side
				if not _inside_land(at, 8.0) or _in_river(at):
					continue
				trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)),
						Vector3(at.x, 0.02, at.y)))
				tree_scales.append(rng.randf_range(0.68, 0.95))


# ---------------------------------------------------------------------------
# Merged surface meshes
# ---------------------------------------------------------------------------

static func _flush_groups(parent: Node3D, groups: Dictionary, micro_ground: bool) -> void:
	var grain := surface_grain_texture() if micro_ground else null
	for key: String in groups:
		var g: Dictionary = groups[key]
		var indices: PackedInt32Array = g["i"]
		if indices.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = g["v"]
		arrays[Mesh.ARRAY_NORMAL] = g["n"]
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var source: Material = _mats[key]
		var detailed := key in ["urban", "residential", "campus", "mixed", "cbd", "grass",
				"shore", "plaza", "white"]
		mesh.surface_set_material(0, CityNightLights.shadowed_surface_material(
				source, grain if (micro_ground and detailed) else null))
		var node := MeshInstance3D.new()
		node.name = "Surface_%s" % key
		node.mesh = mesh
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.set_meta(&"asset", "surface/" + key)
		parent.add_child(node)


# ---------------------------------------------------------------------------
# Desktop diorama wood frame
# ---------------------------------------------------------------------------

static func sandbox_frame_depth(half_land: float) -> float:
	return clampf(half_land * (32.0 / 709.0), 0.12, 32.0)


static func _build_sandbox_frame(district: Node3D, half_width: float,
		south_edge: float, north_edge: float) -> void:
	if half_width <= 0.25:
		return
	var frame_w := clampf(half_width * 0.056, 0.05, 40.0)
	var lip_h := clampf(half_width * 0.011, 0.02, 8.0)
	var base_depth := sandbox_frame_depth(half_width)
	var overlap := minf(0.6, half_width * 0.05)
	var inner_x := half_width - overlap
	var inner_south := south_edge - overlap
	var inner_north := north_edge + overlap
	var outer_x := half_width + frame_w
	var outer_north := north_edge - frame_w
	var outer_south := south_edge + frame_w
	var rail_wx := outer_x - inner_x
	var rail_wz := frame_w
	var rail_h := lip_h + base_depth
	var rail_cy := (lip_h - base_depth) * 0.5

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ns_size := Vector3(outer_x * 2.0, rail_h, rail_wz)
	_append_box(st, ns_size, Vector3(0.0, rail_cy, outer_north + rail_wz * 0.5))
	_append_box(st, ns_size, Vector3(0.0, rail_cy, outer_south - rail_wz * 0.5))
	var inner_z_span := inner_south - inner_north
	var we_size := Vector3(rail_wx, rail_h, inner_z_span)
	_append_box(st, we_size, Vector3(-(inner_x + rail_wx * 0.5), rail_cy,
			(inner_north + inner_south) * 0.5))
	_append_box(st, we_size, Vector3(inner_x + rail_wx * 0.5, rail_cy,
			(inner_north + inner_south) * 0.5))
	var base_top := -0.42
	if base_top > -base_depth + 0.02:
		var plate_h := base_top + base_depth
		_append_box(st, Vector3(inner_x * 2.0, plate_h, inner_z_span),
				Vector3(0.0, -base_depth + plate_h * 0.5, (inner_north + inner_south) * 0.5))

	var mesh := st.commit()
	mesh.surface_set_material(0, CityNightLights.shadowed_surface_material(_mats["sandbox_wood"]))
	var frame := MeshInstance3D.new()
	frame.name = "SandboxFrame"
	frame.mesh = mesh
	frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	frame.set_meta(&"asset", "sandbox_frame")
	district.add_child(frame)


static func _append_box(st: SurfaceTool, size: Vector3, center: Vector3) -> void:
	var h := size * 0.5
	var faces := [
		[Vector3(0, 1, 0), Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)],
		[Vector3(0, -1, 0), Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z)],
		[Vector3(0, 0, 1), Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)],
		[Vector3(0, 0, -1), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z), Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z)],
		[Vector3(1, 0, 0), Vector3(h.x, h.y, h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z)],
		[Vector3(-1, 0, 0), Vector3(-h.x, h.y, -h.z), Vector3(-h.x, h.y, h.z), Vector3(-h.x, -h.y, h.z), Vector3(-h.x, -h.y, -h.z)],
	]
	for face: Array in faces:
		var n: Vector3 = face[0]
		var a: Vector3 = center + face[1]
		var b: Vector3 = center + face[2]
		var c: Vector3 = center + face[3]
		var d: Vector3 = center + face[4]
		for v: Vector3 in [a, b, c, a, c, d]:
			st.set_normal(n)
			st.add_vertex(v)


# ---------------------------------------------------------------------------
# Kenney kit helpers
# ---------------------------------------------------------------------------

static func kit(spec: String) -> PackedScene:
	if _kit_scenes.has(spec):
		return _kit_scenes[spec]
	var scene := load(KENNEY_ROOT + spec + ".glb") as PackedScene
	if scene == null:
		push_error("district: missing Kenney asset " + spec)
	_kit_scenes[spec] = scene
	return scene


static func _kit_aabb(spec: String) -> AABB:
	if _kit_aabbs.has(spec):
		return _kit_aabbs[spec]
	var scene := kit(spec)
	if scene == null:
		return AABB(Vector3.ZERO, Vector3.ONE)
	var bounds := DAMAGEABLE_SCRIPT.kit_bounds(scene)
	_kit_aabbs[spec] = bounds
	return bounds


## Merges the kit model's parts into one surface so a MultiMesh needs a single draw.
static func _kit_merged_mesh(spec: String) -> ArrayMesh:
	var scene := kit(spec)
	if scene == null:
		return null
	return _merge_kit_parts(DAMAGEABLE_SCRIPT.kit_parts(scene))


static func _merge_kit_parts(parts: Array) -> ArrayMesh:
	if parts.is_empty():
		return null
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var material: Material = null
	for part: Array in parts:
		var mesh: Mesh = part[0]
		var place: Transform3D = part[1]
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			var source: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var source_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] \
					if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var source_uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] \
					if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var base := vertices.size()
			for i in source.size():
				vertices.append(place * source[i])
				normals.append((place.basis * (source_normals[i] if i < source_normals.size()
						else Vector3.UP)).normalized())
				uvs.append(source_uvs[i] if i < source_uvs.size() else Vector2.ZERO)
			var source_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] \
					if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			if source_indices.is_empty():
				for i in source.size():
					indices.append(base + i)
			else:
				for index in source_indices:
					indices.append(base + index)
			if material == null and mesh.get_surface_count() > 0:
				material = mesh.surface_get_material(0)
	var merged_arrays := []
	merged_arrays.resize(Mesh.ARRAY_MAX)
	merged_arrays[Mesh.ARRAY_VERTEX] = vertices
	merged_arrays[Mesh.ARRAY_NORMAL] = normals
	merged_arrays[Mesh.ARRAY_TEX_UV] = uvs
	merged_arrays[Mesh.ARRAY_INDEX] = indices
	var merged := ArrayMesh.new()
	merged.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, merged_arrays)
	merged.surface_set_material(0, material)
	return merged


static func _build_kit_building(targets: Node3D, node_name: String, pos: Vector3,
		rot_y: float, slot: Vector3, spec: String, magnification: float, style: String,
		ruin_col: Color) -> Node3D:
	var scene := kit(spec)
	if scene == null:
		return null
	var node := Node3D.new()
	node.name = node_name
	node.position = pos
	node.rotation.y = rot_y
	node.set_script(DAMAGEABLE_SCRIPT)
	node.kind = "building"
	node.footprint = slot
	node.procedural_style = style
	node.ruin_color = ruin_col
	node.intact_scene = scene
	node.kit_scale = magnification
	node.batched = true
	targets.add_child(node)
	return node


static func _spawn_kit_building(targets: Node3D, node_name: String, pos: Vector3, rot_y: float,
		slot: Vector3, spec: String, magnification: float, style: String, ruin_col: Color) -> Node3D:
	return _build_kit_building(targets, node_name, pos, rot_y, slot, spec, magnification,
			style, ruin_col)


static func _spawn_procedural_building(targets: Node3D, node_name: String, pos: Vector3,
		rot_y: float, footprint: Vector3, intact_model: Node3D, style: String,
		ruin_col: Color) -> void:
	var node := Node3D.new()
	node.name = node_name
	node.position = pos
	node.rotation.y = rot_y
	node.set_script(DAMAGEABLE_SCRIPT)
	node.kind = "building"
	node.footprint = footprint
	node.procedural_style = style
	node.ruin_color = ruin_col
	intact_model.name = "IntactModel"
	node.add_child(intact_model)
	targets.add_child(node)


# ---------------------------------------------------------------------------
# MultiMesh batching (trees, streetlamps, cars)
# ---------------------------------------------------------------------------

static func render_chunk(at: Vector3) -> Vector2i:
	return Vector2i(floori(at.x / RENDER_CHUNK_SIZE), floori(at.z / RENDER_CHUNK_SIZE))


static func _batch_mesh(parent: Node3D, mesh: Mesh, transforms: Array[Transform3D],
		asset: String = "") -> void:
	if transforms.is_empty():
		return
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = transforms.size()
	for i in transforms.size():
		batch.set_instance_transform(i, transforms[i])
	var instance := MultiMeshInstance3D.new()
	instance.name = "Batch_%s" % asset.get_slice("/", -1).validate_node_name()
	instance.multimesh = batch
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.set_meta(&"asset", asset)
	parent.add_child(instance)


static func _build_tree_multimesh(parent: Node3D, transforms: Array[Transform3D],
		scales: Array[float]) -> void:
	var large: Array[Transform3D] = []
	var small: Array[Transform3D] = []
	for i in transforms.size():
		var pose := transforms[i]
		var s: float = scales[i]
		if s >= 1.08:
			large.append(Transform3D(pose.basis.scaled(Vector3.ONE * (s * KIT_SCALE_TREE)), pose.origin))
		else:
			small.append(Transform3D(pose.basis.scaled(Vector3.ONE * (s * KIT_SCALE_TREE * 1.18)),
					pose.origin))
	for pair: Array in [[PARK_TREES[0], large], [PARK_TREES[1], small]]:
		var spec: String = pair[0]
		var poses: Array[Transform3D] = pair[1]
		if poses.is_empty():
			continue
		var mesh := _kit_merged_mesh(spec)
		if mesh == null:
			continue
		_batch_mesh(parent, mesh, poses, spec)
		var node := parent.get_child(parent.get_child_count() - 1) as MultiMeshInstance3D
		if node != null and mesh.get_surface_count() > 0:
			node.material_override = CityNightLights.shadowed_surface_material(
					mesh.surface_get_material(0))


static func _build_lamp_multimesh(parent: Node3D, transforms: Array[Transform3D]) -> void:
	var curved: Array[Transform3D] = []
	var square: Array[Transform3D] = []
	for pose in transforms:
		var scaled := Transform3D(pose.basis.scaled(Vector3.ONE * KIT_SCALE_LIGHT), pose.origin)
		if posmod(int(absf(pose.origin.x) + absf(pose.origin.z)), 2) == 0:
			curved.append(scaled)
		else:
			square.append(scaled)
	for pair: Array in [[STREET_LIGHTS[0], curved], [STREET_LIGHTS[1], square]]:
		var spec: String = pair[0]
		var poses: Array[Transform3D] = pair[1]
		if poses.is_empty():
			continue
		var mesh := _kit_merged_mesh(spec)
		if mesh == null:
			continue
		_batch_mesh(parent, mesh, poses, spec)
		var node := parent.get_child(parent.get_child_count() - 1) as MultiMeshInstance3D
		if node != null and mesh.get_surface_count() > 0:
			node.material_override = CityNightLights.streetlamp_material(
					mesh.surface_get_material(0))


static func _build_car_multimesh(parent: Node3D, cars: Dictionary[String, Array]) -> void:
	for spec: String in cars:
		var poses: Array[Transform3D] = []
		poses.assign(cars[spec])
		var mesh := _kit_merged_mesh(spec)
		if mesh != null:
			_batch_mesh(parent, mesh, poses, spec)


# ---------------------------------------------------------------------------
# Materials
# ---------------------------------------------------------------------------

static func surface_grain_texture() -> NoiseTexture2D:
	if _surface_grain == null:
		var noise := FastNoiseLite.new()
		noise.frequency = 0.28
		var tones := Gradient.new()
		tones.colors = PackedColorArray([Color(0.66, 0.66, 0.66), Color.WHITE])
		_surface_grain = NoiseTexture2D.new()
		_surface_grain.width = 256
		_surface_grain.height = 256
		_surface_grain.seamless = true
		_surface_grain.generate_mipmaps = true
		_surface_grain.color_ramp = tones
		_surface_grain.noise = noise
	return _surface_grain


static func _ensure_materials() -> void:
	if not _mats.is_empty():
		return
	# Zone paint: soft light grey city, cream housing, pale campus, blue CBD, lawns and water.
	_mats["urban"] = _simple_mat(Color(0.79, 0.81, 0.77), 0.97, 0.0)
	_mats["residential"] = _simple_mat(Color(0.89, 0.85, 0.78), 0.96, 0.0)
	_mats["campus"] = _simple_mat(Color(0.82, 0.85, 0.88), 0.95, 0.0)
	_mats["mixed"] = _simple_mat(Color(0.84, 0.82, 0.77), 0.96, 0.0)
	_mats["cbd"] = _simple_mat(Color(0.73, 0.78, 0.85), 0.93, 0.0)
	_mats["grass"] = _simple_mat(Color(0.63, 0.79, 0.56), 0.98, 0.0)
	_mats["water"] = _simple_mat(Color(0.40, 0.64, 0.79), 0.18, 0.12)
	_mats["shore"] = _simple_mat(Color(0.88, 0.86, 0.81), 0.9, 0.0)
	_mats["plaza"] = _simple_mat(Color(0.90, 0.89, 0.85), 0.9, 0.0)
	_mats["white"] = _simple_mat(Color(0.90, 0.90, 0.87), 0.72, 0.0)

	# Infrastructure.
	_mats["asphalt"] = _simple_mat(Color(0.31, 0.33, 0.36), 0.95, 0.0)
	_mats["marking"] = _simple_mat(Color(0.90, 0.87, 0.74), 0.8, 0.0)
	_mats["bridge"] = _simple_mat(Color(0.74, 0.62, 0.44), 0.85, 0.0)
	_mats["bridge_rail"] = _simple_mat(Color(0.86, 0.84, 0.79), 0.8, 0.0)

	# Solids.
	_mats["concrete_light"] = _simple_mat(Color(0.82, 0.80, 0.75), 0.85, 0.0)
	_mats["concrete_warm"] = _simple_mat(Color(0.66, 0.59, 0.50), 0.9, 0.0)
	_mats["steel_light"] = _simple_mat(Color(0.68, 0.71, 0.74), 0.45, 0.45)
	_mats["steel_dark"] = _simple_mat(Color(0.24, 0.27, 0.30), 0.55, 0.4)
	_mats["glass_blue"] = _window_mat(Color("#3a4b5c"), Color("#6f93a8"), Color("#e0c896"))
	_mats["landmark_white"] = _simple_mat(Color(0.93, 0.93, 0.90), 0.65, 0.0)
	_mats["stadium_field"] = _simple_mat(Color(0.42, 0.64, 0.38), 0.95, 0.0)
	_mats["stadium_seat"] = _simple_mat(Color(0.34, 0.40, 0.49), 0.85, 0.05)
	_mats["sandbox_wood"] = _simple_mat(Color(0.73, 0.59, 0.44), 0.78, 0.0)


static func _simple_mat(color: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	m.metallic = metallic
	# The ground paint is seen from above only, but double-sided keeps triangulated pads
	# and ribbons free of holes regardless of polygon winding.
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _window_mat(frame: Color, glass: Color, lit: Color) -> StandardMaterial3D:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		var floor_band := (y % 16) < 4
		for x in 64:
			var mullion := (x % 8) < 2
			if floor_band or mullion:
				img.set_pixel(x, y, frame)
			else:
				var cell_hash := ((x / 8) * 37 + (y / 16) * 71) % 11
				var col := lit if cell_hash == 0 or cell_hash == 4 else glass.darkened(float(cell_hash % 3) * 0.07)
				img.set_pixel(x, y, col)
	var tex := ImageTexture.create_from_image(img)
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.uv1_triplanar = true
	m.uv1_scale = Vector3(0.085, 0.085, 0.085)
	m.roughness = 0.28
	m.metallic = 0.38
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _make_box(size: Vector3, pos: Vector3, mat: Material, shadow: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func _make_cyl_seg(top_r: float, bot_r: float, height: float, pos: Vector3,
		mat: Material, shadow: bool, segments: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bot_r
	mesh.height = height
	mesh.radial_segments = segments
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## Cylinder without top/bottom caps, for drums and bowls seen from inside.
static func _make_open_cyl(top_r: float, bot_r: float, height: float, pos: Vector3,
		mat: Material, shadow: bool, segments: int) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bot_r
	mesh.height = height
	mesh.radial_segments = segments
	mesh.cap_top = false
	mesh.cap_bottom = false
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


static func _make_cyl(top_r: float, bot_r: float, height: float, pos: Vector3,
		mat: Material, shadow: bool) -> MeshInstance3D:
	return _make_cyl_seg(top_r, bot_r, height, pos, mat, shadow, 14)


## Flat annulus used for the stadium roof.
static func _make_ring(inner: float, outer: float, inner_y: float, outer_y: float,
		segments: int, mat: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var i0 := Vector3(cos(a0) * inner, inner_y, sin(a0) * inner)
		var i1 := Vector3(cos(a1) * inner, inner_y, sin(a1) * inner)
		var o0 := Vector3(cos(a0) * outer, outer_y, sin(a0) * outer)
		var o1 := Vector3(cos(a1) * outer, outer_y, sin(a1) * outer)
		for tri: Array in [[i0, o0, o1], [i0, o1, i1]]:
			var a: Vector3 = tri[0]
			var b: Vector3 = tri[1]
			var c: Vector3 = tri[2]
			var n := (b - a).cross(c - a).normalized()
			if n.y < 0.0:
				n = -n
			for v: Vector3 in [a, b, c]:
				st.set_normal(n)
				st.add_vertex(v)
	var mesh := st.commit() as ArrayMesh
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	return mi
