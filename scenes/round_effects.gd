extends Node3D

const DistrictExpansion := preload("res://scenes/district_expansion.gd")
const TEAL := Color("#69fbd6")
const AMBER := Color("#ffa64c")
const DUST := Color("#c7a47d")
## Darker tan for the ground shock ring, so the wave still reads on pale pavement.
const SHOCK := Color("#a8855f")
const SPLASH := Color("#e4f5fb")
const IMPACT_DRAW_DISTANCE := 175.0
## Footfall effects must keep up with the body: at 500 m the old flat 175 m cap
## dropped every dust burst and river splash the giant itself was standing in.
## The cull distance now follows the body height (a 100 m giant reaches 450 m,
## a 500 m giant 2,250 m) so its own landings always read on screen.
const FOOTFALL_REACH_PER_HEIGHT := 4.5
const FOOTPRINT_SHADER := preload("res://scenes/footprint.gdshader")
const FOOTPRINT_CAPACITY := 72
const FOOTPRINT_LIFETIME := 12.0
const FOOTPRINT_FADE := 4.5
const FOOTPRINT_OPACITY := 0.78
const MASK_CACHE_CAPACITY := 16
const MASK_SIZE := Vector2i(72, 144)
const BOX_MARGIN := 1.45
const PEBBLE_COUNT := 16
const PEBBLE_COLORS: Array[Color] = [
	Color("#776f64"), Color("#8e8579"), Color("#5b544c"), Color("#9c9284"),
]
const RIGHT_SOLE := [
	Vector2(-0.72, -0.83), Vector2(-0.29, -1.0), Vector2(0.57, -0.90),
	Vector2(1.0, -0.52), Vector2(0.88, -0.12), Vector2(0.66, 0.25),
	Vector2(0.63, 0.75), Vector2(0.38, 1.0), Vector2(-0.49, 0.94),
	Vector2(-0.74, 0.66), Vector2(-0.67, 0.19), Vector2(-1.0, -0.36)
]

var _sit_warnings: Dictionary[int, Node3D] = {}
var _footprint_root: Node3D
var _pebble_root: Node3D
var _footprint_mesh: BoxMesh
var _pebble_mesh: ArrayMesh
var _pebble_mat: StandardMaterial3D
var _footprints: Array[Footprint] = []
var _footprint_cursor := 0
var _sole_masks: Dictionary[PackedVector2Array, ImageTexture] = {}
var _dust_material: StandardMaterial3D
var _splash_material: StandardMaterial3D
var _dust_quad: QuadMesh
var _rng := RandomNumberGenerator.new()


class Footprint:
	var mesh: MeshInstance3D
	var material: ShaderMaterial
	var pebbles: MultiMeshInstance3D
	var half_extents: Vector2
	var outline: PackedVector2Array
	var left: bool
	var age := 0.0
	var opacity := 0.0


func _ready() -> void:
	set_physics_process(false)


func _physics_process(delta: float) -> void:
	var any_visible := false
	for mark in _footprints:
		if not mark.mesh.visible:
			continue
		mark.age += delta
		if mark.age >= FOOTPRINT_LIFETIME:
			mark.mesh.hide()
			mark.pebbles.hide()
			continue
		any_visible = true
		if mark.age > FOOTPRINT_LIFETIME - FOOTPRINT_FADE:
			mark.opacity = FOOTPRINT_OPACITY * (1.0 - smoothstep(
					FOOTPRINT_LIFETIME - FOOTPRINT_FADE, FOOTPRINT_LIFETIME, mark.age))
			mark.material.set_shader_parameter(&"opacity", mark.opacity)
			var sink := maxf(mark.opacity / FOOTPRINT_OPACITY, 0.001)
			mark.pebbles.scale = Vector3(1.0, sink, 1.0)
	if not any_visible:
		set_physics_process(false)


