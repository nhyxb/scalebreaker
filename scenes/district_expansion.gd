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
const GREEN_BELT := 96.0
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

const KIT_SCALE_TREE := 15.5
const KIT_SCALE_LIGHT := 12.0
const KIT_SCALE_PLANTER := 12.0
const KIT_SCALE_CAR := 1.25
const WATER_Y := -0.68
const SEAWALL_BOTTOM_Y := -0.95
const SEAWALL_TOP_Y := 0.16
const BRIDGE_DECK_Y := 0.20
const BRIDGE_RAIL_Y := 0.72
# Elevated expressway viaduct: the two diagonal arterials climb onto a raised
# deck with pier rows and guardrails, ramps at both ends, and ground streets
# passing straight beneath the raised spans.
const VIADUCT_DECK_Y := 6.4
const VIADUCT_RAMP_LEN := 96.0
const VIADUCT_PIER_SPACING := 40.0
const VIADUCT_CLEARANCE := 4.6
const VIADUCT_RAIL_TOP := 1.05
const TREE_FOLIAGE_TINTS: Array[Color] = [
	Color(0.88, 0.96, 0.80),
	Color(0.98, 1.00, 0.86),
	Color(0.78, 0.90, 0.74),
	Color(0.92, 0.94, 0.76),
]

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
static var _river_polys_cache: Array[PackedVector2Array] = []
static var _water_depth_tex: ImageTexture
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

	# Sink the full-map backing visual plane below the sunken river bed & seawall footing
	# while leaving `Ground/Collision` untouched at y = 0.0 for actors and coins.
	var ground_surface := district.get_node_or_null("Ground/Surface") as Node3D
	if ground_surface != null:
		ground_surface.position.y = -1.8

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
	var road_props: Dictionary[String, Array] = {}

	_paint_ground(groups)
	_paint_water(groups)
	var arterial_east := _arterial_east()
	var arterial_west := _arterial_west()
	_build_arterials(groups, arterial_east, arterial_west, lamps, cars, road_props)
	_build_bridges(groups, cars, road_props)
	_build_districts(groups, targets_node, scenery, rng, trees, tree_scales, lamps, cars, road_props)
	_build_landmark_pads(groups)
	_build_landmarks(targets_node, scenery)
	_build_sandbox_frame(district, half_width, south_edge, north_edge)
	_build_green_scatter(rng, trees, tree_scales)
	_flush_groups(batches, groups, micro_ground)

	_build_tree_multimesh(batches, trees, tree_scales)
	_build_lamp_multimesh(batches, lamps)
	_build_car_multimesh(batches, cars)
	_build_road_prop_multimesh(batches, road_props)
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
	for poly in _river_merged_polys():
		if Geometry2D.is_point_in_polygon(p, poly):
			return true
	return false


static func _in_lake_water(p: Vector2, margin: float = 0.0) -> bool:
	var d := (p - LAKE_CENTER) / Vector2(LAKE_RX * 0.58 + margin, LAKE_RZ * 0.54 + margin)
	return d.length_squared() <= 1.0


static func _near_river(p: Vector2, margin: float) -> bool:
	return _polyline_distance(p, river_main()) <= RIVER_MAIN_HALF + margin \
			or _polyline_distance(p, river_branch()) <= RIVER_BRANCH_HALF + margin


static func _near_arterial(p: Vector2, extra_margin: float = 1.0) -> bool:
	return _polyline_distance(p, _arterial_east()) <= ARTERIAL_HALF + extra_margin \
			or _polyline_distance(p, _arterial_west()) <= ARTERIAL_HALF + extra_margin


