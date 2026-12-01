extends Node3D
## Three-layer MultiMesh renderer for every destructible kit building.
##
## One MultiMesh node per building used to mean ~1,600 draw calls and a 300 m cull that
## hid most of the harbour. This node instead draws the whole map from three layers:
##
##   near   detailed kit mesh, one MultiMesh per kit spec, only the buildings inside
##          `NEAR_RADIUS` of the camera (refilled when the camera moves)
##   far    `low-detail-building-*` proxies (86-378 faces) + one box proxy, one MultiMesh
##          per proxy for every building outside `NEAR_RADIUS`, shadows off
##   ruin   one shared flat rubble pile for every collapsed building, shadows off
##
## Hidden slots use zero scale to collapse the mesh to a point. The original building
## node still drives the collapse animation and the walkable rubble.
## `cracked` buildings are tinted through the per-instance colour instead of a material
## overlay, which costs nothing.

const CityNightLights := preload("res://scenes/city_night_lights.gd")
const MIN_NEAR_RADIUS := 280.0
const MAX_NEAR_RADIUS := 680.0
const NEAR_HEIGHT_KNEE := 35.0
const NEAR_HEIGHT_SLOPE := 1.85
## The near/far split is refreshed after the camera moves this far (metres) or the
## height-derived near radius shifts by more than this fraction.
const REFILL_STEP := 40.0
const REFILL_RADIUS_RATIO := 0.10
const LOW_DETAIL_PROXIES: PackedStringArray = [
	"commercial/low-detail-building-a",
	"commercial/low-detail-building-d",
	"commercial/low-detail-building-f",
	"commercial/low-detail-building-h",
]
const BOX_PROXY := "proxy/box"
const CRACK_TINT := Color(0.52, 0.42, 0.36)
const HIDDEN_TRANSFORM := Transform3D(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)

## node -> entry index
var _index_of: Dictionary = {}
var _entries: Array[Dictionary] = []
## spec -> MultiMeshInstance3D (near layer, one per kit model family)
var _near_nodes: Dictionary = {}
## proxy id -> MultiMeshInstance3D (far layer)
var _far_nodes: Dictionary = {}
var _ruin_node: MultiMeshInstance3D
var _ruin_mesh: ArrayMesh
var _ruins: Array[int] = []
var _last_refill := Vector2(INF, INF)
var _last_radius := -1.0
var _near_radius := MIN_NEAR_RADIUS
var _refills := 0
var _refill_us := 0


## Near detail radius scales with camera altitude above ground so high/giant views keep
## detailed meshes well past the giant's torso while street-level stays capped at 280 m.
static func near_radius_for(camera_pos: Vector3) -> float:
	var cam_y := maxf(camera_pos.y, 0.0)
	return clampf(MIN_NEAR_RADIUS + maxf(cam_y - NEAR_HEIGHT_KNEE, 0.0) * NEAR_HEIGHT_SLOPE,
			MIN_NEAR_RADIUS, MAX_NEAR_RADIUS)


func current_near_radius() -> float:
	return _near_radius