func footfall_effect(center: Vector3, yaw: float, sole_half_extents: Vector2, left: bool,
		height: float, is_player: bool, profile := PackedVector2Array()) -> void:
	var on_water := center.y <= 1.2 and DistrictExpansion.is_open_water(Vector2(center.x, center.z))
	if not on_water:
		_stamp_footprint(center, yaw, sole_half_extents, left, profile)
	var audio := get_node_or_null("/root/HarborAudio")
	if audio != null:
		audio.call("play_giant_footfall", center, height, is_player)
	# The player's own landings are never culled: a giant must always see the dust
	# its own foot threw up, whatever the camera arm happens to be.
	var camera := get_viewport().get_camera_3d()
	if camera and not is_player:
		var offset := camera.global_position - center
		var reach := footfall_reach(height) + maxf(sole_half_extents.x, sole_half_extents.y)
		if Vector2(offset.x, offset.z).length_squared() > reach * reach:
			return
	if on_water:
		_water_splash(center, yaw, sole_half_extents, height)
	else:
		_footfall_dust(center, yaw, sole_half_extents, height)


## Horizontal cull radius for a giant footfall, scaled by body height.
static func footfall_reach(height: float) -> float:
	return maxf(IMPACT_DRAW_DISTANCE, height * FOOTFALL_REACH_PER_HEIGHT)


## Light walking dust for human-stage giants: two small puffs at the feet on
## land, a faint ripple over open water, and no footprint decal. Cheap enough
## to fire on every walk step.
func human_footfall_effect(center: Vector3) -> void:
	var on_water := center.y <= 1.2 and DistrictExpansion.is_open_water(Vector2(center.x, center.z))
	var camera := get_viewport().get_camera_3d()
	if camera:
		var offset := camera.global_position - center
		var reach := IMPACT_DRAW_DISTANCE * 0.6
		if Vector2(offset.x, offset.z).length_squared() > reach * reach:
			return
	if _dust_material == null:
		_create_dust_material()
	var puff := Node3D.new()
	puff.name = "WalkDust"
	add_child(puff)
	puff.global_position = Vector3(center.x, maxf(center.y, 0.0) + 0.06, center.z)
	var tween := puff.create_tween().set_parallel().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	if on_water:
		var ring := _ring(puff, 0.35, 0.045, Color(SPLASH, 0.5))
		var ring_material: StandardMaterial3D = ring.material_override
		tween.tween_property(ring, "scale", Vector3(2.2, 1.0, 2.2), 0.4).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(ring_material, "albedo_color:a", 0.0, 0.4)
	else:
		var mat := _dust_material.duplicate() as StandardMaterial3D
		mat.albedo_color = Color(DUST, 0.4)
		for i in 2:
			var angle := float(i) * PI + _rng.randf_range(-0.4, 0.4)
			var direction := Vector3(cos(angle), 0.0, sin(angle))
			var cloud := MeshInstance3D.new()
			cloud.mesh = _dust_quad
			cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			cloud.material_override = mat.duplicate()
			cloud.scale = Vector3(0.16, 0.09, 1.0)
			cloud.position = direction * 0.08
			puff.add_child(cloud)
			var lifetime := _rng.randf_range(0.32, 0.45)
			tween.tween_property(cloud, "position", cloud.position + direction * 0.3 + Vector3.UP * 0.22, lifetime).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tween.tween_property(cloud, "scale", cloud.scale * 2.4, lifetime)
			tween.tween_property(cloud.material_override, "albedo_color:a", 0.0, lifetime)
	tween.chain().tween_callback(puff.queue_free)


func footprint_debug() -> Array[Dictionary]:
	var active: Array[Dictionary] = []
	for mark in _footprints:
		if mark.mesh.visible:
			active.append({
				"position": mark.mesh.global_position,
				"yaw": mark.mesh.global_rotation.y,
				"half_extents": mark.half_extents,
				"left": mark.left,
				"outline": mark.outline,
				"age": mark.age,
				"opacity": mark.opacity,
			})
	return active


