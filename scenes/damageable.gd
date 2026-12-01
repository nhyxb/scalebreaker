extends Node3D

const HistoricBuildings := preload("res://scenes/historic_buildings.gd")
const BuildingBatches := preload("res://scenes/district_batches.gd")
const CityNightLights := preload("res://scenes/city_night_lights.gd")
const BUILDING_LAYER := 8
const RUBBLE_LAYER := 16

## Destructible district prop: an intact model plus a blocking box, a 3.5 s collapse,
## walkable rubble and a rebuild path for growth mode.
##
## The intact model is either a baked procedural Node3D (added as "IntactModel" before the
## node enters the tree), a historic Kenney GLB scene (`historic_style`), or any Kenney kit
## GLB passed as `intact_scene`. Kit models are fitted from their real AABB: `kit_scale`
## magnifies the raw kit units (the city kits are authored on a ~12 m grid), the model is
## clamped into the `footprint` slot box, grounded on y = 0, re-centred horizontally, and
## `footprint` is rewritten to the resulting box so collision, rubble and `district._fit_core()`
## all use the true size.

const KIT_EPSILON := 0.0001
const COLLAPSE_SECONDS := 3.5
const MAX_CONCURRENT_COLLAPSES := 10
const MIN_COLLAPSE_VISIBLE_DIST := 280.0
const MAX_COLLAPSE_VISIBLE_DIST := 1200.0

@export var kind: String
@export var historic_style: StringName
@export var footprint := Vector3.ONE
@export var ruin_floor: HeightMapShape3D
@export var procedural_style := ""
@export var ruin_color := Color("#7c7468")
## Kenney GLB used as the intact model, e.g. "res://assets/kenney/commercial/building-a.glb".
@export var intact_scene: PackedScene
## Magnification applied to the raw kit units. 0 fits the model exactly into `footprint`.
@export var kit_scale := 0.0
## Allows vertical scaling beyond `kit_scale` to reach `footprint.y` (used for tall CBD towers).
@export var kit_stretch_height := false
## Extra copies of `intact_scene` in raw kit space (container stacks, tank clusters).
var kit_layout: Array[Transform3D] = []
## The batch layer that draws this building, assigned by `district_batches.gd`.
var batch: Node = null
## True for the ~1,570 district buildings that are drawn by `scenes/district_batches.gd`
## instead of their own IntactModel: the batch owns the intact, far and ruin looks, this node
## keeps the collision box, the collapse animation and the walkable rubble.
@export var batched := false

var _visual: Node3D
var _blocker: StaticBody3D
var _blocker_shape: CollisionShape3D
var _jolt: Tween
var _collapse: Tween
var _rebuild_model: Node3D
var _intact_transform: Transform3D
var _before_grab: Variant = null
var _cracked := false
var _destroyed := false
var _kit_fit := Vector3.ZERO
var _kit_anchor := Vector3.ZERO
static var _scorch: StandardMaterial3D
static var _dust_mesh: SphereMesh
static var _debris_mesh: BoxMesh
static var _debris_mats: Dictionary = {}
static var _active_collapses: Array[Node3D] = []
## PackedScene -> Array of [Mesh, Transform3D] parts (kit GLBs are tiny; instantiate once).
static var _kit_parts: Dictionary = {}
static var _kit_bounds: Dictionary = {}


func _ready() -> void:
	_visual = get_node_or_null("IntactModel")
	# Kit buildings are fitted up front (collision, footprint, AI routes need the real box)
	# but their meshes are only instanced once the render chunk becomes active.
	if _visual == null and intact_scene != null:
		_fit_kit_intact()
	if not batched and _visual == null and (intact_scene != null or not historic_style.is_empty()):
		# Hero buildings (the twelve core lots and the two landmarks) are never culled, so
		# their model is built up front instead of waiting for a render chunk to wake up.
		_ensure_intact_visual()
	if _visual:
		_intact_transform = _visual.transform
	elif historic_style.is_empty() and not batched:
		_ensure_intact_visual()
	_blocker = StaticBody3D.new()
	_blocker.name = "BlockingBody"
	_blocker.collision_layer = BUILDING_LAYER if kind == "building" else 2
	_blocker.collision_mask = 0
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var blocking_size := footprint
	if kind == "barrier":
		# Keep the intact barrier too tall for the grown capsule to slide over.
		blocking_size.y = maxf(blocking_size.y, 1.65)
	box.size = blocking_size
	collider.shape = box
	collider.position.y = blocking_size.y * 0.5
	_blocker_shape = collider
	_blocker.add_child(collider)
	add_child(_blocker)