static func _on_bridge_corridor(p: Vector2, margin: float = 0.0) -> bool:
	if _polyline_distance(p, _arterial_east()) <= ARTERIAL_HALF + 4.5 + margin:
		return true
	if _polyline_distance(p, _arterial_west()) <= ARTERIAL_HALF + 4.5 + margin:
		return true
	var ba := bp(286, 286)
	var bb := bp(314, 330)
	var bd := (bb - ba).normalized()
	var bs := ba - bd * 288.0
	var be := ba + bd * 288.0
	var ab := be - bs
	var t := clampf((p - bs).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
	return p.distance_to(bs + ab * t) <= LOCAL_HALF + 4.5 + margin


static func _tree_allowed(p: Vector2) -> bool:
	if not _inside_land(p, 8.0):
		return false
	if _in_river(p) or _near_river(p, RIVER_STONE + 10.0):
		return false
	if _in_lake_water(p, 6.0):
		return false
	if _near_arterial(p):
		return false
	if _in_stadium(p, 6.0) or _in_convention(p, 6.0):
		return false
	return true


## True when `p` sits on open river or lake water (excluding bridges), used to skip
## ground footprint decals and trigger water splashes instead.
static func is_open_water(p: Vector2) -> bool:
	if not _in_river(p) and not _in_lake_water(p, 0.0):
		return false
	if _polyline_distance(p, _arterial_east()) <= ARTERIAL_BRIDGE_HALF + 2.0:
		return false
	if _polyline_distance(p, _arterial_west()) <= ARTERIAL_BRIDGE_HALF + 2.0:
		return false
	var ba := bp(286, 286)
	var bb := bp(314, 330)
	var bd := (bb - ba).normalized()
	var bs := ba - bd * 288.0
	var be := ba + bd * 288.0
	var ab := be - bs
	var t := clampf((p - bs).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
	if p.distance_to(bs + ab * t) <= LOCAL_BRIDGE_HALF + 2.0:
		return false
	return true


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

static func _tri3(groups: Dictionary, key: String, a: Vector3, b: Vector3, c: Vector3) -> void:
	var g := _group(groups, key)
	var n := (b - a).cross(c - a).normalized()
	if n.length_squared() < 0.0001:
		return
	var base: int = g["v"].size()
	g["v"].append(a)
	g["v"].append(b)
	g["v"].append(c)
	g["n"].append(n)
	g["n"].append(n)
	g["n"].append(n)
	g["i"].append(base)
	g["i"].append(base + 1)
	g["i"].append(base + 2)


static func _quad3(groups: Dictionary, key: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	_tri3(groups, key, a, b, c)
	_tri3(groups, key, a, c, d)


static func _ribbon_outline(pts: PackedVector2Array, half: float) -> PackedVector2Array:
	var poly := PackedVector2Array()
	if pts.size() < 2:
		return poly
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	for i in pts.size():
		var prev_t := (pts[1] - pts[0]).normalized() if i == 0 else (pts[i] - pts[i - 1]).normalized()
		var next_t := prev_t if i == pts.size() - 1 else (pts[i + 1] - pts[i]).normalized()
		var tangent := (prev_t + next_t).normalized()
		if tangent.length_squared() < 0.000001:
			tangent = prev_t
		var normal := Vector2(-tangent.y, tangent.x)
		var join := normal.dot(Vector2(-prev_t.y, prev_t.x))
		var miter := minf(1.0 / maxf(0.4, join), 2.0)
		left.append(pts[i] + normal * half * miter)
		right.append(pts[i] - normal * half * miter)
	for p in left:
		poly.append(p)
	for i in range(right.size() - 1, -1, -1):
		poly.append(right[i])
	return poly


## Merged Y-junction river polygon with a rounded fillet at the confluence and clipped to
## the land rectangle.
static func _river_merged_polys() -> Array[PackedVector2Array]:
	if not _river_polys_cache.is_empty():
		return _river_polys_cache
	var raw_main := PackedVector2Array()
	_append_quad(raw_main, bp(92, 258), bp(168, 238), bp(218, 286), 24)
	_append_quad(raw_main, bp(218, 286), bp(268, 334), bp(392, 305), 26, false)
	var raw_branch := PackedVector2Array()
	_append_quad(raw_branch, bp(216, 294), bp(238, 190), bp(284, 30), 32)
	var poly_main := _ribbon_outline(raw_main, RIVER_MAIN_HALF)
	var poly_branch := _ribbon_outline(raw_branch, RIVER_BRANCH_HALF)
	var merged := Geometry2D.merge_polygons(poly_main, poly_branch)
	var filleted: Array[PackedVector2Array] = []
	for p in merged:
		if Geometry2D.is_polygon_clockwise(p):
			continue
		var expanded := Geometry2D.offset_polygon(p, 18.0, Geometry2D.JOIN_ROUND)
		for ep in expanded:
			for fp in Geometry2D.offset_polygon(ep, -18.0, Geometry2D.JOIN_ROUND):
				if not Geometry2D.is_polygon_clockwise(fp):
					filleted.append(fp)
	var land_poly := PackedVector2Array([
		Vector2(-LAND_HALF_X, LAND_NORTH),
		Vector2(LAND_HALF_X, LAND_NORTH),
		Vector2(LAND_HALF_X, LAND_SOUTH),
		Vector2(-LAND_HALF_X, LAND_SOUTH),
	])
	for fp in filleted:
		for clipped in Geometry2D.intersect_polygons(fp, land_poly):
			if not Geometry2D.is_polygon_clockwise(clipped) and clipped.size() >= 3:
				_river_polys_cache.append(clipped)
	return _river_polys_cache


## Clips `poly` against all cutout polygons and triangulates every remaining outer piece.
static func _clipped_poly_pad(groups: Dictionary, key: String, poly: PackedVector2Array,
		cutouts: Array[PackedVector2Array], y: float) -> void:
	var pieces: Array[PackedVector2Array] = [poly]
	for cut in cutouts:
		var next_pieces: Array[PackedVector2Array] = []
		for piece in pieces:
			for out_poly in Geometry2D.clip_polygons(piece, cut):
				if not Geometry2D.is_polygon_clockwise(out_poly) and out_poly.size() >= 3:
					next_pieces.append(out_poly)
		pieces = next_pieces
	for piece in pieces:
		_poly_pad(groups, key, piece, y)


## Emits 3D battered seawall faces + raised coping rim along interior river/lake shorelines.
static func _build_embankment_wall(groups: Dictionary, poly: PackedVector2Array,
		skip_land_edges: bool) -> void:
	var n_pts := poly.size()
	if n_pts < 3:
		return
	var normals: Array[Vector2] = []
	normals.resize(n_pts)
	for i in n_pts:
		var a := poly[i]
		var b := poly[(i + 1) % n_pts]
		var d := b - a
		if d.length_squared() < 0.0001:
			normals[i] = Vector2.ZERO
			continue
		var n := Vector2(-d.y, d.x).normalized()
		var mid := (a + b) * 0.5
		if Geometry2D.is_point_in_polygon(mid + n * 0.4, poly):
			n = -n
		normals[i] = n
	for i in n_pts:
		var a := poly[i]
		var b := poly[(i + 1) % n_pts]
		var n := normals[i]
		if n == Vector2.ZERO:
			continue
		var mid := (a + b) * 0.5
		if skip_land_edges and (absf(mid.x) > LAND_HALF_X - 1.5 or mid.y < LAND_NORTH + 1.5 or mid.y > LAND_SOUTH - 1.5):
			continue
		if _on_bridge_corridor(mid, 2.0):
			continue
		var batter := 0.55
		var coping_w := 2.4
		var curb_out := 2.65
		var a_bot := Vector3(a.x, SEAWALL_BOTTOM_Y, a.y)
		var b_bot := Vector3(b.x, SEAWALL_BOTTOM_Y, b.y)
		var a_top := Vector3(a.x + n.x * batter, SEAWALL_TOP_Y, a.y + n.y * batter)
		var b_top := Vector3(b.x + n.x * batter, SEAWALL_TOP_Y, b.y + n.y * batter)
		var a_rim := Vector3(a.x + n.x * coping_w, SEAWALL_TOP_Y, a.y + n.y * coping_w)
		var b_rim := Vector3(b.x + n.x * coping_w, SEAWALL_TOP_Y, b.y + n.y * coping_w)
		var a_gnd := Vector3(a.x + n.x * curb_out, -0.06, a.y + n.y * curb_out)
		var b_gnd := Vector3(b.x + n.x * curb_out, -0.06, b.y + n.y * curb_out)
		_quad3(groups, "seawall", a_bot, b_bot, b_top, a_top)
		_quad3(groups, "shore", a_top, b_top, b_rim, a_rim)
		_quad3(groups, "seawall", a_rim, b_rim, b_gnd, a_gnd)


static func _paint_ground(groups: Dictionary) -> void:
	var z := zones()
	var rivers := _river_merged_polys()
	var lake_poly := _ellipse_poly(LAKE_CENTER, LAKE_RX * 0.58, LAKE_RZ * 0.54, 36)
	var all_cutouts: Array[PackedVector2Array] = []
	all_cutouts.assign(rivers)
	all_cutouts.append(lake_poly)

	# Split `urban` and `nw` along x = LAKE_CENTER.x before clipping against `lake_poly` so the
	# lake becomes a boundary notch rather than an interior hole (Geometry2D.triangulate_polygon
	# does not triangulate polygons with interior holes).
	var split_x := LAKE_CENTER.x
	var urban_w := PackedVector2Array([
		Vector2(-LAND_HALF_X, LAND_NORTH), Vector2(split_x, LAND_NORTH),
		Vector2(split_x, LAND_SOUTH), Vector2(-LAND_HALF_X, LAND_SOUTH),
	])
	var urban_e := PackedVector2Array([
		Vector2(split_x, LAND_NORTH), Vector2(LAND_HALF_X, LAND_NORTH),
		Vector2(LAND_HALF_X, LAND_SOUTH), Vector2(split_x, LAND_SOUTH),
	])
	_clipped_poly_pad(groups, "urban", urban_w, all_cutouts, -0.062)
	_clipped_poly_pad(groups, "urban", urban_e, all_cutouts, -0.062)

	var nw_left_clip := PackedVector2Array([
		Vector2(-LAND_HALF_X - 10.0, LAND_NORTH - 10.0), Vector2(split_x, LAND_NORTH - 10.0),
		Vector2(split_x, LAND_SOUTH + 10.0), Vector2(-LAND_HALF_X - 10.0, LAND_SOUTH + 10.0),
	])
	var nw_right_clip := PackedVector2Array([
		Vector2(split_x, LAND_NORTH - 10.0), Vector2(LAND_HALF_X + 10.0, LAND_NORTH - 10.0),
		Vector2(LAND_HALF_X + 10.0, LAND_SOUTH + 10.0), Vector2(split_x, LAND_SOUTH + 10.0),
	])
	for nw_half in Geometry2D.intersect_polygons(z["nw"], nw_left_clip):
		if not Geometry2D.is_polygon_clockwise(nw_half):
			_clipped_poly_pad(groups, "residential", nw_half, all_cutouts, -0.054)
	for nw_half in Geometry2D.intersect_polygons(z["nw"], nw_right_clip):
		if not Geometry2D.is_polygon_clockwise(nw_half):
			_clipped_poly_pad(groups, "residential", nw_half, all_cutouts, -0.054)
	_clipped_poly_pad(groups, "campus", z["ne"], rivers, -0.054)
	_clipped_poly_pad(groups, "mixed", z["sw"], rivers, -0.054)
	var cbd_h := CBD_HALF
	var cbd_poly := PackedVector2Array([
		CBD_CENTER + _rot2(Vector2(-cbd_h.x, -cbd_h.y), CBD_ROT),
		CBD_CENTER + _rot2(Vector2(cbd_h.x, -cbd_h.y), CBD_ROT),
		CBD_CENTER + _rot2(Vector2(cbd_h.x, cbd_h.y), CBD_ROT),
		CBD_CENTER + _rot2(Vector2(-cbd_h.x, cbd_h.y), CBD_ROT),
	])
	_clipped_poly_pad(groups, "cbd", cbd_poly, rivers, -0.052)

	# South-east corner green and river green belts, clipped around the sunken channel.
	_clipped_poly_pad(groups, "grass", z["se_green"], rivers, -0.046)
	_clipped_poly_pad(groups, "grass", _ribbon_outline(river_main(), RIVER_MAIN_HALF + GREEN_BELT), rivers, -0.045)
	_clipped_poly_pad(groups, "grass", _ribbon_outline(river_branch(), RIVER_BRANCH_HALF + GREEN_BELT), rivers, -0.045)

	# Lake park grass as an explicit annulus ring around the sunken lake basin.
	var lake_outer := _ellipse_poly(LAKE_CENTER, LAKE_RX, LAKE_RZ, 36)
	for i in 36:
		var j := (i + 1) % 36
		_quad(groups, "grass", lake_poly[i], lake_outer[i], lake_outer[j], lake_poly[j], -0.044)

	# 3D stone embankment walls + coping rim along both river banks and the lake edge.
	for rpoly in rivers:
		_build_embankment_wall(groups, rpoly, true)
	_build_embankment_wall(groups, lake_poly, false)


static func _paint_water(groups: Dictionary) -> void:
	for rpoly in _river_merged_polys():
		_poly_pad(groups, "water", rpoly, WATER_Y)
	_poly_pad(groups, "water", _ellipse_poly(LAKE_CENTER, LAKE_RX * 0.58, LAKE_RZ * 0.54, 36), WATER_Y)


static func _water_depth_texture() -> ImageTexture:
	if _water_depth_tex != null:
		return _water_depth_tex
	var w := 96
	var h := 192
	var img := Image.create_empty(w, h, false, Image.FORMAT_R8)
	var span_x := LAND_HALF_X * 2.0
	var span_z := LAND_SOUTH - LAND_NORTH
	var r_main := river_main()
	var r_branch := river_branch()
	for py in h:
		var wz := LAND_NORTH + (float(py) + 0.5) / float(h) * span_z
		if wz > 220.0:
			continue
		for px in w:
			var wx := -LAND_HALF_X + (float(px) + 0.5) / float(w) * span_x
			var p := Vector2(wx, wz)
			var depth := 0.0
			var dm := _polyline_distance(p, r_main)
			if dm <= RIVER_MAIN_HALF + 8.0:
				depth = maxf(depth, clampf(1.0 - dm / RIVER_MAIN_HALF, 0.0, 1.0))
			var db := _polyline_distance(p, r_branch)
			if db <= RIVER_BRANCH_HALF + 8.0:
				depth = maxf(depth, clampf(1.0 - db / RIVER_BRANCH_HALF, 0.0, 1.0))
			var dl := ((p - LAKE_CENTER) / Vector2(LAKE_RX * 0.58, LAKE_RZ * 0.54)).length()
			if dl <= 1.05:
				depth = maxf(depth, clampf(1.0 - dl, 0.0, 1.0))
			if depth > 0.0:
				img.set_pixel(px, py, Color(depth, 0.0, 0.0, 1.0))
	_water_depth_tex = ImageTexture.create_from_image(img)
	return _water_depth_tex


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


## Paints one road polyline, turning river crossings into continuous single-level Kenney bridges
## with concrete parapets and 3D piers, and tiling curved arterials smoothly with Kenney road segments.
static func _paint_road_polyline(groups: Dictionary, pts: PackedVector2Array, half: float,
		with_dashes: bool, road_props: Dictionary[String, Array] = {}) -> void:
	var bridge_pts := PackedVector2Array()
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var mid := (a + b) * 0.5
		if not _inside_land(mid, 2.0):
			continue
		var d := b - a
		var seg_len := d.length()
		if seg_len < 0.01:
			continue
		var dir := d / seg_len
		var yaw := _yaw_of(atan2(dir.y, dir.x))
		if _in_river(mid):
			if bridge_pts.is_empty():
				bridge_pts.append(a)
			bridge_pts.append(b)
			continue
		if not bridge_pts.is_empty():
			_emit_kenney_bridge_span(groups, road_props, bridge_pts, half)
			bridge_pts.clear()
		_road_segment(groups, "asphalt", a, b, half * 0.92, 0.002)
		_add_spawn(mid)
		var road_w := half * 2.0
		var road_basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(seg_len * 1.08, 4.0, road_w))
		var rlist: Array = road_props.get_or_add("roads/road-straight", [])
		rlist.append(Transform3D(road_basis, Vector3(mid.x, 0.014, mid.y)))
		if with_dashes and i % 3 == 0:
			var normal := Vector2(-dir.y, dir.x)
			_quad(groups, "marking", mid - dir * 2.6 + normal * 0.45,
					mid + dir * 2.6 + normal * 0.45,
					mid + dir * 2.6 - normal * 0.45,
					mid - dir * 2.6 - normal * 0.45, 0.003)
	if not bridge_pts.is_empty():
		_emit_kenney_bridge_span(groups, road_props, bridge_pts, half)


## Emits a single-level continuous bridge: Kenney `road-straight` asphalt/sidewalk deck aligned
## along the bridge axis, concrete soffit + raised parapets, and 3D piers extending into the river.
static func _emit_kenney_bridge_span(groups: Dictionary, road_props: Dictionary[String, Array],
		bridge_pts: PackedVector2Array, half: float) -> void:
	if bridge_pts.size() < 2:
		return
	var deck_half := half * 1.12
	var road_w := half * 2.0
	var deck_bot := -0.18
	var pier_clock := 18.0
	# Extend ends slightly onto both riverbanks so the bridge deck overlaps the roadbed cleanly.
	var pts := PackedVector2Array(bridge_pts)
	var d_start := (pts[1] - pts[0]).normalized()
	var d_end := (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
	pts[0] -= d_start * 5.0
	pts[pts.size() - 1] += d_end * 5.0
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var d := b - a
		var seg_len := d.length()
		if seg_len < 0.05:
			continue
		var dir := d / seg_len
		var n := Vector2(-dir.y, dir.x)
		var mid := (a + b) * 0.5
		var yaw := _yaw_of(atan2(dir.y, dir.x))
		# Continuous single-level concrete deck soffit (no brown pad, no underpass road).
		_road_segment(groups, "bridge", a, b, deck_half, BRIDGE_DECK_Y - 0.01)
		# Continuous Kenney road-straight surface flush on the bridge deck.
		var road_basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(seg_len * 1.06, 4.0, road_w))
		var rlist: Array = road_props.get_or_add("roads/road-straight", [])
		rlist.append(Transform3D(road_basis, Vector3(mid.x, BRIDGE_DECK_Y - 0.02, mid.y)))
		# Solid concrete outer parapet walls and deck fascia sides.
		for side: float in [-1.0, 1.0]:
			var inner_r := deck_half - 1.1
			var outer_r := deck_half + 0.15
			var center_r := (inner_r + outer_r) * 0.5 * side
			_road_segment(groups, "bridge_rail", a + n * center_r, b + n * center_r, 0.62, BRIDGE_RAIL_Y)
			var ai := Vector3(a.x + n.x * inner_r * side, BRIDGE_DECK_Y, a.y + n.y * inner_r * side)
			var bi := Vector3(b.x + n.x * inner_r * side, BRIDGE_DECK_Y, b.y + n.y * inner_r * side)
			var a_top_i := Vector3(ai.x, BRIDGE_RAIL_Y, ai.z)
			var b_top_i := Vector3(bi.x, BRIDGE_RAIL_Y, bi.z)
			var a_bot_o := Vector3(a.x + n.x * outer_r * side, deck_bot, a.y + n.y * outer_r * side)
			var b_bot_o := Vector3(b.x + n.x * outer_r * side, deck_bot, b.y + n.y * outer_r * side)
			var a_top_o := Vector3(a_bot_o.x, BRIDGE_RAIL_Y, a_bot_o.z)
			var b_top_o := Vector3(b_bot_o.x, BRIDGE_RAIL_Y, b_bot_o.z)
			_quad3(groups, "bridge_rail", ai, bi, b_top_i, a_top_i)
			_quad3(groups, "bridge_rail", a_bot_o, b_bot_o, b_top_o, a_top_o)
		pier_clock += seg_len
		if pier_clock >= 38.0 and i > 0 and i < bridge_pts.size() - 2:
			pier_clock = 0.0
			var pier_w := maxf(half * 1.9, 18.0)
			var pier_h := (BRIDGE_DECK_Y - 0.04 - SEAWALL_BOTTOM_Y) / 0.5
			var pier_basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(pier_w, pier_h, pier_w))
			var list: Array = road_props.get_or_add("roads/bridge-pillar-wide", [])
			list.append(Transform3D(pier_basis, Vector3(mid.x, SEAWALL_BOTTOM_Y, mid.y)))


static func _build_arterials(groups: Dictionary, east: PackedVector2Array,
		west: PackedVector2Array, lamps: Array[Transform3D],
		cars: Dictionary[String, Array], road_props: Dictionary[String, Array]) -> void:
	_paint_viaduct(groups, east, ARTERIAL_HALF, road_props)
	_paint_viaduct(groups, west, ARTERIAL_HALF, road_props)
	for pair: Array in [[east, 9], [west, 13]]:
		var pts: PackedVector2Array = pair[0]
		var stride: int = pair[1]
		var heights := _viaduct_profile(pts)
		for i in range(6, pts.size() - 6, stride):
			var p := pts[i]
			# Street furniture only on the ground-level stretches; the raised
			# deck carries its own tiles, rails and piers.
			if heights[i] > 0.6:
				continue
			if not _inside_land(p, 24.0) or _in_river(p):
				continue
			var tangent := (pts[i + 1] - pts[i - 1]).normalized()
			var normal := Vector2(-tangent.y, tangent.x)
			var yaw := _yaw_of(atan2(tangent.y, tangent.x))
			for side: float in [-1.0, 1.0]:
				var at := p + normal * (ARTERIAL_HALF + 9.0) * side
				if not _inside_land(at, 8.0) or _in_river(at):
					continue
				if posmod(i, stride * 2) == 0 and side > 0.0:
					var dlist: Array = road_props.get_or_add("roads/light-curved-double", [])
					dlist.append(Transform3D(Basis(Vector3.UP, yaw + PI * 0.5).scaled(Vector3.ONE * KIT_SCALE_LIGHT),
							Vector3(at.x, 0.0, at.y)))
				else:
					lamps.append(Transform3D(Basis(Vector3.UP, yaw + PI * 0.5 * side),
							Vector3(at.x, 0.0, at.y)))
			if posmod(i, stride * 4) == 0 and _inside_land(p, 40.0) and not _near_river(p, 30.0):
				var gantry_list: Array = road_props.get_or_add("roads/sign-highway-wide", [])
				var gantry_basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(24.0, 18.0, ARTERIAL_HALF * 2.1))
				gantry_list.append(Transform3D(gantry_basis, Vector3(p.x, 0.0, p.y)))
			if posmod(i, stride * 3) == 0 and _inside_land(p, 30.0):
				var model: String = PARKED_CARS[posmod(i * 7 + int(p.x), PARKED_CARS.size())]
				var lane := p + normal * (ARTERIAL_HALF - 4.0)
				var group: Array = cars.get_or_add(model, [])
				var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(lane.x, 0.03, lane.y))
				pose.basis = pose.basis.scaled(Vector3.ONE * KIT_SCALE_CAR)
				group.append(pose)