func _stamp_footprint(center: Vector3, yaw: float, half_extents: Vector2, left: bool,
		profile: PackedVector2Array) -> void:
	if _footprint_root == null:
		_footprint_root = Node3D.new()
		_footprint_root.name = "Footprints"
		add_child(_footprint_root)
		_pebble_root = Node3D.new()
		_pebble_root.name = "FootprintPebbles"
		add_child(_pebble_root)
		_footprint_mesh = BoxMesh.new()
		_footprint_mesh.size = Vector3(2.0, 2.0, 2.0)
		_pebble_mesh = _build_pebble_mesh()
		_pebble_mat = StandardMaterial3D.new()
		_pebble_mat.vertex_color_use_as_albedo = true
		_pebble_mat.roughness = 0.94
		_pebble_mat.metallic = 0.0
	if _footprint_cursor == _footprints.size():
		var slot := Footprint.new()
		slot.mesh = MeshInstance3D.new()
		slot.mesh.name = "Footprint%02d" % (_footprint_cursor + 1)
		slot.mesh.mesh = _footprint_mesh
		slot.mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		slot.material = ShaderMaterial.new()
		slot.material.shader = FOOTPRINT_SHADER
		# Draw the print before transparent dust, shadows, and warning overlays.
		slot.material.render_priority = -10
		slot.mesh.material_override = slot.material
		_footprint_root.add_child(slot.mesh)
		var pebble_mm := MultiMesh.new()
		pebble_mm.transform_format = MultiMesh.TRANSFORM_3D
		pebble_mm.use_colors = true
		pebble_mm.mesh = _pebble_mesh
		pebble_mm.instance_count = PEBBLE_COUNT
		slot.pebbles = MultiMeshInstance3D.new()
		slot.pebbles.name = "Pebbles%02d" % (_footprint_cursor + 1)
		slot.pebbles.multimesh = pebble_mm
		slot.pebbles.material_override = _pebble_mat
		slot.pebbles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_pebble_root.add_child(slot.pebbles)
		_footprints.append(slot)
	var mark := _footprints[_footprint_cursor]
	_footprint_cursor = (_footprint_cursor + 1) % FOOTPRINT_CAPACITY
	var profile_height := clampf(0.28 + half_extents.length() * 0.035, 0.28, 0.95)
	var box_ext := half_extents * BOX_MARGIN
	mark.mesh.global_transform = Transform3D(
			Basis(Vector3.UP, yaw).scaled_local(Vector3(box_ext.x, profile_height, box_ext.y)), center)
	mark.half_extents = half_extents
	mark.left = left
	mark.outline = profile if profile.size() >= 3 else _fallback_sole(left)
	mark.age = 0.0
	mark.opacity = FOOTPRINT_OPACITY
	mark.material.set_shader_parameter(&"sole_mask", _sole_mask(mark.outline))
	mark.material.set_shader_parameter(&"side", -1.0 if left else 1.0)
	mark.material.set_shader_parameter(&"opacity", mark.opacity)
	mark.material.set_shader_parameter(&"box_margin", BOX_MARGIN)
	mark.material.set_shader_parameter(&"sun_dir", _current_sun_dir())
	mark.mesh.show()
	_place_rim_pebbles(mark, center, yaw, half_extents)
	set_physics_process(true)


func _current_sun_dir() -> Vector3:
	var sun := get_tree().root.find_child("Sun", true, false) as DirectionalLight3D if get_tree() != null else null
	if sun != null:
		return sun.global_transform.basis.z.normalized()
	return Vector3(-0.437, 0.669, 0.601)


func _place_rim_pebbles(mark: Footprint, center: Vector3, yaw: float, half_extents: Vector2) -> void:
	mark.pebbles.global_transform = Transform3D(Basis(Vector3.UP, yaw), center)
	mark.pebbles.scale = Vector3.ONE
	var mm := mark.pebbles.multimesh
	var n := mark.outline.size()
	var rock_unit := clampf(minf(half_extents.x, half_extents.y) * 0.13, 0.05, 1.25)
	for i in PEBBLE_COUNT:
		var t := float(i) / float(PEBBLE_COUNT) * float(n)
		var idx0 := int(floorf(t)) % n
		var idx1 := (idx0 + 1) % n
		var pt := mark.outline[idx0].lerp(mark.outline[idx1], t - floorf(t))
		var outward := pt.normalized() if pt.length_squared() > 0.0001 else Vector2.RIGHT
		var push := _rng.randf_range(0.05, 0.24)
		var local_xz := (pt + outward * push) * half_extents
		var sx := rock_unit * _rng.randf_range(0.65, 1.45)
		var sy := rock_unit * _rng.randf_range(0.38, 0.85)
		var sz := rock_unit * _rng.randf_range(0.65, 1.35)
		var b := Basis(Vector3.UP, _rng.randf_range(0.0, TAU)) \
				* Basis(Vector3.RIGHT, _rng.randf_range(-0.35, 0.35)) \
				* Basis.from_scale(Vector3(sx, sy, sz))
		mm.set_instance_transform(i, Transform3D(b, Vector3(local_xz.x, sy * 0.28, local_xz.y)))
		mm.set_instance_color(i, PEBBLE_COLORS[i % PEBBLE_COLORS.size()])
	mark.pebbles.show()