func set_render_active(active: bool) -> void:
	if batched:
		# Batched buildings stay visible everywhere; their instances are streamed by the
		# batch and hidden individually when the building falls.
		visible = true
		return
	visible = active
	if not active or _visual:
		return
	if _destroyed:
		_show_ruins()
	else:
		_ensure_intact_visual()


## Batched rendering hooks used by scenes/district_batches.gd ---------------------------

func _batch_hidden(hidden: bool) -> void:
	if batch != null:
		batch.call(&"set_hidden", self, hidden)


func _batch_cracked(cracked: bool) -> void:
	if batch != null:
		batch.call(&"set_cracked", self, cracked)


func _batch_is_near() -> bool:
	return batch != null and bool(batch.call(&"is_near", self))


func _batch_ruin(visible: bool) -> void:
	if batch == null:
		return
	if visible:
		batch.call(&"show_ruin", self)
	else:
		batch.call(&"clear_ruin", self)


## Unique key of the kit model + extra copies, so every copy shares one MultiMesh.
func batch_spec() -> String:
	if intact_scene == null:
		return "historic/%s" % historic_style if not historic_style.is_empty() else ""
	var key := intact_scene.resource_path
	# The magnification is NOT part of the key: every copy shares the model mesh and the
	# per-instance transform carries its own fit, so landmarks and street blocks batch together.
	if not kit_layout.is_empty():
		key += "@x%d" % kit_layout.size()
	return key


## Kit geometry with every `kit_layout` copy baked in, in raw kit space.
func batch_detail_mesh() -> ArrayMesh:
	if intact_scene == null:
		if not historic_style.is_empty():
			return HistoricBuildings.unit_mesh(historic_style)
		return null
	var parts := _kit_parts_of(intact_scene)
	var slots: Array[Transform3D] = []
	if kit_layout.is_empty():
		slots.append(Transform3D())
	else:
		slots.assign(kit_layout)
	var placed: Array = []
	for slot: Transform3D in slots:
		for part: Array in parts:
			placed.append([part[0], slot * (part[1] as Transform3D)])
	return BuildingBatches.merge_parts(placed)


## Far proxy: commercial/CBD/campus blocks keep a Kenney `low-detail-building-*` silhouette,
## residential houses and other small props use the shared box proxy.
func batch_proxy() -> String:
	if procedural_style in ["cbd", "mixed", "campus", "highrise", "oldharbor"]:
		var pool: PackedStringArray = BuildingBatches.LOW_DETAIL_PROXIES
		return pool[posmod(hash(batch_spec()), pool.size())]
	return BuildingBatches.BOX_PROXY


## Far proxy tint. The kit atlases are tinted per instance, so neighbouring blocks of the
## same model still read as different buildings.
func batch_tint() -> Color:
	var tint := ruin_color
	if tint == Color(0, 0, 0, 0):
		tint = Color("#7c7468")
	var spread := float(posmod(int(absf(position.x) * 7.0 + absf(position.z) * 13.0), 7)) / 7.0
	return tint.lightened(0.05 + spread * 0.16)


## Visual transform of `batch_detail_mesh()` relative to this node.
func batch_instance_local() -> Transform3D:
	if intact_scene == null:
		# Historic silhouettes are baked in a 1 m cube and scaled to the footprint.
		return Transform3D(Basis.from_scale(footprint), Vector3.ZERO)
	if _kit_fit == Vector3.ZERO:
		_fit_kit_intact()
	return Transform3D(Basis.from_scale(_kit_fit), _kit_anchor)


## Builds the kit model as a real child node (used while a batched building is held in a
## hand or falling) because the batch only draws it through a MultiMesh instance.
func _materialize_visual() -> void:
	if _visual != null:
		return
	_visual = _build_kit_intact()
	if _visual != null:
		_visual.name = "IntactModel"
		add_child(_visual)


func _ensure_intact_visual() -> void:
	if _visual or batched:
		return
	if intact_scene != null:
		_visual = _build_kit_intact()
	else:
		_visual = HistoricBuildings.intact(historic_style, footprint) if not historic_style.is_empty() else _roadblock()
	if _visual == null:
		return
	_visual.name = "IntactModel"
	add_child(_visual)
	if _cracked:
		_show_cracks()