# ---------------------------------------------------------------------------
# Elevated expressway viaduct
# ---------------------------------------------------------------------------

## Smooth ramp height profile for an elevated viaduct polyline: full deck
## height across the middle, smoothstep ramps down to the ground over
## VIADUCT_RAMP_LEN at both ends.
static func _viaduct_profile(pts: PackedVector2Array) -> PackedFloat32Array:
	var heights := PackedFloat32Array()
	if pts.is_empty():
		return heights
	var n := pts.size()
	var cum := PackedFloat32Array()
	cum.resize(n)
	for i in range(1, n):
		cum[i] = cum[i - 1] + pts[i - 1].distance_to(pts[i])
	var total := cum[n - 1]
	heights.resize(n)
	for i in n:
		var from_end := minf(cum[i], total - cum[i])
		heights[i] = VIADUCT_DECK_Y * smoothstep(0.0, 1.0, clampf(from_end / VIADUCT_RAMP_LEN, 0.0, 1.0))
	return heights


## Height of the viaduct deck above `p` (0.0 away from both arterials), used to
## let ground streets continue straight beneath the raised spans instead of
## clipping before them.
static func _viaduct_height_at(p: Vector2) -> float:
	var best := 0.0
	for arterial: PackedVector2Array in [_arterial_east(), _arterial_west()]:
		var heights := _viaduct_profile(arterial)
		for i in range(arterial.size() - 1):
			var a := arterial[i]
			var b := arterial[i + 1]
			var ab := b - a
			var length_sq := ab.length_squared()
			var t := 0.0
			if length_sq > 0.000001:
				t = clampf((p - a).dot(ab) / length_sq, 0.0, 1.0)
			if p.distance_to(a + ab * t) <= ARTERIAL_HALF + 2.0:
				best = maxf(best, lerpf(heights[i], heights[i + 1], t))
	return best