func prepare(targets: Node3D) -> void:
	var detail_cache: Dictionary = {}
	var palette_cache: Dictionary = {}
	var proxy_raw: Dictionary = {}
	for proxy: String in LOW_DETAIL_PROXIES:
		proxy_raw[proxy] = _normalized_proxy(proxy)
	proxy_raw[BOX_PROXY] = _box_proxy()
	for node in targets.get_children():
		if not (node is Node3D) or not node.get("batched"):
			continue
		var spec: String = node.call(&"batch_spec")
		if spec == "":
			continue
		node.set(&"batch", self)
		if not detail_cache.has(spec):
			detail_cache[spec] = node.call(&"batch_detail_mesh")
			if detail_cache[spec] == null:
				detail_cache[spec] = _box_proxy()
			palette_cache[spec] = _extract_spec_palette(detail_cache[spec])
		var proxy: String = node.call(&"batch_proxy")
		var palette: Dictionary = palette_cache[spec]
		var variation := 0.90 + 0.18 * (float(posmod(
				int(absf(node.position.x) * 7.0 + absf(node.position.z) * 13.0), 7)) / 6.0)
		var wall_col: Color = palette["wall"] * variation
		wall_col.a = 1.0
		var roof_col: Color = palette["roof"] * variation
		roof_col.a = 1.0
		var style := String(node.get(&"procedural_style"))
		var win_density := 0.45 if style == "residential" else 1.0
		var entry := {
			"node": node,
			"spec": spec,
			"proxy": proxy,
			"position": node.global_position,
			"basis": node.global_transform.basis.orthonormalized(),
			"footprint": node.footprint,
			"color": wall_col,
			"roof_color": roof_col,
			"window_density": win_density,
			"ruin_color": node.ruin_color,
			"alive": true,
			"cracked": false,
			"near_slot": -1,
			"far_slot": -1,
		}
		_index_of[node] = _entries.size()
		_entries.append(entry)
	for spec: String in detail_cache:
		_near_nodes[spec] = _make_layer("Near_%s" % spec.get_slice("/", -1), detail_cache[spec], true, false)
	# The far layer keeps one permanent slot per building: it is written once here and only
	# toggled when a building crosses into the near radius or falls, so a refill never has to
	# rewrite a thousand proxies.
	var far_counts: Dictionary = {}
	for i in _entries.size():
		var entry: Dictionary = _entries[i]
		var proxy: String = entry["proxy"]
		var slot: int = far_counts.get(proxy, 0)
		far_counts[proxy] = slot + 1
		entry["far_slot"] = slot
		entry["far_zeroed"] = false
	for proxy: String in proxy_raw:
		var node := _make_layer("Far_%s" % String(proxy).get_slice("/", -1), proxy_raw[proxy], true, true)
		node.multimesh.instance_count = far_counts.get(proxy, 0)
		_far_nodes[proxy] = node
	for i in _entries.size():
		var entry: Dictionary = _entries[i]
		_write_far(entry, false)
	_ruin_mesh = _rubble_proxy()
	_ruin_node = _make_layer("Ruins", _ruin_mesh, true, false)
	_refill(Vector2(0.0, 0.0), true, MIN_NEAR_RADIUS)


func _make_layer(node_name: String, mesh: Mesh, colors: bool, custom_data := false) -> MultiMeshInstance3D:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = colors
	batch.use_custom_data = custom_data
	batch.mesh = mesh
	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	instance.multimesh = batch
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.set_meta(&"asset", "building/" + node_name)
	add_child(instance)
	return instance


# ---------------------------------------------------------------------------
# Streaming the near/far split
# ---------------------------------------------------------------------------

## Called by `district.gd` every cull tick with the live camera position.
func update_for_camera(at: Vector3) -> void:
	var flat := Vector2(at.x, at.z)
	var radius := near_radius_for(at)
	var moved := _last_refill.distance_squared_to(flat) >= REFILL_STEP * REFILL_STEP
	var radius_changed := _last_radius <= 0.0 \
			or absf(radius - _last_radius) / _last_radius >= REFILL_RADIUS_RATIO
	if not moved and not radius_changed:
		return
	_refill(flat, false, radius)


func _refill(flat: Vector2, force: bool, radius := -1.0) -> void:
	var target_radius := radius if radius > 0.0 else _near_radius
	var moved := _last_refill.distance_squared_to(flat) >= REFILL_STEP * REFILL_STEP
	var radius_changed := _last_radius <= 0.0 \
			or absf(target_radius - _last_radius) / _last_radius >= REFILL_RADIUS_RATIO
	if not force and not moved and not radius_changed:
		return
	var begin := Time.get_ticks_usec()
	_last_refill = flat
	_near_radius = target_radius
	_last_radius = target_radius
	var near_sq := _near_radius * _near_radius
	var near_lists: Dictionary = {}
	for i in _entries.size():
		var entry: Dictionary = _entries[i]
		entry["near_slot"] = -1
		if not entry["alive"]:
			continue
		var offset: Vector2 = Vector2(entry["position"].x, entry["position"].z) - flat
		if offset.length_squared() <= near_sq:
			var list: Array = near_lists.get_or_add(entry["spec"], [])
			list.append(i)
	for spec: String in _near_nodes:
		var node: MultiMeshInstance3D = _near_nodes[spec]
		_fill_near(node, near_lists.get(spec, []))
	for i in _entries.size():
		var entry: Dictionary = _entries[i]
		var zeroed: bool = (not entry["alive"]) or entry["near_slot"] >= 0
		if zeroed != entry["far_zeroed"]:
			_write_far(entry, zeroed)
	_refills += 1
	_refill_us += Time.get_ticks_usec() - begin