static func _build_pebble_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(0.08, 0.62, -0.05)
	var bot := Vector3(-0.04, -0.35, 0.04)
	var ring: Array[Vector3] = [
		Vector3(0.55, 0.05, 0.0),
		Vector3(0.32, 0.14, 0.48),
		Vector3(-0.28, 0.02, 0.52),
		Vector3(-0.58, 0.10, -0.08),
		Vector3(-0.24, 0.0, -0.52),
		Vector3(0.36, 0.12, -0.44),
	]
	for i in ring.size():
		var a := ring[i]
		var b := ring[(i + 1) % ring.size()]
		for tri: Array in [[a, b, top], [b, a, bot]]:
			var v0: Vector3 = tri[0]
			var v1: Vector3 = tri[1]
			var v2: Vector3 = tri[2]
			var nrm := (v1 - v0).cross(v2 - v0).normalized()
			for v: Vector3 in [v0, v1, v2]:
				st.set_normal(nrm)
				st.add_vertex(v)
	return st.commit()


func _fallback_sole(left: bool) -> PackedVector2Array:
	var outline := PackedVector2Array(RIGHT_SOLE)
	if left:
		for i in outline.size():
			outline[i] *= Vector2(-1.0, 1.0)
	return outline


func _sole_mask(outline: PackedVector2Array) -> ImageTexture:
	if _sole_masks.has(outline):
		return _sole_masks[outline]
	var w := MASK_SIZE.x
	var h := MASK_SIZE.y
	var sd_grid := PackedFloat32Array()
	sd_grid.resize(w * h)
	var heights := PackedFloat32Array()
	heights.resize(w * h)
	var n_pts := outline.size()
	for y in h:
		for x in w:
			var point := ((Vector2(x, y) + Vector2(0.5, 0.5)) / Vector2(w, h) * 2.0 - Vector2.ONE) * BOX_MARGIN
			var min_d_sq := INF
			for i in n_pts:
				var a := outline[i]
				var b := outline[(i + 1) % n_pts]
				var ab := b - a
				var denom := ab.length_squared()
				var t := clampf((point - a).dot(ab) / denom, 0.0, 1.0) if denom > 0.000001 else 0.0
				min_d_sq = minf(min_d_sq, point.distance_squared_to(a + ab * t))
			var d := sqrt(min_d_sq)
			var inside := Geometry2D.is_point_in_polygon(point, outline)
			var sd := -d if inside else d
			sd_grid[y * w + x] = sd
			# Height profile: -1.0 flat recessed floor, smooth bevel up to +0.38 displaced lip at sd=0.06, back to 0.0.
			var z_val := 0.0
			if sd < 0.02:
				z_val = lerpf(-1.0, 0.38, smoothstep(-0.15, 0.02, sd))
			elif sd < 0.24:
				z_val = 0.38 * (1.0 - smoothstep(0.05, 0.24, sd))
			heights[y * w + x] = z_val
	var mask := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var slope := 3.0
	for y in h:
		var ym := maxi(y - 1, 0)
		var yp := mini(y + 1, h - 1)
		for x in w:
			var xm := maxi(x - 1, 0)
			var xp := mini(x + 1, w - 1)
			var dx := (heights[y * w + xp] - heights[y * w + xm]) * 0.5
			var dy := (heights[yp * w + x] - heights[ym * w + x]) * 0.5
			var nrm := Vector3(-dx * slope, 1.0, -dy * slope).normalized()
			var sd := sd_grid[y * w + x]
			var cavity := smoothstep(0.03, -0.13, sd)
			var sd_enc := clampf(0.5 - sd * 0.9, 0.0, 1.0)
			mask.set_pixel(x, y, Color(nrm.x * 0.5 + 0.5, nrm.z * 0.5 + 0.5, cavity, sd_enc))
	mask.generate_mipmaps()
	var mask_texture := ImageTexture.create_from_image(mask)
	if _sole_masks.size() >= MASK_CACHE_CAPACITY:
		_sole_masks.erase(_sole_masks.keys()[0])
	_sole_masks[outline] = mask_texture
	return mask_texture