## Paints a whole arterial as an elevated expressway viaduct: sloped asphalt
## ramps up from both ends, a constant deck across the river and mid-town with
## Kenney road tiles, continuous guardrails with caps and fascia, pier rows
## down to the riverbed, then touchdown roundabouts with Kenney zebra
## crossings and traffic lights on the four arms. Painted geometry and
## MultiMesh props only — zero collision, as every road piece.
static func _paint_viaduct(groups: Dictionary, pts: PackedVector2Array, half: float,
		road_props: Dictionary[String, Array]) -> void:
	if pts.size() < 2:
		return
	var heights := _viaduct_profile(pts)
	var deck_half := half * 1.12
	var road_w := half * 2.0
	var straight_list: Array = road_props.get_or_add("roads/road-straight", [])
	var pier_list: Array = road_props.get_or_add("roads/bridge-pillar-wide", [])
	var pier_clock := VIADUCT_PIER_SPACING * 0.5
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ha := heights[i]
		var hb := heights[i + 1]
		var seg_len := a.distance_to(b)
		if seg_len < 0.05:
			continue
		var dir := (b - a) / seg_len
		var n := Vector2(-dir.y, dir.x)
		var yaw := _yaw_of(atan2(dir.y, dir.x))
		var mid := (a + b) * 0.5
		var h_mid := (ha + hb) * 0.5
		# Sloped deck on its own surface key: the ground "asphalt" layer stays
		# flush at street level so depth separation and collision never move.
		_quad3(groups, "viaduct",
				_v2(a + n * deck_half, ha + 0.002), _v2(b + n * deck_half, hb + 0.002),
				_v2(b - n * deck_half, hb + 0.002), _v2(a - n * deck_half, ha + 0.002))
		if absf(ha - hb) < 0.05:
			# Flat run: the Kenney road tile carries the asphalt texture.
			straight_list.append(Transform3D(
					Basis(Vector3.UP, yaw).scaled_local(Vector3(seg_len * 1.06, 4.0, road_w)),
					_v2(mid, ha + 0.016)))
			if i % 3 == 0:
				_quad(groups, "marking",
						mid - dir * 2.6 + n * 0.45, mid + dir * 2.6 + n * 0.45,
						mid + dir * 2.6 - n * 0.45, mid - dir * 2.6 - n * 0.45, ha + 0.032)
		elif i % 3 == 0:
			# Sloped ramp: painted dashes follow the grade.
			var n2 := n * 0.45
			var d2 := dir * 2.6
			_quad3(groups, "marking",
					_v2(mid - d2 + n2, h_mid + 0.034), _v2(mid + d2 + n2, h_mid + 0.034),
					_v2(mid + d2 - n2, h_mid + 0.034), _v2(mid - d2 - n2, h_mid + 0.034))
		# Guardrails wherever the deck stands above the ground plane.
		if h_mid > 1.2:
			var inner_r := deck_half - 1.0
			var outer_r := deck_half + 0.15
			var center_r := (inner_r + outer_r) * 0.5
			for side: float in [-1.0, 1.0]:
				# Parapet wall on the deck edge.
				_quad3(groups, "bridge_rail",
						_v2(a + n * (inner_r * side), ha + 0.002),
						_v2(b + n * (inner_r * side), hb + 0.002),
						_v2(b + n * (inner_r * side), hb + VIADUCT_RAIL_TOP),
						_v2(a + n * (inner_r * side), ha + VIADUCT_RAIL_TOP))
				# Rail cap strip.
				_quad3(groups, "bridge_rail",
						_v2(a + n * (center_r * side - 0.3), ha + VIADUCT_RAIL_TOP),
						_v2(b + n * (center_r * side - 0.3), hb + VIADUCT_RAIL_TOP),
						_v2(b + n * (center_r * side + 0.3), hb + VIADUCT_RAIL_TOP),
						_v2(a + n * (center_r * side + 0.3), ha + VIADUCT_RAIL_TOP))
				# Outer fascia closing the deck edge down to the soffit.
				_quad3(groups, "bridge_rail",
						_v2(a + n * (outer_r * side), ha - 0.24),
						_v2(b + n * (outer_r * side), hb - 0.24),
						_v2(b + n * (outer_r * side), hb + 0.002),
						_v2(a + n * (outer_r * side), ha + 0.002))
		# Pier row under the raised deck (into the riverbed over water).
		pier_clock += seg_len
		if h_mid > VIADUCT_CLEARANCE and pier_clock >= VIADUCT_PIER_SPACING \
				and i > 0 and i < pts.size() - 2:
			pier_clock = 0.0
			var pier_w := maxf(half * 1.9, 18.0)
			var pier_h := (h_mid - 0.34 - SEAWALL_BOTTOM_Y) / 0.5
			pier_list.append(Transform3D(
					Basis(Vector3.UP, yaw).scaled_local(Vector3(pier_w, pier_h, pier_w)),
					Vector3(mid.x, SEAWALL_BOTTOM_Y, mid.y)))
		if h_mid < 2.0:
			_add_spawn(mid)
	_touchdown_nodes(groups, pts, half, road_props)