func _fill_near(node: MultiMeshInstance3D, indices: Array) -> void:
	var mm := node.multimesh
	node.set_meta(&"live", indices.size())
	mm.instance_count = indices.size()
	for slot in indices.size():
		var entry: Dictionary = _entries[indices[slot]]
		entry["near_slot"] = slot
		mm.set_instance_transform(slot, _instance_transform(entry, false))
		mm.set_instance_color(slot, CRACK_TINT if entry["cracked"] else Color.WHITE)


## Writes (or clears) the permanent far slot of one building.
func _write_far(entry: Dictionary, zeroed: bool) -> void:
	entry["far_zeroed"] = zeroed
	var node: MultiMeshInstance3D = _far_nodes[entry["proxy"]]
	var slot: int = entry["far_slot"]
	if slot >= node.multimesh.instance_count:
		return
	if zeroed:
		node.multimesh.set_instance_transform(slot, HIDDEN_TRANSFORM)
		return
	node.multimesh.set_instance_transform(slot, _instance_transform(entry, true))
	var cracked: bool = entry["cracked"]
	node.multimesh.set_instance_color(slot, CRACK_TINT if cracked else entry["color"])
	var roof: Color = (entry["roof_color"] as Color) * (CRACK_TINT if cracked else Color.WHITE)
	var density: float = entry["window_density"]
	node.multimesh.set_instance_custom_data(slot, Color(roof.r, roof.g, roof.b, -density if cracked else density))


func _instance_transform(entry: Dictionary, proxy: bool) -> Transform3D:
	var node: Node3D = entry["node"]
	var footprint: Vector3 = node.get(&"footprint")
	var basis: Basis = entry["basis"]
	var position: Vector3 = entry["position"]
	if proxy:
		# The proxy meshes are baked into a unit box: x/z in [-0.5, 0.5], y in [0, 1].
		var scale := Vector3(maxf(footprint.x, 0.05), maxf(footprint.y, 0.05),
				maxf(footprint.z, 0.05))
		return Transform3D(basis * Basis.from_scale(scale), position)
	return Transform3D(basis, position) * (node.call(&"batch_instance_local") as Transform3D)


# ---------------------------------------------------------------------------
# Damageable callbacks
# ---------------------------------------------------------------------------

func set_hidden(node: Node3D, hidden: bool) -> void:
	var entry: Dictionary = _entry(node)
	if entry.is_empty() or entry["alive"] == not hidden:
		return
	entry["alive"] = not hidden
	if hidden:
		_clear_slot(entry, "near_slot")
		_write_far(entry, true)
	else:
		_write_far(entry, entry["near_slot"] >= 0)
		_refill(_last_refill, true)


func set_cracked(node: Node3D, cracked: bool) -> void:
	var entry: Dictionary = _entry(node)
	if entry.is_empty() or entry["cracked"] == cracked:
		return
	entry["cracked"] = cracked
	_tint_slot(entry, "near_slot", Color.WHITE if not cracked else CRACK_TINT)
	if not entry["far_zeroed"]:
		_write_far(entry, false)


func show_ruin(node: Node3D) -> void:
	var entry: Dictionary = _entry(node)
	if entry.is_empty():
		return
	var index: int = _index_of[node]
	if not _ruins.has(index):
		_ruins.append(index)
	_refill_ruins()


func clear_ruin(node: Node3D) -> void:
	var entry: Dictionary = _entry(node)
	if entry.is_empty():
		return
	var index: int = _index_of[node]
	var at := _ruins.find(index)
	if at >= 0:
		_ruins.remove_at(at)
	_refill_ruins()


func _refill_ruins() -> void:
	var mm := _ruin_node.multimesh
	mm.instance_count = _ruins.size()
	for slot in _ruins.size():
		var entry: Dictionary = _entries[_ruins[slot]]
		var footprint: Vector3 = entry["node"].get(&"footprint")
		var position: Vector3 = entry["position"]
		# Pile height matches the walkable ruin-floor peak (max 2.6 m) instead of
		# scaling with the fallen building, and each pile gets its own stable yaw
		# so neighbouring ruins never read as copies.
		var height := clampf(footprint.y * 0.11, 0.6, 2.6)
		var seed_val := int(absf(position.x * 53.0 + position.z * 97.0)) + 13
		var yaw := fposmod(float(seed_val % 6283) / 1000.0, TAU)
		var facing: Basis = entry["basis"]
		var basis := facing * Basis(Vector3.UP, yaw) \
				* Basis.from_scale(Vector3(
						maxf(footprint.x, 0.2),
						maxf(height / 0.6, 0.25),
						maxf(footprint.z, 0.2)))
		mm.set_instance_transform(slot, Transform3D(basis, position))
		mm.set_instance_color(slot, entry["ruin_color"])