## Instantiates the kit GLB with the scale/offset computed by `_fit_kit_intact()`.
func _build_kit_intact() -> Node3D:
	var parts := _kit_parts_of(intact_scene)
	if parts.is_empty():
		push_warning("damageable: %s has no mesh" % intact_scene.resource_path)
		return null
	if _kit_fit == Vector3.ZERO:
		_fit_kit_intact()
	var slots: Array[Transform3D] = []
	if kit_layout.is_empty():
		slots.append(Transform3D())
	else:
		slots.assign(kit_layout)
	var wrapper := Node3D.new()
	wrapper.name = "IntactModel"
	var model := Node3D.new()
	model.name = "KitModel"
	model.scale = _kit_fit
	model.position = _kit_anchor
	wrapper.add_child(model)
	for slot_transform: Transform3D in slots:
		for part: Array in parts:
			var instance := MeshInstance3D.new()
			var part_mesh: Mesh = part[0]
			instance.mesh = part_mesh
			instance.transform = slot_transform * (part[1] as Transform3D)
			if part_mesh != null:
				for surf in part_mesh.get_surface_count():
					var night_mat := CityNightLights.near_building_material(part_mesh.surface_get_material(surf))
					if night_mat != null:
						instance.set_surface_override_material(surf, night_mat)
			model.add_child(instance)
	return wrapper


## Fits the kit AABB into the lot: horizontal and vertical magnification, ground offset and
## the real `footprint` used by collision, rubble, `district._fit_core()` and the Rust planner.
func _fit_kit_intact() -> void:
	var raw := _kit_bounds_of(intact_scene, kit_layout)
	var slot := footprint if footprint.x > 0.0 and footprint.z > 0.0 else Vector3.ZERO
	var horizontal := maxf(kit_scale, 0.0)
	var exact_fit := horizontal <= 0.0
	if exact_fit:
		horizontal = 1.0
	var vertical := horizontal
	if slot != Vector3.ZERO:
		var fit := minf(slot.x / maxf(raw.size.x, KIT_EPSILON),
				slot.z / maxf(raw.size.z, KIT_EPSILON))
		horizontal = fit if exact_fit else minf(horizontal, fit)
		vertical = horizontal
		if slot.y > 0.0:
			var height_fit := slot.y / maxf(raw.size.y, KIT_EPSILON)
			vertical = height_fit if (exact_fit or kit_stretch_height) else minf(horizontal, height_fit)
	elif exact_fit:
		vertical = 1.0
	var center := raw.get_center()
	_kit_fit = Vector3(horizontal, vertical, horizontal)
	# Ground the lowest vertex on y = 0 and centre the footprint on the node origin.
	_kit_anchor = Vector3(-center.x * horizontal, -raw.position.y * vertical, -center.z * horizontal)
	footprint = Vector3(raw.size.x * horizontal, raw.size.y * vertical, raw.size.z * horizontal)


static func _kit_parts_of(scene: PackedScene) -> Array:
	if _kit_parts.has(scene):
		return _kit_parts[scene]
	var parts: Array = []
	var prototype := scene.instantiate() as Node3D
	if prototype != null:
		for part: MeshInstance3D in prototype.find_children("*", "MeshInstance3D", true, false):
			if part.mesh == null:
				continue
			parts.append([part.mesh, _transform_within(part, prototype)])
		prototype.free()
	_kit_parts[scene] = parts
	return parts


static func _kit_bounds_of(scene: PackedScene, layout: Array[Transform3D]) -> AABB:
	if layout.is_empty() and _kit_bounds.has(scene):
		return _kit_bounds[scene]
	var parts := _kit_parts_of(scene)
	var slots: Array = layout if not layout.is_empty() else [Transform3D()]
	var bounds := AABB()
	var first := true
	for slot: Transform3D in slots:
		for part: Array in parts:
			var placed := slot * (part[1] as Transform3D)
			var mesh: Mesh = part[0]
			var box := placed * mesh.get_aabb()
			bounds = box if first else bounds.merge(box)
			first = false
	if layout.is_empty():
		_kit_bounds[scene] = bounds
	return bounds


static func _transform_within(node: Node3D, root: Node3D) -> Transform3D:
	var local := node.transform
	var parent := node.get_parent() as Node3D
	while parent != null and parent != root:
		local = parent.transform * local
		parent = parent.get_parent() as Node3D
	return local