## Painted roundabout: asphalt ring, kerbed grass island and a plaza centre.
## The Kenney pack has no roundabout piece, so the ring is painted ground
## geometry like every other road surface (still zero collision).
static func _paint_roundabout(groups: Dictionary, center: Vector2) -> void:
	_poly_pad(groups, "asphalt", _disc_poly(center, 24.0), 0.004)
	_poly_pad(groups, "grass", _disc_poly(center, 9.0), 0.01)
	_poly_pad(groups, "plaza", _disc_poly(center, 5.0), 0.008)


## Touchdown nodes just past each ramp end: a painted roundabout plus Kenney
## zebra-crossing tiles and traffic lights on the four arms.
static func _touchdown_nodes(groups: Dictionary, pts: PackedVector2Array, half: float,
		road_props: Dictionary[String, Array]) -> void:
	var n := pts.size()
	if n < 3:
		return
	var cross_list: Array = road_props.get_or_add("roads/road-crossing", [])
	var light_list: Array = road_props.get_or_add("roads/traffic-light", [])
	var want := VIADUCT_RAMP_LEN + 26.0
	for from_start: bool in [true, false]:
		var center := _point_at_distance(pts, want, from_start)
		if not _inside_land(center, 32.0) or _in_river(center):
			continue
		var tangent := _tangent_at_distance(pts, want, from_start)
		var yaw := _yaw_of(atan2(tangent.y, tangent.x))
		_paint_roundabout(groups, center)
		for arm in 4:
			var angle := yaw + TAU * float(arm) / 4.0
			var dir := Vector2(cos(angle), sin(angle))
			# Kenney zebra crossing tile across each arm, just outside the ring.
			var tile_at := center + dir * 31.0
			cross_list.append(Transform3D(
					Basis(Vector3.UP, angle).scaled_local(Vector3(16.0, 4.0, half * 2.1)),
					_v2(tile_at, 0.016)))
			# Traffic light on the right-hand entry corner of each arm.
			var light_at := center + dir * 18.0 + Vector2(-dir.y, dir.x) * (half + 3.5)
			light_list.append(Transform3D(
					Basis(Vector3.UP, angle + PI * 0.5).scaled_local(Vector3.ONE * KIT_SCALE_LIGHT),
					_v2(light_at, 0.0)))


## Point along a polyline at arc distance `want` from one end.
static func _point_at_distance(pts: PackedVector2Array, want: float, from_start: bool) -> Vector2:
	var n := pts.size()
	var acc := 0.0
	var seq := range(n - 1)
	if not from_start:
		seq = range(n - 2, -1, -1)
	for i in seq:
		var a := pts[i] if from_start else pts[i + 1]
		var b := pts[i + 1] if from_start else pts[i]
		var seg := a.distance_to(b)
		if acc + seg >= want:
			return a.lerp(b, (want - acc) / maxf(seg, 0.001))
		acc += seg
	return pts[n - 1] if from_start else pts[0]