func _entry(node: Node3D) -> Dictionary:
	if not _index_of.has(node):
		return {}
	return _entries[_index_of[node]]


func _clear_slot(entry: Dictionary, key: String) -> void:
	var slot: int = entry[key]
	if slot < 0:
		return
	var node: MultiMeshInstance3D = _near_nodes[entry["spec"]] if key == "near_slot" \
			else _far_nodes[entry["proxy"]]
	if slot < node.multimesh.instance_count:
		node.multimesh.set_instance_transform(slot, HIDDEN_TRANSFORM)
	entry[key] = -1


func _tint_slot(entry: Dictionary, key: String, color: Color) -> void:
	var slot: int = entry[key]
	if slot < 0:
		return
	var node: MultiMeshInstance3D = _near_nodes[entry["spec"]] if key == "near_slot" \
			else _far_nodes[entry["proxy"]]
	if slot < node.multimesh.instance_count:
		node.multimesh.set_instance_color(slot, color)


# ---------------------------------------------------------------------------
# Proxy meshes (baked to a unit box so one MultiMesh can scale per instance)
# ---------------------------------------------------------------------------

func _normalized_proxy(spec: String) -> ArrayMesh:
	var scene := load("res://assets/kenney/%s.glb" % spec) as PackedScene
	if scene == null:
		return _box_proxy()
	var parts: Array = []
	var bounds := AABB()
	var first := true
	var prototype := scene.instantiate() as Node3D
	for part: MeshInstance3D in prototype.find_children("*", "MeshInstance3D", true, false):
		if part.mesh == null:
			continue
		var place := _transform_within(part, prototype)
		parts.append([part.mesh, place])
		var box: AABB = place * part.mesh.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
	prototype.free()
	if parts.is_empty():
		return _box_proxy()
	var size := Vector3(maxf(bounds.size.x, 0.0001), maxf(bounds.size.y, 0.0001),
			maxf(bounds.size.z, 0.0001))
	var normalize := Transform3D(
			Basis.IDENTITY.scaled(Vector3(1.0 / size.x, 1.0 / size.y, 1.0 / size.z)),
			Vector3(-bounds.position.x / size.x, -bounds.position.y / size.y, -bounds.position.z / size.z))
	return merge_parts(parts, normalize, true)


func _box_proxy() -> ArrayMesh:
	# A flat-topped box, not a gabled prism: seen straight down from the tabletop camera
	# the two roof slopes used to shade one another and the massing vanished into the
	# block pads. A flat cap keeps every far building readable from the aerial view and
	# costs four fewer triangles per instance.
	var material: Material = CityNightLights.far_box_material()
	var body := BoxMesh.new()
	body.material = material
	body.size = Vector3.ONE
	var parts: Array = [[body, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0))]]
	return merge_parts(parts, Transform3D(), true)