## Public helpers so the district can place the same kit scenes with one yardstick.
static func kit_parts(scene: PackedScene) -> Array:
	return _kit_parts_of(scene)


static func kit_bounds(scene: PackedScene) -> AABB:
	var empty: Array[Transform3D] = []
	return _kit_bounds_of(scene, empty)


func hold_for_hand_attack(palm: Vector3) -> void:
	if batched:
		_batch_hidden(true)
		_materialize_visual()
	_ensure_intact_visual()
	if _before_grab == null:
		_before_grab = _visual.transform
	_visual.global_position = palm - Vector3.UP * footprint.y * 0.5


func release_from_hand_attack() -> void:
	if _before_grab != null:
		_visual.transform = _before_grab
		_before_grab = null
	if batched:
		_replace_visual(null)
		_batch_hidden(false)


static func collapse_visible_distance(camera: Camera3D) -> float:
	if camera == null:
		return MIN_COLLAPSE_VISIBLE_DIST
	var cam_y := maxf(camera.global_position.y, 0.0)
	return clampf(MIN_COLLAPSE_VISIBLE_DIST + maxf(cam_y - 30.0, 0.0) * 2.1,
			MIN_COLLAPSE_VISIBLE_DIST, MAX_COLLAPSE_VISIBLE_DIST)


static func active_collapse_count() -> int:
	_prune_active_collapses()
	return _active_collapses.size()


static func _prune_active_collapses() -> void:
	for i in range(_active_collapses.size() - 1, -1, -1):
		var item: Node3D = _active_collapses[i]
		if not is_instance_valid(item) or item.get("_collapse") == null:
			_active_collapses.remove_at(i)


func _find_round_node() -> Node:
	var cur := get_parent()
	while cur != null:
		if cur.name == "Round":
			return cur
		cur = cur.get_parent()
	return null


func _is_player_direct_hit(passer: CharacterBody3D, player_direct: bool) -> bool:
	if player_direct:
		return true
	var round_node := _find_round_node()
	if round_node == null:
		return false
	var player_giant := round_node.get_node_or_null("Giant") as CharacterBody3D
	if player_giant == null:
		return false
	if passer != null:
		return passer == player_giant
	var giant_h := 25.2
	var col_node := player_giant.get_node_or_null("Collision") as CollisionShape3D
	if col_node != null and col_node.shape is CapsuleShape3D:
		giant_h = maxf((col_node.shape as CapsuleShape3D).height, 1.0)
	var offset := global_position - player_giant.global_position
	var reach := giant_h * 0.45 + maxf(footprint.x, footprint.z) * 0.65
	return Vector2(offset.x, offset.z).length() <= reach