## Direction of the polyline at arc distance `want` from one end.
static func _tangent_at_distance(pts: PackedVector2Array, want: float, from_start: bool) -> Vector2:
	var a := _point_at_distance(pts, maxf(want - 6.0, 0.0), from_start)
	var b := _point_at_distance(pts, want + 6.0, from_start)
	var d := b - a
	return d / maxf(d.length(), 0.001)


## A short local street crossing the main river on the second blueprint bridge.
static func _build_bridges(groups: Dictionary, cars: Dictionary[String, Array],
		road_props: Dictionary[String, Array]) -> void:
	var a := bp(286, 286)
	var b := bp(314, 330)
	var d := (b - a).normalized()
	var pts := PackedVector2Array()
	for i in range(-32, 33):
		pts.append(a + d * (float(i) * 9.0))
	_paint_road_polyline(groups, pts, LOCAL_HALF, false, road_props)
	# Stone abutments at both ends of the local crossing (kept outside the water).
	for point: Vector2 in [a, b]:
		if not _in_river(point):
			_rect(groups, "shore", point, Vector2(34.0, 26.0), _yaw_of(atan2(d.y, d.x)), SEAWALL_TOP_Y + 0.02)


# ---------------------------------------------------------------------------
# Districts: north-south street grids plus the rotated CBD
# ---------------------------------------------------------------------------

static func _build_districts(groups: Dictionary, targets: Node3D, scenery: Node3D,
		rng: RandomNumberGenerator, trees: Array[Transform3D], tree_scales: Array[float],
		lamps: Array[Transform3D], cars: Dictionary[String, Array],
		road_props: Dictionary[String, Array]) -> void:
	var z := zones()
	# Each district owns an axis-aligned grid; the CBD owns the rotated one.
	# origin = the north-west corner of the first block cell.
	_axis_district(groups, targets, scenery, rng, "residential", Vector2(-709.0, -2127.0),
			z["nw"], 86.0, 14.0, trees, tree_scales, lamps, cars, road_props)
	_axis_district(groups, targets, scenery, rng, "campus", Vector2(-709.0, -2127.0),
			z["ne"], 96.0, 16.0, trees, tree_scales, lamps, cars, road_props)
	_axis_district(groups, targets, scenery, rng, "mixed", Vector2(-709.0, -2127.0),
			z["sw"], 92.0, 16.0, trees, tree_scales, lamps, cars, road_props)
	_cbd_district(groups, targets, scenery, rng, trees, tree_scales, lamps, cars, road_props)
	# The stadium sits in a green ring; its white apron is painted with the other landmarks.
	_poly_pad(groups, "grass", _disc_poly(STADIUM_CENTER, STADIUM_PLAZA + 26.0), -0.05)


## A north-south local street grid clipped to one blueprint polygon.
static func _axis_district(groups: Dictionary, targets: Node3D, scenery: Node3D,
		rng: RandomNumberGenerator, zone: String, origin: Vector2, poly: PackedVector2Array,
		pitch: float, street: float, trees: Array[Transform3D],
		tree_scales: Array[float], lamps: Array[Transform3D], cars: Dictionary[String, Array],
		road_props: Dictionary[String, Array]) -> void:
	var district_mask := func(p: Vector2) -> bool:
		return _poly_contains(poly, p) and not in_cbd(p)
	var cols := int(ceil((LAND_HALF_X * 2.0) / pitch))
	var rows := int(ceil((LAND_SOUTH - LAND_NORTH) / pitch))
	_emit_grid_roads(groups, road_props, origin, Vector2.RIGHT, Vector2.DOWN,
			cols, rows, pitch, street, 0.0, district_mask, lamps, cars, rng)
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
		lamps: Array[Transform3D], cars: Dictionary[String, Array],
		road_props: Dictionary[String, Array]) -> void:
	var pitch := 96.0
	var street := 16.0
	var cols := int((CBD_HALF.x * 2.0) / pitch) + 1
	var rows := int((CBD_HALF.y * 2.0) / pitch) + 1
	var origin := CBD_CENTER - _rot2(Vector2(CBD_HALF.x, CBD_HALF.y), CBD_ROT)
	var basis_x := _rot2(Vector2.RIGHT, CBD_ROT)
	var basis_z := _rot2(Vector2.DOWN, CBD_ROT)
	var cbd_mask := func(p: Vector2) -> bool:
		return in_cbd(p) and _inside_land(p, 4.0)
	_emit_grid_roads(groups, road_props, origin, basis_x, basis_z,
			cols, rows, pitch, street, _yaw_of(CBD_ROT), cbd_mask, lamps, cars, rng)
	var cbd_yaw := _yaw_of(CBD_ROT)
	for j in range(1, rows):
		for i in range(1, cols):
			if (i + j) % 2 != 0:
				continue
			var corner := origin + basis_x * (float(i) * pitch + street * 0.52) \
					+ basis_z * (float(j) * pitch + street * 0.52)
			if cbd_mask.call(corner) and not _in_river(corner) and not _near_arterial(corner, 2.0) and not CORE_POCKET.grow(10.0).has_point(corner):
				var tlist: Array = road_props.get_or_add("roads/traffic-light", [])
				tlist.append(Transform3D(Basis(Vector3.UP, cbd_yaw).scaled_local(Vector3.ONE * KIT_SCALE_LIGHT),
						Vector3(corner.x, 0.0, corner.y)))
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
			var landmark_h := _cbd_landmark_height(i, j)
			_fill_block(targets, "cbd", center, pitch - street, CBD_ROT, rng, landmark_h)


static func _cbd_landmark_height(i: int, j: int) -> float:
	match Vector2i(i, j):
		Vector2i(4, 3): return 375.0
		Vector2i(5, 4): return 340.0
		Vector2i(3, 5): return 318.0
		Vector2i(5, 6): return 298.0
		Vector2i(2, 2): return 286.0
		_: return 0.0


static func _street_point_ok(p: Vector2, mask: Callable) -> bool:
	return _inside_land(p, 3.0) and not _in_river(p) \
			and (not _near_arterial(p, -0.5) or _viaduct_height_at(p) >= VIADUCT_CLEARANCE) \
			and not _in_stadium(p, 10.0) and not _in_convention(p, 8.0) \
			and not _in_lake(p, 8.0) and not CORE_POCKET.grow(8.0).has_point(p) \
			and not _poly_contains(zones()["se_green"], p) \
			and bool(mask.call(p))


## Emits flush non-overlapping Kenney `road-crossroad-line` intersections and block-edge
## `road-straight`/`road-crossing` spans, clipped cleanly before arterials, riverbanks and lots.
static func _emit_grid_roads(groups: Dictionary, road_props: Dictionary[String, Array],
		origin: Vector2, basis_x: Vector2, basis_z: Vector2, cols: int, rows: int,
		pitch: float, street: float, grid_yaw: float, mask: Callable,
		lamps: Array[Transform3D], cars: Dictionary[String, Array],
		rng: RandomNumberGenerator) -> void:
	var cross_basis := Basis(Vector3.UP, grid_yaw).scaled_local(Vector3(street, 4.0, street))
	var cross_list: Array = road_props.get_or_add("roads/road-crossroad-line", [])
	for j in rows + 1:
		for i in cols + 1:
			var node_p := origin + basis_x * (float(i) * pitch) + basis_z * (float(j) * pitch)
			if _street_point_ok(node_p, mask):
				cross_list.append(Transform3D(cross_basis, Vector3(node_p.x, 0.006, node_p.y)))
			if i < cols:
				var next_x := node_p + basis_x * pitch
				_emit_block_street_edge(groups, road_props, node_p, next_x, basis_x,
						street, mask, lamps, cars, rng)
			if j < rows:
				var next_z := node_p + basis_z * pitch
				_emit_block_street_edge(groups, road_props, node_p, next_z, basis_z,
						street, mask, lamps, cars, rng)