func _water_splash(center: Vector3, yaw: float, half_extents: Vector2, height: float) -> void:
	if _dust_material == null:
		_create_dust_material()
	if _splash_material == null:
		_splash_material = _dust_material.duplicate() as StandardMaterial3D
		_splash_material.albedo_color = Color(SPLASH, 0.72)
	var splash := Node3D.new()
	splash.name = "WaterSplash"
	splash.set_meta(&"harbor_effect", &"water_splash")
	add_child(splash)
	splash.global_position = Vector3(center.x, DistrictExpansion.WATER_Y + 0.05, center.z)
	splash.global_rotation.y = yaw
	var base_r := maxf(half_extents.x, half_extents.y) * 0.95
	var tween := splash.create_tween().set_parallel().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	# Two concentric wave crests: the leading one races out, the trailing one keeps
	# the river reading as disturbed long after the shoe has gone.
	var ring := _ring(splash, base_r, maxf(0.18, base_r * 0.10), Color(SPLASH, 0.85))
	var ring_mat := ring.material_override as StandardMaterial3D
	tween.tween_property(ring, "scale", Vector3(3.1, 1.0, 3.1), 0.62).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	tween.tween_property(ring_mat, "albedo_color:a", 0.0, 0.62)
	var crest := _ring(splash, base_r * 0.62, maxf(0.10, base_r * 0.055), Color(SPLASH, 0.6))
	var crest_mat := crest.material_override as StandardMaterial3D
	tween.tween_property(crest, "scale", Vector3(2.3, 1.0, 2.3), 0.9).set_delay(0.10).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(crest_mat, "albedo_color:a", 0.0, 0.9).set_delay(0.10)
	var size := clampf(maxf(height * 0.055, base_r * 0.22), 0.10,
			maxf(10.0, base_r * 0.85))
	# Radial fan: twelve puffs thrown out low and fast, then three tall plume jets that
	# carry the column the old six-puff splash never had.
	for i in 12:
		var angle := float(i) * TAU / 12.0 + _rng.randf_range(-0.18, 0.18)
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var puff := MeshInstance3D.new()
		puff.mesh = _dust_quad
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := _splash_material.duplicate() as StandardMaterial3D
		mat.albedo_color = Color(SPLASH, _rng.randf_range(0.6, 0.82))
		puff.material_override = mat
		puff.scale = Vector3(size * 0.85, size * _rng.randf_range(0.55, 0.95), 1.0)
		puff.position = Vector3(direction.x * half_extents.x * 0.7, size * 0.2,
				direction.z * half_extents.y * 0.7)
		splash.add_child(puff)
		var end := puff.position + direction * size * _rng.randf_range(1.4, 2.5) + Vector3.UP * size * _rng.randf_range(1.1, 2.0)
		var lifetime := _rng.randf_range(0.55, 0.85)
		tween.tween_property(puff, "position", end, lifetime).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tween.tween_property(puff, "scale", puff.scale * 2.5, lifetime)
		tween.tween_property(puff.material_override, "albedo_color:a", 0.0, lifetime).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	for i in 3:
		var angle := float(i) * TAU / 3.0 + 0.5
		var direction := Vector3(cos(angle), 0.0, sin(angle)) * half_extents.length() * 0.16
		var jet := MeshInstance3D.new()
		jet.mesh = _dust_quad
		jet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var jet_mat := _splash_material.duplicate() as StandardMaterial3D
		jet_mat.albedo_color = Color(SPLASH, 0.9)
		jet.material_override = jet_mat
		jet.scale = Vector3(size * 0.55, size * 0.9, 1.0)
		jet.position = Vector3(direction.x, size * 0.3, direction.z)
		splash.add_child(jet)
		var rise := _rng.randf_range(0.7, 1.0)
		tween.tween_property(jet, "position",
				jet.position + direction * size * 0.8 + Vector3.UP * size * _rng.randf_range(2.6, 4.2),
				rise).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tween.tween_property(jet, "scale", jet.scale * Vector3(2.1, 1.6, 1.0), rise)
		tween.tween_property(jet_mat, "albedo_color:a", 0.0, rise).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.chain().tween_callback(splash.queue_free)