func strike(destroyed: bool, passer: CharacterBody3D = null, rebuild := false,
		crushed_in_hand := false, player_direct := false) -> StaticBody3D:
	if _destroyed:
		return null
	if destroyed:
		_destroyed = true
		if batched:
			# Clear the intact instance in both batch layers before the collapse plays.
			_batch_hidden(true)
		if rebuild and procedural_style != "":
			_rebuild_model = _visual
		_blocker.collision_layer = 0
		if _blocker_shape != null:
			_blocker_shape.disabled = true
		if ruin_floor == null and kind == "building" and (procedural_style != "" or intact_scene != null):
			ruin_floor = _build_procedural_ruin_floor()
		var floor_body: StaticBody3D
		if ruin_floor:
			floor_body = _add_ruin_floor(passer)
		if _jolt and _jolt.is_running():
			_jolt.kill()
		var camera := get_viewport().get_camera_3d() if get_viewport() != null else null
		var cam_dist := Vector2(camera.global_position.x - global_position.x,
				camera.global_position.z - global_position.z).length() if camera != null else INF
		var in_collapse_view := camera != null and cam_dist <= collapse_visible_distance(camera)
		var player_hit := _is_player_direct_hit(passer, player_direct)
		var can_collapse := is_visible_in_tree() and not crushed_in_hand and kind == "building" \
				and (not historic_style.is_empty() or procedural_style != "" or intact_scene != null)
		if not can_collapse or (not in_collapse_view and not player_hit):
			_replace_visual(null)
			if batched or not crushed_in_hand:
				_show_ruins()
		else:
			_prune_active_collapses()
			if _active_collapses.size() < MAX_CONCURRENT_COLLAPSES:
				if batched and _visual == null:
					# Materialize our own copy independent of NEAR_RADIUS so visible collapses always animate.
					_materialize_visual()
				else:
					_ensure_intact_visual()
				if _visual != null:
					_active_collapses.append(self)
					if batched:
						# Keep the ruin mound on the ground immediately so the sinking building
						# collapses into its rubble and the mound remains in place afterwards.
						_batch_ruin(true)
					_play_procedural_collapse()
				else:
					_show_ruins()
			else:
				# Over the concurrent collapse cap: keep the ruin mound in place and drop
				# lightweight dust + debris without instancing a full collapse model.
				_replace_visual(null)
				_show_ruins()
				_spawn_collapse_fx(1.5, true)
		var audio := get_node_or_null("/root/HarborAudio")
		if audio != null:
			audio.call("play_building_event", &"collapse" if kind == "building" else &"barrier_break", global_position, footprint.y)
		return floor_body
	_cracked = true
	if batched:
		_batch_cracked(true)
	var crack_audio := get_node_or_null("/root/HarborAudio")
	if crack_audio != null:
		crack_audio.call("play_building_event", &"crack", global_position, footprint.y)
	if is_visible_in_tree() and not batched:
		_ensure_intact_visual()
		_show_cracks()
		if kind == "building":
			_jolt = create_tween()
			_jolt.tween_property(_visual, "rotation:z", 0.035, 0.06)
			_jolt.tween_property(_visual, "rotation:z", -0.025, 0.08)
			_jolt.tween_property(_visual, "rotation:z", 0.0, 0.10)
	return null


func restore_building() -> void:
	if not _destroyed:
		return
	_destroyed = false
	_cracked = false
	_active_collapses.erase(self)
	if _collapse and _collapse.is_running():
		_collapse.kill()
		var dust := get_node_or_null("CollapseDust")
		if dust:
			remove_child(dust)
			dust.queue_free()
	_collapse = null
	var rubble := get_node_or_null("RuinBody")
	if rubble:
		remove_child(rubble)
		rubble.queue_free()
	_replace_visual(null)
	if batched:
		_batch_ruin(false)
		_batch_cracked(false)
		_batch_hidden(false)
	if _rebuild_model:
		_visual = _rebuild_model
		_rebuild_model = null
		_visual.name = "IntactModel"
		_visual.transform = _intact_transform
		for mesh: MeshInstance3D in _visual.find_children("*", "MeshInstance3D", true, false):
			mesh.material_overlay = null
		_visual.show()
	elif not batched and is_visible_in_tree():
		_ensure_intact_visual()
	_blocker.collision_layer = BUILDING_LAYER
	_blocker_shape.disabled = false
	var audio := get_node_or_null("/root/HarborAudio")
	if audio != null:
		audio.call("play_building_event", &"restore", global_position, footprint.y)


func _show_cracks() -> void:
	if _scorch == null:
		_scorch = StandardMaterial3D.new()
		_scorch.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_scorch.albedo_color = Color(0.24, 0.11, 0.055, 0.48)
		_scorch.roughness = 1.0
	for mesh: MeshInstance3D in _visual.find_children("*", "MeshInstance3D", true, false):
		mesh.material_overlay = _scorch