static func _emit_block_street_edge(groups: Dictionary, road_props: Dictionary[String, Array],
		p0: Vector2, p1: Vector2, dir: Vector2, street: float, mask: Callable,
		lamps: Array[Transform3D], cars: Dictionary[String, Array],
		rng: RandomNumberGenerator) -> void:
	var half_s := street * 0.5
	var start := p0 + dir * half_s
	var end := p1 - dir * half_s
	var span := start.distance_to(end)
	if span < 4.0:
		return
	var step := 4.0
	var run := PackedVector2Array()
	var d := 0.0
	while d <= span + 0.001:
		var p := start + dir * minf(d, span)
		if _street_point_ok(p, mask):
			run.append(p)
		else:
			_flush_street_run(groups, "asphalt", run, half_s, lamps, cars, rng, road_props, street)
			run = PackedVector2Array()
		d += step
	_flush_street_run(groups, "asphalt", run, half_s, lamps, cars, rng, road_props, street)


static func _flush_street_run(groups: Dictionary, key: String, run: PackedVector2Array,
		half: float, lamps: Array[Transform3D], cars: Dictionary[String, Array],
		rng: RandomNumberGenerator, road_props: Dictionary[String, Array] = {},
		street_w := 16.0) -> void:
	if run.size() < 2:
		return
	var a := run[0]
	var b := run[run.size() - 1]
	var total := a.distance_to(b)
	if total < 2.0:
		return
	var dir := (b - a) / total
	var yaw := _yaw_of(atan2(dir.y, dir.x))
	# Thin dark backing strip beneath edge tolerances (below Kenney tiles so zero Z-fighting).
	_road_segment(groups, key, a, b, half * 0.78, 0.001)
	var chunks := maxi(1, int(round(total / 26.0)))
	var chunk_len := total / float(chunks)
	for c in chunks:
		var ca := a + dir * (float(c) * chunk_len)
		var cb := a + dir * (float(c + 1) * chunk_len)
		var mid := (ca + cb) * 0.5
		var use_cross := (chunks >= 3 and c == 0 and in_cbd(mid))
		var spec := "roads/road-crossing" if use_cross else "roads/road-straight"
		var rlist: Array = road_props.get_or_add(spec, [])
		var tile_basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(chunk_len, 4.0, street_w))
		rlist.append(Transform3D(tile_basis, Vector3(mid.x, 0.006, mid.y)))
	for i in range(0, run.size(), 4):
		_add_spawn(run[i])
	if total >= 40.0 and rng.randf() < 0.42:
		var at := (a + b) * 0.5
		var normal := Vector2(-dir.y, dir.x)
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var lamp_at := at + normal * (half + 2.8) * side
		if _inside_land(lamp_at, 5.0):
			lamps.append(Transform3D(Basis(Vector3.UP, yaw + PI * 0.5 * side),
					Vector3(lamp_at.x, 0.0, lamp_at.y)))
	if total >= 44.0 and rng.randf() < 0.16:
		var at := a.lerp(b, 0.35)
		var normal := Vector2(-dir.y, dir.x)
		var model: String = PARKED_CARS[posmod(int(at.x + at.y * 3.0), PARKED_CARS.size())]
		var lane := at + normal * (half - 2.2) * (1.0 if (a.x + a.y) > 0.0 else -1.0)
		var group: Array = cars.get_or_add(model, [])
		var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(lane.x, 0.05, lane.y))
		pose.basis = pose.basis.scaled_local(Vector3.ONE * KIT_SCALE_CAR)
		group.append(pose)


## True when a block may receive buildings.
static func _block_allowed(center: Vector2, radius: float, zone: String) -> bool:
	if not _inside_land(center, 18.0):
		return false
	if CORE_POCKET.has_point(center) or CORE_POCKET.grow(10.0).has_point(center):
		return false
	# Only drop whole blocks that sit well inside the river park belt; per-lot filtering
	# inside `_fill_block` keeps buildings hugging the green edge with minimal grey gap.
	if _near_river(center, GREEN_BELT - 16.0):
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
	var radius := 21.0 + rng.randf_range(0.0, 5.0)
	if _near_arterial(center) or _near_river(center, GREEN_BELT - 12.0) or not _inside_land(center, radius + 6.0):
		return false
	# Two overlapping organic lobes stay strictly inside the block perimeter.
	_poly_pad(groups, "grass", _disc_poly(center, radius), -0.038)
	_poly_pad(groups, "grass", _disc_poly(center + Vector2(radius * 0.45, -radius * 0.28),
			radius * 0.58), -0.038)
	_rect(groups, "plaza", center, Vector2(radius * 0.85, 4.0), rng.randf_range(0.0, TAU), -0.032)
	for g in 4:
		var angle := TAU * float(g) / 4.0 + rng.randf_range(-0.4, 0.4)
		var grove_at := center + Vector2(cos(angle), sin(angle)) * radius * rng.randf_range(0.35, 0.68)
		_add_tree_clump(rng, trees, tree_scales, grove_at, 4, 6.5)
	# A bench keeps a little individual scenery in the district.
	var bench := _make_box(Vector3(4.2, 0.9, 1.2), Vector3(center.x, 0.45, center.y - radius * 0.4),
			_mats["concrete_warm"], false)
	scenery.add_child(bench)
	return true


## Fills one block with a tightly packed lot grid.
static func _fill_block(targets: Node3D, zone: String, center: Vector2, usable: float,
		rot: float, rng: RandomNumberGenerator, landmark_height := 0.0) -> void:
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
			min_h = 85.0
			max_h = 235.0
	var cell := usable / float(cols)
	var cell_z := usable / float(rows)
	var landmark_placed := false
	for r in rows:
		for c in cols:
			var local := Vector2((float(c) + 0.5 - float(cols) * 0.5) * cell,
					(float(r) + 0.5 - float(rows) * 0.5) * cell_z)
			var at := center + _rot2(local, rot) + Vector2(rng.randf_range(-1.2, 1.2),
					rng.randf_range(-1.2, 1.2))
			if _near_arterial(at) or _near_river(at, GREEN_BELT + 6.0):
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
			var spec: String = kits[posmod(rng.randi(), kits.size())]
			if zone == "cbd":
				if landmark_height > 0.0 and not landmark_placed:
					landmark_placed = true
					height = landmark_height
					width *= 1.12
				else:
					# Varied skyline silhouette: high peaks in the middle, terraced shoulders toward edges.
					var radial := at.distance_to(CBD_CENTER) / maxf(CBD_HALF.x, CBD_HALF.y)
					height = lerpf(235.0, 82.0, clampf(radial * 1.35, 0.0, 1.0))
					height *= rng.randf_range(0.68, 1.18)
					if rng.randf() < 0.28:
						spec = CBD_PODIUMS[posmod(rng.randi(), CBD_PODIUMS.size())]
						height = rng.randf_range(18.0, 44.0)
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