## Flat, haphazard rubble: overlapping low debris slabs, chunks and long beams
## poking out of the pile — never the old smooth cone mound, and never a flat
## square plate under it. Every piece stays inside the inscribed circle of the
## original footprint (unit radius 0.5), so the pile keeps a ragged silhouette
## and never spills onto the street. Peaks stay near unit 0.6 so `_refill_ruins`
## can match the visual height to the walkable ruin-floor heightmap.
func _rubble_proxy() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261125
	var parts: Array = []
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 1.0, 1.0)
	# Lower blanket: wide, flat slabs at varied yaws. The union is lumpy and
	# rounded off; the old 1 x 1 pad instead gave the pile a hard right-angled
	# square edge that read as a plate sitting on the road.
	for i in 10:
		var slab := BoxMesh.new()
		slab.material = material
		var width := rng.randf_range(0.34, 0.62)
		var depth := rng.randf_range(0.30, 0.58)
		slab.size = Vector3(width, rng.randf_range(0.06, 0.15), depth)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) \
				* Basis(Vector3.RIGHT, rng.randf_range(-0.09, 0.09)) \
				* Basis(Vector3.BACK, rng.randf_range(-0.09, 0.09))
		# Keep the rotated slab's outer corner inside the base square.
		var room := maxf(0.5 - Vector2(width, depth).length() * 0.5, 0.0)
		var angle := TAU * float(i) / 10.0 + rng.randf_range(-0.5, 0.5)
		var radius := rng.randf_range(0.0, room)
		var pos := Vector3(cos(angle) * radius, slab.size.y * 0.5, sin(angle) * radius)
		parts.append([slab, Transform3D(basis, pos)])
	# Scattered tilted chunks with random rotation and scale.
	for i in 10:
		var chunk := BoxMesh.new()
		chunk.material = material
		var span := Vector2(rng.randf_range(0.16, 0.40), rng.randf_range(0.16, 0.38))
		chunk.size = Vector3(span.x, rng.randf_range(0.10, 0.30), span.y)
		var angle := TAU * float(i) / 10.0 + rng.randf_range(-0.4, 0.4)
		var room := maxf(0.5 - span.length() * 0.5, 0.0)
		var radius := rng.randf_range(0.02, room)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) \
				* Basis(Vector3.RIGHT, rng.randf_range(-0.5, 0.5)) \
				* Basis(Vector3.BACK, rng.randf_range(-0.4, 0.4))
		var pos := Vector3(cos(angle) * radius,
				chunk.size.y * rng.randf_range(0.28, 0.55), sin(angle) * radius)
		parts.append([chunk, Transform3D(basis, pos)])
	# A few low mounds keep the centre reading as a heaped pile against the
	# walkable ruin floor, still short of the unit-0.6 peak.
	for i in 3:
		var mound := BoxMesh.new()
		mound.material = material
		mound.size = Vector3(rng.randf_range(0.28, 0.44), rng.randf_range(0.24, 0.34),
				rng.randf_range(0.28, 0.44))
		var angle := TAU * float(i) / 3.0 + rng.randf_range(-0.3, 0.3)
		var basis := Basis(Vector3.UP, rng.randf_range(0.0, TAU)) \
				* Basis(Vector3.RIGHT, rng.randf_range(-0.24, 0.24)) \
				* Basis(Vector3.BACK, rng.randf_range(-0.20, 0.20))
		var pos := Vector3(cos(angle) * 0.09, mound.size.y * 0.5, sin(angle) * 0.09)
		parts.append([mound, Transform3D(basis, pos)])
	# A few long beams sticking out of the pile.
	for i in 4:
		var beam := BoxMesh.new()
		beam.material = material
		beam.size = Vector3(rng.randf_range(0.42, 0.72), 0.08, 0.12)
		var angle := rng.randf_range(0.0, TAU)
		var basis := Basis(Vector3.UP, angle) * Basis(Vector3.BACK, rng.randf_range(-0.28, 0.28))
		var pos := Vector3(cos(angle) * 0.14, rng.randf_range(0.10, 0.30), sin(angle) * 0.14)
		parts.append([beam, Transform3D(basis, pos)])
	var mesh := merge_parts(parts, Transform3D(), true)
	var tint := StandardMaterial3D.new()
	tint.vertex_color_use_as_albedo = true
	tint.vertex_color_is_srgb = false
	tint.roughness = 0.95
	mesh.surface_set_material(0, tint)
	return mesh


## MultiMesh instance colours only reach the albedo when the material asks for vertex
## colours, so every batched material is duplicated once with that flag on.
static func tintable(source: Material) -> Material:
	if source == null:
		return null
	var material := source.duplicate() as BaseMaterial3D
	if material == null:
		return source
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = false
	return material