func _debris_material() -> StandardMaterial3D:
	var key := ruin_color.to_html(false)
	if _debris_mats.has(key):
		return _debris_mats[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = ruin_color.darkened(0.14)
	mat.roughness = 0.92
	_debris_mats[key] = mat
	return mat


func _spawn_collapse_fx(duration: float, simplified: bool) -> void:
	var old_dust := get_node_or_null("CollapseDust")
	if old_dust:
		remove_child(old_dust)
		old_dust.queue_free()
	var dust_root := Node3D.new()
	dust_root.name = "CollapseDust"
	add_child(dust_root)
	if _dust_mesh == null:
		_dust_mesh = SphereMesh.new()
		_dust_mesh.radial_segments = 6
		_dust_mesh.rings = 3
	if _debris_mesh == null:
		_debris_mesh = BoxMesh.new()
		_debris_mesh.size = Vector3.ONE
	var puff_mat := StandardMaterial3D.new()
	puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	puff_mat.albedo_color = Color("#b8a389", 0.54)
	var base_rad := maxf(footprint.x, footprint.z) * 0.45
	var dust_tween := dust_root.create_tween().set_parallel(true)
	var puff_count := 3 if simplified else 6
	for i in puff_count:
		var a := float(i) * TAU / float(puff_count)
		var dir := Vector3(cos(a), 0.0, sin(a))
		var puff := MeshInstance3D.new()
		puff.mesh = _dust_mesh
		puff.material_override = puff_mat
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		puff.position = dir * base_rad * 0.65 + Vector3.UP * 0.8
		puff.scale = Vector3.ONE * clampf(base_rad * 0.30, 1.2, 4.2)
		dust_root.add_child(puff)
		var puff_end := puff.position + dir * (base_rad * 0.95) + Vector3.UP * clampf(footprint.y * 0.12 + float(i % 3) * 1.4, 2.5, 14.0)
		dust_tween.tween_property(puff, "position", puff_end, duration * 0.95).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		dust_tween.tween_property(puff, "scale", puff.scale * 2.5, duration * 0.95)
	dust_tween.tween_property(puff_mat, "albedo_color:a", 0.0, duration)

	# Ground-hugging impact dust ring: spawns as the mass hits the lot and rolls
	# outward along the ground plane, flattening as it fades.
	var ring := TorusMesh.new()
	ring.inner_radius = 0.86
	ring.outer_radius = 1.0
	ring.rings = 40
	ring.ring_segments = 5
	var ring_mesh := MeshInstance3D.new()
	ring_mesh.mesh = ring
	ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ring_mat := StandardMaterial3D.new()
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.albedo_color = Color("#c7a47d", 0.5)
	ring_mesh.material_override = ring_mat
	ring_mesh.position = Vector3(0.0, 0.10, 0.0)
	ring_mesh.scale = Vector3.ONE * base_rad * 0.4
	ring_mesh.scale.y = 0.35
	dust_root.add_child(ring_mesh)
	var ring_delay := 0.0 if simplified else duration * 0.62
	var ring_time := clampf(duration * 0.55, 0.35, 0.9)
	dust_tween.tween_property(ring_mesh, "scale", Vector3(base_rad * 1.7, 0.16, base_rad * 1.7), ring_time) \
			.set_delay(ring_delay).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	dust_tween.tween_property(ring_mat, "albedo_color:a", 0.0, ring_time).set_delay(ring_delay)

	# Falling rubble/debris chunks bursting outward and landing on the ground.
	var rng := RandomNumberGenerator.new()
	rng.seed = int(absf(position.x * 53.0 + position.z * 97.0)) + 31
	var debris_mat := _debris_material()
	var chunk_count := 5 if simplified else 12
	var chunk_scale := clampf(base_rad * 0.14, 0.8, 3.2)
	var debris_time := clampf(duration * 0.65, 0.75, 1.45)
	for i in chunk_count:
		var a := float(i) * TAU / float(chunk_count) + rng.randf_range(-0.25, 0.25)
		var dir := Vector3(cos(a), 0.0, sin(a))
		var chunk := MeshInstance3D.new()
		chunk.mesh = _debris_mesh
		chunk.material_override = debris_mat
		chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var start_h := rng.randf_range(0.15, 0.55) * minf(footprint.y, 45.0) if not simplified \
				else rng.randf_range(1.2, 5.0)
		chunk.position = dir * (base_rad * rng.randf_range(0.35, 0.80)) + Vector3.UP * start_h
		chunk.scale = Vector3(chunk_scale * rng.randf_range(0.7, 1.3),
				chunk_scale * rng.randf_range(0.45, 0.9), chunk_scale * rng.randf_range(0.7, 1.3))
		dust_root.add_child(chunk)
		var apex := chunk.position + dir * (base_rad * rng.randf_range(0.3, 0.65)) \
				+ Vector3.UP * rng.randf_range(2.0, clampf(footprint.y * 0.18, 3.0, 16.0))
		var land := dir * (base_rad * rng.randf_range(0.9, 1.45)) + Vector3.UP * (chunk.scale.y * 0.45)
		dust_tween.tween_property(chunk, "position", apex, debris_time * 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		dust_tween.tween_property(chunk, "position", land, debris_time * 0.65).from(apex).set_delay(debris_time * 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		dust_tween.tween_property(chunk, "rotation", Vector3(rng.randf_range(-3.0, 3.0), a, rng.randf_range(-3.0, 3.0)), debris_time)

	dust_tween.chain().tween_callback(dust_root.queue_free)


func _play_procedural_collapse() -> void:
	_visual.name = "CollapseModel"
	var drop_h := maxf(footprint.y * 0.92, 4.0)
	# A fast compression fall: the mass tips over one edge and flattens instead
	# of slowly sinking. Roughly 40% quicker than the old collapse.
	var duration := COLLAPSE_SECONDS * 0.6 if (not historic_style.is_empty() or intact_scene != null) \
			else clampf(0.72 + footprint.y * 0.022, 0.8, 1.5)
	var tilt_x := 0.44 if int(absf(position.x + position.z)) % 2 == 0 else -0.42
	var tilt_z := 0.16 if int(absf(position.x * 3.0)) % 2 == 0 else -0.15

	_spawn_collapse_fx(duration, false)

	_collapse = create_tween().set_parallel(true)
	_collapse.tween_property(_visual, "position:y", -drop_h, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_collapse.tween_property(_visual, "rotation", Vector3(tilt_x, 0.06, tilt_z), duration).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	# Crush under its own weight: strong vertical squash with a small bulge.
	_collapse.tween_property(_visual, "scale:y", 0.16, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_collapse.tween_property(_visual, "scale:x", 1.06, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_collapse.tween_property(_visual, "scale:z", 1.06, duration).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_collapse.chain().tween_callback(_show_ruins)


func _show_ruins() -> void:
	_collapse = null
	_active_collapses.erase(self)
	if batched:
		_replace_visual(null)
		if not historic_style.is_empty() and ruin_floor != null:
			# The three historic silhouettes keep their heightmap rubble as one node.
			var rubble_model := HistoricBuildings.rubble(ruin_floor)
			rubble_model.name = "RuinModel"
			add_child(rubble_model)
			_visual = rubble_model
			return
		_batch_ruin(true)
		return
	var model: Node3D
	if not historic_style.is_empty():
		model = HistoricBuildings.rubble(ruin_floor)
	elif kind == "building" and (procedural_style != "" or intact_scene != null):
		model = _procedural_ruins()
	else:
		model = _roadblock(true)
	model.name = "RuinModel"
	_replace_visual(model)


func _add_ruin_floor(passer: CharacterBody3D) -> StaticBody3D:
	var floor_body := StaticBody3D.new()
	floor_body.name = "RuinBody"
	# The characters treat the mound as ground, and the spring arm can also hit it.
	floor_body.collision_layer = RUBBLE_LAYER
	floor_body.collision_mask = 0
	var surface := CollisionShape3D.new()
	surface.shape = ruin_floor
	floor_body.add_child(surface)
	add_child(floor_body)

	if passer:
		passer.add_collision_exception_with(floor_body)

	# Move actors already on the lot up to the new surface.
	for actor: CharacterBody3D in get_tree().get_nodes_in_group(&"harbor_actor"):
		if actor == passer or (actor.collision_mask & RUBBLE_LAYER) == 0:
			continue
		var local := floor_body.to_local(actor.global_position)
		var height := _ruin_height(Vector2(local.x, local.z))
		if local.y < height:
			local.y = height + 0.06
			actor.global_position = floor_body.to_global(local)
	return floor_body


func _ruin_height(point: Vector2) -> float:
	var width := ruin_floor.map_width
	var depth := ruin_floor.map_depth
	var index := point + Vector2(width - 1, depth - 1) * 0.5
	if index.x < 0 or index.x >= width - 1 or index.y < 0 or index.y >= depth - 1:
		return -INF
	var cell := Vector2i(index)
	var first := cell.y * width + cell.x
	var values := ruin_floor.map_data
	var row_a := lerpf(values[first], values[first + 1], index.x - cell.x)
	var row_b := lerpf(values[first + width], values[first + width + 1], index.x - cell.x)
	return lerpf(row_a, row_b, index.y - cell.y)


func _replace_visual(model: Node3D) -> void:
	if _visual:
		if _visual == _rebuild_model:
			_visual.hide()
		else:
			remove_child(_visual)
			_visual.queue_free()
	_visual = model
	if model:
		add_child(model)


func _procedural_ruins() -> Node3D:
	var model := Node3D.new()
	var rubble_mat := _material(ruin_color.darkened(0.18))
	var slab_mat := _material(Color("#5f5a52"))
	var peak := clampf(footprint.y * 0.11, 0.9, 2.6)

	# Flat walkable base pad — the pile stays low so the visual matches the
	# ruin-floor heightmap instead of forming a smooth mound.
	var mound := _box(Vector3(footprint.x * 0.92, peak * 0.34, footprint.z * 0.92), Vector3(0.0, peak * 0.15, 0.0), slab_mat)
	mound.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	model.add_child(mound)

	# Scattered tilted structural slabs/chunks/beams with random rotation and
	# scale, matching the building palette.
	var rng := RandomNumberGenerator.new()
	rng.seed = int(absf(position.x * 73.0 + position.z * 131.0)) + 17
	for i in 12:
		var sx := rng.randf_range(footprint.x * 0.14, footprint.x * 0.38)
		var sy := rng.randf_range(0.35, peak * 0.62)
		var sz := rng.randf_range(footprint.z * 0.14, footprint.z * 0.38)
		var px := rng.randf_range(-footprint.x * 0.36, footprint.x * 0.36)
		var pz := rng.randf_range(-footprint.z * 0.36, footprint.z * 0.36)
		var mat := rubble_mat if i % 2 == 0 else slab_mat
		var chunk := _box(Vector3(sx, sy, sz), Vector3(px, sy * 0.40, pz), mat)
		chunk.rotation = Vector3(rng.randf_range(-0.45, 0.45), rng.randf_range(0.0, TAU), rng.randf_range(-0.45, 0.45))
		chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		model.add_child(chunk)
	for i in 3:
		var beam := _box(
				Vector3(footprint.x * rng.randf_range(0.5, 0.8), 0.28, footprint.z * 0.10),
				Vector3(rng.randf_range(-footprint.x * 0.2, footprint.x * 0.2),
						rng.randf_range(peak * 0.2, peak * 0.45),
						rng.randf_range(-footprint.z * 0.3, footprint.z * 0.3)),
				slab_mat)
		beam.rotation = Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(0.0, TAU), rng.randf_range(-0.18, 0.18))
		beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		model.add_child(beam)
	return model


func _build_procedural_ruin_floor() -> HeightMapShape3D:
	var w := clampi(int(ceilf(footprint.x)) + 3, 5, 25)
	var d := clampi(int(ceilf(footprint.z)) + 3, 5, 25)
	var shape := HeightMapShape3D.new()
	shape.map_width = w
	shape.map_depth = d
	var data := PackedFloat32Array()
	data.resize(w * d)
	var peak := clampf(footprint.y * 0.11, 0.9, 2.6)
	var half_x := maxf(footprint.x * 0.52, 1.0)
	var half_z := maxf(footprint.z * 0.52, 1.0)
	for z in d:
		var wz := float(z) - float(d - 1) * 0.5
		for x in w:
			var wx := float(x) - float(w - 1) * 0.5
			var nx := absf(wx) / half_x
			var nz := absf(wz) / half_z
			var radial := maxf(nx, nz)
			var h := 0.0
			if radial < 1.0:
				h = peak * smoothstep(1.0, 0.15, radial)
			data[z * w + x] = h
	shape.map_data = data
	return shape


func _roadblock(broken := false) -> Node3D:
	var model := Node3D.new()
	var concrete := _material(Color("#9c917f"))
	var orange := _material(Color("#d8703c"))
	var pale := _material(Color("#e9d8a7"))
	for index in 4:
		var x := (float(index) - 1.5) * footprint.x / 4.0
		if broken:
			var debris := _box(Vector3(footprint.x * 0.16, 0.18, 0.40), Vector3(x, 0.10, sin(float(index)) * 0.5), concrete)
			debris.rotation.y = index * 0.7
			model.add_child(debris)
		else:
			model.add_child(_box(Vector3(footprint.x * 0.24, 0.52, footprint.z), Vector3(x, 0.26, 0), concrete))
			model.add_child(_box(Vector3(footprint.x * 0.22, 0.19, footprint.z * 0.76), Vector3(x, 0.61, 0), orange))
			model.add_child(_box(Vector3(footprint.x * 0.08, 0.19, footprint.z * 0.78), Vector3(x, 0.61, 0), pale))
	return model


func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.85
	return material


func _box(size: Vector3, center: Vector3, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	instance.mesh = mesh
	instance.position = center
	instance.material_override = material
	return instance