func _footfall_dust(center: Vector3, yaw: float, half_extents: Vector2, height: float) -> void:
	if _dust_material == null:
		_create_dust_material()
	var burst := Node3D.new()
	burst.name = "FootfallDust"
	# Stable tag: duplicate names are renumbered by the scene tree, the meta is not.
	burst.set_meta(&"harbor_effect", &"footfall_dust")
	add_child(burst)
	burst.global_position = center
	burst.global_rotation.y = yaw
	var tween := burst.create_tween().set_parallel().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	# The cap rides the foot as well: a 500 m sole is ~37 m across, so a flat 9 m
	# ceiling shrank its dust into a smudge. Small giants keep the same look.
	var sole := maxf(half_extents.x, half_extents.y)
	# Dust body: tall enough to reach a giant's knee and wide enough to be read from
	# the third-person arm, so a 100-500 m step lands like a dropped building.
	var size := clampf(maxf(height * 0.075, sole * 0.42), 0.08, maxf(13.0, sole * 1.25))
	# 1) Ground shock ring: a flat pressure wave that races out from under the sole.
	# This is what makes a heavy step read as weight instead of a puff of smoke.
	var ring_radius := maxf(sole * 1.15, size * 0.6)
	var wave := _ring(burst, ring_radius, maxf(0.09, ring_radius * 0.13), Color(SHOCK, 0.95))
	var wave_mat := wave.material_override as StandardMaterial3D
	var wave_time := 0.36 + 0.26 * clampf(size / 22.0, 0.0, 1.0)
	tween.tween_property(wave, "scale", Vector3(4.2, 1.0, 4.2), wave_time) \
			.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
	tween.tween_property(wave_mat, "albedo_color:a", 0.0, wave_time)
	var chase := _ring(burst, ring_radius * 0.55, maxf(0.06, ring_radius * 0.07), Color(SHOCK, 0.7))
	var chase_mat := chase.material_override as StandardMaterial3D
	var chase_time := wave_time * 1.7
	tween.tween_property(chase, "scale", Vector3(2.7, 1.0, 2.7), chase_time) \
			.set_delay(wave_time * 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(chase_mat, "albedo_color:a", 0.0, chase_time).set_delay(wave_time * 0.3)
	# 2) Skirt: puffs thrown flat and fast along the ground, the dust that rolls out
	# from under the shoe.
	for i in 10:
		var angle := float(i) * TAU / 10.0 + _rng.randf_range(-0.16, 0.16)
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var puff := _dust_puff(burst, Vector3(direction.x * half_extents.x * 0.86, size * 0.1,
				direction.z * half_extents.y * 0.86), Vector3(size, size * _rng.randf_range(0.3, 0.46), 1.0), 0.82)
		var end := puff.position + direction * size * _rng.randf_range(2.4, 3.9) + Vector3.UP * size * 0.45
		var lifetime := _rng.randf_range(0.78, 1.08)
		tween.tween_property(puff, "position", end, lifetime).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tween.tween_property(puff, "scale", puff.scale * 3.2, lifetime)
		tween.tween_property(puff.material_override, "albedo_color:a", 0.0, lifetime).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	# 3) Column: a taller, denser multi-layer cloud that keeps hanging in the air
	# after the ring has gone, so every step leaves a body-sized plume.
	for i in 10:
		var angle := float(i) * TAU / 10.0 + 0.37 + _rng.randf_range(-0.2, 0.2)
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var puff := _dust_puff(burst, Vector3(direction.x * half_extents.x * 0.45,
				size * _rng.randf_range(0.25, 0.5), direction.z * half_extents.y * 0.45),
				Vector3(size * 0.95, size * _rng.randf_range(0.55, 0.9), 1.0), 0.88)
		var end := puff.position + direction * size * _rng.randf_range(1.0, 2.1) \
				+ Vector3.UP * size * _rng.randf_range(1.8, 3.2)
		var lifetime := _rng.randf_range(1.3, 1.8)
		tween.tween_property(puff, "position", end, lifetime).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tween.tween_property(puff, "scale", puff.scale * 3.6, lifetime)
		tween.tween_property(puff.material_override, "albedo_color:a", 0.0, lifetime).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	# 4) Chips: rubble kicked out of the sole print, thrown out and up on a real arc.
	_place_rubble_chips(burst, half_extents, height, size)
	tween.chain().tween_callback(burst.queue_free)


## One billboard dust puff with its own material copy so its alpha can fade alone.
func _dust_puff(at: Node3D, position: Vector3, puff_scale: Vector3, opacity: float) -> MeshInstance3D:
	var puff := MeshInstance3D.new()
	puff.mesh = _dust_quad
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := _dust_material.duplicate() as StandardMaterial3D
	material.albedo_color = Color(DUST, opacity)
	puff.material_override = material
	puff.scale = puff_scale
	puff.position = position
	at.add_child(puff)
	return puff


## Rubble chips thrown out of the print: each one gets its own tween so it can fly
## out, peak and fall back instead of sliding along a straight line. Chip size and
## throw distance follow the sole, so a 500 m shoe kicks boulders, not gravel.
func _place_rubble_chips(at: Node3D, half_extents: Vector2, height: float, size: float) -> void:
	if _pebble_mesh == null:
		_pebble_mesh = _build_pebble_mesh()
	var unit := clampf(minf(half_extents.x, half_extents.y) * 0.22, 0.15, maxf(3.4, height * 0.008))
	for i in 11:
		var angle := float(i) * TAU / 11.0 + _rng.randf_range(-0.3, 0.3)
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var chip := _mesh(at, _pebble_mesh,
				Vector3(direction.x * half_extents.x * 0.7, unit * 0.4, direction.z * half_extents.y * 0.7),
				PEBBLE_COLORS[i % PEBBLE_COLORS.size()])
		var spin := Vector3(_rng.randf_range(2.0, 7.0), _rng.randf_range(2.0, 7.0), _rng.randf_range(2.0, 7.0))
		chip.scale = Vector3.ONE * unit * _rng.randf_range(0.7, 1.5)
		chip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var throw_out := size * _rng.randf_range(1.2, 2.6)
		var apex := chip.position + direction * throw_out * 0.55 + Vector3.UP * size * _rng.randf_range(0.45, 1.05)
		var landing := chip.position + direction * throw_out + Vector3.DOWN * size * 0.02
		var rise := _rng.randf_range(0.16, 0.30)
		var fall := _rng.randf_range(0.28, 0.5)
		var chip_tween := chip.create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
		chip_tween.tween_property(chip, "position", apex, rise).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		chip_tween.tween_property(chip, "position", landing, fall).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		chip_tween.parallel().tween_property(chip, "rotation", spin, rise + fall)
		chip_tween.tween_callback(chip.queue_free)


func _create_dust_material() -> void:
	var texture_size := 48
	var cloud := Image.create_empty(texture_size, texture_size, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.12
	for y in texture_size:
		for x in texture_size:
			var point := Vector2(x, y) / float(texture_size - 1) * 2.0 - Vector2.ONE
			var breakup := 0.72 + noise.get_noise_2d(x, y) * 0.6
			var opacity := (1.0 - smoothstep(0.05, 1.0, point.length())) * breakup
			cloud.set_pixel(x, y, Color(1.0, 1.0, 1.0, opacity))
	cloud.generate_mipmaps()
	_dust_quad = QuadMesh.new()
	_dust_material = StandardMaterial3D.new()
	_dust_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_dust_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_dust_material.billboard_keep_scale = true
	_dust_material.albedo_color = Color(DUST, 0.63)
	_dust_material.albedo_texture = ImageTexture.create_from_image(cloud)
	_dust_material.roughness = 1.0


func sit_warn(center: Vector3, radius: float, giant_index: int) -> void:
	var warning: Node3D = _sit_warnings.get(giant_index)
	if warning == null:
		warning = Node3D.new()
		warning.name = "SitWarning" if giant_index == 0 else "SitWarning%d" % (giant_index + 1)
		add_child(warning)
		_ring(warning, radius, maxf(0.10, radius * 0.025), Color(AMBER, 0.95))
		_disc(warning, radius, 0.05, Color(AMBER, 0.18))
		var sweep := _ring(warning, radius * 0.97, maxf(0.06, radius * 0.012), Color("#ffe0a3"))
		var tween := sweep.create_tween().set_loops()
		tween.tween_property(sweep, "scale", Vector3.ONE, 0.75).from(Vector3(0.3, 1.0, 0.3))
		warning.set_meta(&"sweep", sweep)
		_sit_warnings[giant_index] = warning
	warning.position = Vector3(center.x, 0.02, center.z)


func sit_warn_end(giant_index: int) -> void:
	if _sit_warnings.has(giant_index):
		var warning: Node3D = _sit_warnings[giant_index]
		remove_child(warning)
		warning.queue_free()
		_sit_warnings.erase(giant_index)


func impact(center: Vector3, yaw: float, radii: Vector2, shattered: bool, heavy: bool, height_scale := 1.0) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera:
		var offset := camera.global_position - center
		var reach := IMPACT_DRAW_DISTANCE + maxf(radii.x, radii.y)
		if Vector2(offset.x, offset.z).length_squared() > reach * reach:
			return
	var burst := Node3D.new()
	burst.position = center
	burst.rotation.y = yaw
	burst.scale = Vector3(radii.x, height_scale, radii.y)
	add_child(burst)
	var wave := _ring(burst, 0.5, 0.09, Color(Color("#ffe0a3"), 1.0 if heavy else 0.6))
	var wave_material: StandardMaterial3D = wave.material_override
	var tween := burst.create_tween().set_parallel()
	tween.tween_property(wave, "scale", Vector3(3.0, 0.5, 3.0), 0.38)
	tween.tween_property(wave_material, "albedo_color:a", 0.0, 0.40)
	var rng := RandomNumberGenerator.new()
	var dust_mesh := SphereMesh.new()
	dust_mesh.radial_segments = 7
	dust_mesh.rings = 3
	var puff_count := 9 if heavy else 4
	if shattered:
		puff_count += 6
	for i in puff_count:
		var angle := rng.randf_range(0.0, TAU)
		var direction := Vector3(cos(angle), 0, sin(angle))
		var puff := _mesh(burst, dust_mesh, direction * rng.randf_range(0.08, 0.55), Color(DUST, 0.56))
		puff.scale = Vector3.ONE * rng.randf_range(0.35, 0.65)
		tween.tween_property(puff, "position", puff.position + direction * rng.randf_range(0.6, 1.25)
				+ Vector3.UP * rng.randf_range(0.7, 1.8), 0.75).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(puff, "scale", puff.scale * 2.7, 0.75)
		tween.tween_property(puff.material_override, "albedo_color:a", 0.0, 0.75)
	if shattered:
		var chip_mesh := BoxMesh.new()
		chip_mesh.size = Vector3(0.34, 0.26, 0.42)
		for i in 7:
			var angle := rng.randf_range(0.0, TAU)
			var direction := Vector3(cos(angle), 0, sin(angle))
			var chip := _mesh(burst, chip_mesh, direction * 0.4, Color("#857564"))
			var apogee := chip.position + direction * 0.7 + Vector3.UP * rng.randf_range(0.5, 2.2)
			tween.tween_property(chip, "position", apogee, 0.3).set_ease(Tween.EASE_OUT)
			tween.tween_property(chip, "position", direction * 1.6, 0.35).from(apogee).set_delay(0.30)
			tween.tween_property(chip, "rotation", Vector3(3.0, angle, 2.1), 0.64)
	tween.chain().tween_callback(burst.queue_free)


func _ring(at: Node3D, radius: float, thickness: float, color: Color) -> MeshInstance3D:
	var ring := TorusMesh.new()
	ring.inner_radius = radius - thickness
	ring.outer_radius = radius
	ring.rings = 64
	ring.ring_segments = 8
	return _mesh(at, ring, Vector3(0, 0.023, 0), color)


func _disc(at: Node3D, radius: float, elevation: float, color: Color) -> void:
	var disc := CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = 0.015
	disc.radial_segments = 64
	_mesh(at, disc, Vector3.UP * elevation, color)


func _mesh(at: Node3D, mesh: Mesh, position: Vector3, color: Color) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.position = position
	at.add_child(instance)
	return instance