static func merge_parts(parts: Array, place := Transform3D(), far_proxy := false) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var material: Material = null
	for part: Array in parts:
		var mesh: Mesh = part[0]
		var offset: Transform3D = place * (part[1] as Transform3D)
		for surface in mesh.get_surface_count():
			var arrays: Array = mesh.surface_get_arrays(surface)
			var source: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var source_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] \
					if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var source_uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] \
					if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var base := vertices.size()
			for i in source.size():
				vertices.append(offset * source[i])
				normals.append((offset.basis * (source_normals[i] if i < source_normals.size()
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
			if material == null:
				material = mesh.surface_get_material(surface)
	var merged := ArrayMesh.new()
	var merged_arrays := []
	merged_arrays.resize(Mesh.ARRAY_MAX)
	merged_arrays[Mesh.ARRAY_VERTEX] = vertices
	merged_arrays[Mesh.ARRAY_NORMAL] = normals
	merged_arrays[Mesh.ARRAY_TEX_UV] = uvs
	merged_arrays[Mesh.ARRAY_INDEX] = indices
	merged.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, merged_arrays)
	var final_mat: Material = null
	if far_proxy:
		final_mat = material if material is ShaderMaterial else CityNightLights.far_textured_material(material)
	else:
		final_mat = CityNightLights.near_building_material(material)
	if final_mat == null:
		final_mat = tintable(material)
	merged.surface_set_material(0, final_mat)
	return merged


func _transform_within(node: Node3D, root: Node3D) -> Transform3D:
	var local := node.transform
	var parent := node.get_parent() as Node3D
	while parent != null and parent != root:
		local = parent.transform * local
		parent = parent.get_parent() as Node3D
	return local


## True while this building's detailed instance sits inside the near radius. Demolition far
## away skips the collapse model because nothing is close enough to see it.
func is_near(node: Node3D) -> bool:
	var entry: Dictionary = _entry(node)
	return not entry.is_empty() and entry["near_slot"] >= 0


## Extracts area-weighted facade (non-glass vertical faces) and roof colours from a merged
## kit mesh so far proxies match the near buildings instead of showing blank white boxes.
static func _extract_spec_palette(mesh: ArrayMesh) -> Dictionary:
	var wall_fallback := Color("#747b90")
	var roof_fallback := Color("#5b627a")
	if mesh == null or mesh.get_surface_count() == 0:
		return {"wall": wall_fallback, "roof": roof_fallback}
	var mat := mesh.surface_get_material(0)
	var tex: Texture2D = null
	if mat is ShaderMaterial:
		tex = (mat as ShaderMaterial).get_shader_parameter(&"albedo_tex") as Texture2D
	elif mat is StandardMaterial3D:
		tex = (mat as StandardMaterial3D).albedo_texture
	if tex == null:
		return {"wall": wall_fallback, "roof": roof_fallback}
	var img := tex.get_image()
	if img == null:
		return {"wall": wall_fallback, "roof": roof_fallback}
	if img.is_compressed():
		img = img.duplicate() as Image
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	if w <= 0 or h <= 0:
		return {"wall": wall_fallback, "roof": roof_fallback}
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var tri_count := (idx.size() if not idx.is_empty() else verts.size()) / 3
	var wall_sum := Color(0.0, 0.0, 0.0, 0.0)
	var wall_w := 0.0
	var roof_sum := Color(0.0, 0.0, 0.0, 0.0)
	var roof_w := 0.0
	var all_wall_sum := Color(0.0, 0.0, 0.0, 0.0)
	var all_wall_w := 0.0
	for t in tri_count:
		var i0 := idx[t * 3] if not idx.is_empty() else t * 3
		var i1 := idx[t * 3 + 1] if not idx.is_empty() else t * 3 + 1
		var i2 := idx[t * 3 + 2] if not idx.is_empty() else t * 3 + 2
		var v0 := verts[i0]
		var v1 := verts[i1]
		var v2 := verts[i2]
		var cross := (v1 - v0).cross(v2 - v0)
		var area := cross.length() * 0.5
		if area < 0.00001:
			continue
		var ny := cross.normalized().y
		var uv := (uvs[i0] + uvs[i1] + uvs[i2]) / 3.0 if uvs.size() > 0 else Vector2.ZERO
		var px := clampi(int(uv.x * float(w)), 0, w - 1)
		var py := clampi(int(uv.y * float(h)), 0, h - 1)
		var col := img.get_pixel(px, py)
		if ny > 0.45:
			roof_sum += col * area
			roof_w += area
		elif absf(ny) < 0.45:
			all_wall_sum += col * area
			all_wall_w += area
			var is_glass := col.b > 0.70 and (col.b - col.r) > 0.08 and col.g > 0.52
			if not is_glass:
				wall_sum += col * area
				wall_w += area
	var wall := wall_sum / wall_w if wall_w > 0.001 \
			else (all_wall_sum / all_wall_w if all_wall_w > 0.001 else wall_fallback)
	var roof := roof_sum / roof_w if roof_w > 0.001 else roof_fallback
	wall.a = 1.0
	roof.a = 1.0
	return {"wall": wall, "roof": roof}


## Debug helper for scripts/district_stats.gd and the perf probe.
func stats() -> Dictionary:
	var near_live := 0
	var far_live := 0
	for spec: String in _near_nodes:
		near_live += int(_near_nodes[spec].get_meta(&"live", 0))
	for entry: Dictionary in _entries:
		if entry["alive"] and not entry["far_zeroed"]:
			far_live += 1
	return {
		"buildings": _entries.size(),
		"near_nodes": _near_nodes.size(),
		"far_nodes": _far_nodes.size(),
		"near_live": near_live,
		"far_live": far_live,
		"near_radius": _near_radius,
		"ruins": _ruins.size(),
		"refills": _refills,
		"refill_us": _refill_us,
	}