## Places a natural multi-tree canopy clump (one hero canopy + satellite trees) while strictly
## excluding river water, seawalls, lakes and arterials.
static func _add_tree_clump(rng: RandomNumberGenerator, trees: Array[Transform3D],
		tree_scales: Array[float], center: Vector2, count: int, spread: float) -> void:
	for k in count:
		var offset := Vector2.ZERO if k == 0 else Vector2.from_angle(
				TAU * float(k) / float(maxi(count - 1, 1)) + rng.randf_range(-0.45, 0.45)) \
				* rng.randf_range(spread * 0.32, spread)
		var at := center + offset
		if not _tree_allowed(at):
			continue
		trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)),
				Vector3(at.x, 0.02, at.y)))
		var scale := rng.randf_range(1.18, 1.56) if k == 0 else rng.randf_range(0.74, 1.18)
		tree_scales.append(scale)


static func _build_green_scatter(rng: RandomNumberGenerator,
		trees: Array[Transform3D], tree_scales: Array[float]) -> void:
	# Dense clustered woodland groves along both river arms (safely back from the seawalls).
	for pair: Array in [[river_main(), RIVER_MAIN_HALF], [river_branch(), RIVER_BRANCH_HALF]]:
		var pts: PackedVector2Array = pair[0]
		var half: float = pair[1]
		for i in range(2, pts.size() - 2):
			var tangent := (pts[i + 1] - pts[i - 1]).normalized()
			var normal := Vector2(-tangent.y, tangent.x)
			for side: float in [-1.0, 1.0]:
				for c in 2:
					var offset := half + RIVER_STONE + rng.randf_range(14.0, GREEN_BELT - 8.0)
					var center := pts[i] + normal * offset * side + tangent * rng.randf_range(-12.0, 12.0)
					_add_tree_clump(rng, trees, tree_scales, center, rng.randi_range(3, 5), 8.5)
	# Dense lake park woodland clumps encircling the oval lake.
	for k in 68:
		var angle := TAU * float(k) / 68.0 + rng.randf_range(-0.08, 0.08)
		var radius := rng.randf_range(0.66, 0.96)
		var center := LAKE_CENTER + Vector2(cos(angle) * LAKE_RX * radius, sin(angle) * LAKE_RZ * radius)
		_add_tree_clump(rng, trees, tree_scales, center, rng.randi_range(3, 5), 9.0)
	# South-east green corner groves.
	var se: PackedVector2Array = zones()["se_green"]
	var se_clumps := 0
	for k in 450:
		if se_clumps >= 58:
			break
		var center := Vector2(rng.randf_range(240.0, 700.0), rng.randf_range(290.0, 700.0))
		if not _poly_contains(se, center) or not _tree_allowed(center):
			continue
		_add_tree_clump(rng, trees, tree_scales, center, rng.randi_range(3, 5), 9.5)
		se_clumps += 1
	# Street trees along the two arterials.
	for pts: PackedVector2Array in [_arterial_east(), _arterial_west()]:
		for i in range(4, pts.size() - 4, 3):
			var p := pts[i]
			if not _inside_land(p, 20.0) or _in_river(p):
				continue
			var tangent := (pts[i + 1] - pts[i - 1]).normalized()
			var normal := Vector2(-tangent.y, tangent.x)
			for side: float in [-1.0, 1.0]:
				var at := p + normal * (ARTERIAL_HALF + 7.5) * side
				if not _tree_allowed(at):
					continue
				trees.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0.0, TAU)),
						Vector3(at.x, 0.02, at.y)))
				tree_scales.append(rng.randf_range(0.75, 1.08))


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
		if key == "water":
			var bounds := Vector4(-LAND_HALF_X, LAND_NORTH, LAND_HALF_X * 2.0, LAND_SOUTH - LAND_NORTH)
			mesh.surface_set_material(0, CityNightLights.water_material(_water_depth_texture(), bounds))
		else:
			var source: Material = _mats[key]
			var detailed := key in ["urban", "residential", "campus", "mixed", "cbd", "grass",
					"shore", "seawall", "plaza", "white"]
			mesh.surface_set_material(0, CityNightLights.shadowed_surface_material(
					source, grain if (micro_ground and detailed) else null, key == "grass"))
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
	var base_top := -1.45 if half_width > 20.0 else -0.42 * (half_width / 709.0)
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
	node.kit_stretch_height = (style == "cbd" or slot.y > 70.0)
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
		asset: String = "", colors: Array[Color] = []) -> void:
	if transforms.is_empty():
		return
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = not colors.is_empty()
	batch.mesh = mesh
	batch.instance_count = transforms.size()
	for i in transforms.size():
		batch.set_instance_transform(i, transforms[i])
		if not colors.is_empty():
			batch.set_instance_color(i, colors[i])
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
	var large_cols: Array[Color] = []
	var small_cols: Array[Color] = []
	for i in transforms.size():
		var pose := transforms[i]
		var s: float = scales[i]
		var tint := TREE_FOLIAGE_TINTS[posmod(int(absf(pose.origin.x) * 3.0 + absf(pose.origin.z) * 5.0) + i,
				TREE_FOLIAGE_TINTS.size())]
		if s >= 1.12:
			large.append(Transform3D(pose.basis.scaled(Vector3.ONE * (s * KIT_SCALE_TREE)), pose.origin))
			large_cols.append(tint)
		else:
			small.append(Transform3D(pose.basis.scaled(Vector3.ONE * (s * KIT_SCALE_TREE * 1.15)),
					pose.origin))
			small_cols.append(tint)
	for pair: Array in [[PARK_TREES[0], large, large_cols], [PARK_TREES[1], small, small_cols]]:
		var spec: String = pair[0]
		var poses: Array[Transform3D] = pair[1]
		var cols: Array[Color] = pair[2]
		if poses.is_empty():
			continue
		var mesh := _kit_merged_mesh(spec)
		if mesh == null:
			continue
		_batch_mesh(parent, mesh, poses, spec, cols)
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


static func _build_road_prop_multimesh(parent: Node3D, props: Dictionary[String, Array]) -> void:
	for spec: String in props:
		var poses: Array[Transform3D] = []
		poses.assign(props[spec])
		var mesh := _kit_merged_mesh(spec)
		if mesh == null:
			continue
		_batch_mesh(parent, mesh, poses, spec)
		var node := parent.get_child(parent.get_child_count() - 1) as MultiMeshInstance3D
		if node != null and mesh.get_surface_count() > 0:
			if spec.begins_with("roads/light-"):
				node.material_override = CityNightLights.streetlamp_material(
						mesh.surface_get_material(0))
			else:
				node.material_override = CityNightLights.shadowed_surface_material(
						mesh.surface_get_material(0))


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
	_mats["shore"] = _simple_mat(Color(0.86, 0.84, 0.79), 0.88, 0.0)
	_mats["seawall"] = _simple_mat(Color(0.62, 0.61, 0.58), 0.92, 0.0)
	_mats["plaza"] = _simple_mat(Color(0.90, 0.89, 0.85), 0.9, 0.0)
	_mats["white"] = _simple_mat(Color(0.90, 0.90, 0.87), 0.72, 0.0)

	# Infrastructure.
	_mats["asphalt"] = _simple_mat(Color(0.31, 0.33, 0.36), 0.95, 0.0)
	_mats["viaduct"] = _simple_mat(Color(0.31, 0.33, 0.36), 0.95, 0.0)
	_mats["marking"] = _simple_mat(Color(0.90, 0.87, 0.74), 0.8, 0.0)
	_mats["bridge"] = _simple_mat(Color(0.76, 0.76, 0.74), 0.88, 0.0)
	_mats["bridge_rail"] = _simple_mat(Color(0.87, 0.86, 0.83), 0.82, 0.0)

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
