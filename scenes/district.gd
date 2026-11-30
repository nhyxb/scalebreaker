extends Node3D

const DistrictExpansion := preload("res://scenes/district_expansion.gd")
const DistrictBatches := preload("res://scenes/district_batches.gd")
const CityNightLights := preload("res://scenes/city_night_lights.gd")
const CHUNK_SIZE := DistrictExpansion.RENDER_CHUNK_SIZE
const CULL_INTERVAL := 0.18
const CULL_MARGIN := 24.0
const DRAW_DISTANCE := 300.0

var spawn_points: PackedVector3Array
var map_side := 0.0
var map_depth := 0.0
var play_edge: float
var play_edge_north: float
var micro_ground := false
var _render_chunks: Dictionary[Vector2i, Array] = {}
var _active_chunks: Dictionary[Vector2i, bool] = {}
var _cull_in := 0.0
var _last_camera_id := 0
var _last_cull_position := Vector2.INF
var _last_draw_distance := -1.0
var building_batches: Node3D


func _ready() -> void:
	var surface: MeshInstance3D = $Ground/Surface
	var land := surface.mesh as BoxMesh
	# The authored scene is already the final 1,418 × 2,836 rectangle; the properties
	# only mirror it for Rust and the tray math (no dynamic resizing anymore).
	if map_side == 0.0:
		map_side = land.size.x
	if map_depth == 0.0:
		map_depth = land.size.z
	var east: CollisionShape3D = $Boundary/East
	# Wall thickness is the smallest in-plane axis regardless of each wall's orientation.
	var east_thickness: float = minf((east.shape as BoxShape3D).size.x, (east.shape as BoxShape3D).size.z)
	play_edge = east.position.x - east_thickness * 0.5
	var north: CollisionShape3D = $Boundary/North
	var north_thickness: float = minf((north.shape as BoxShape3D).size.x, (north.shape as BoxShape3D).size.z)
	play_edge_north = north.position.z + north_thickness * 0.5
	if micro_ground:
		# Separate the terrain backing from the asphalt and lot faces at shallow angles.
		# The walkable collider stays at zero so coin and character contact heights agree.
		surface.position.y = -0.012
		$Lots.position.y = -0.015
	var grain := DistrictExpansion.surface_grain_texture() if micro_ground else null
	for floor_mesh: MeshInstance3D in [surface] + $Lots.get_children():
		floor_mesh.material_override = CityNightLights.shadowed_surface_material(
				floor_mesh.mesh.material, grain)
	CityNightLights.set_giant_shadow_half_extent(Vector2(map_side * 0.5, map_depth * 0.5))
	# The rectangle grows toward -Z only: derive both mesh edges from the authored
	# ground placement instead of assuming the map is centred on the origin.
	var ground_z: float = $Ground.position.z
	spawn_points = DistrictExpansion.populate(self, micro_ground, map_side * 0.5,
			ground_z + map_depth * 0.5, ground_z - map_depth * 0.5)
	# Buildings are drawn by three map-wide MultiMesh layers (near detail, far low-detail,
	# ruins) and stay visible everywhere; only the loose props under `Scenery` still stream
	# with the render chunks.
	building_batches = DistrictBatches.new()
	building_batches.name = "BuildingBatches"
	add_child(building_batches)
	building_batches.prepare($Targets)
	for item: Node3D in $Scenery.get_children():
		var key := DistrictExpansion.render_chunk(item.position)
		var chunk: Array = _render_chunks.get_or_add(key, [])
		chunk.append(item)
		item.hide()

	var land_edge := Vector2.ONE * map_side * 0.5
	for lot: Node3D in $Lots.get_children():
		if lot is MultiMeshInstance3D:
			_trim_lot_batch(lot, land_edge)
			continue
		var size: Vector3 = lot.mesh.size
		var half := Vector2(size.x, size.z) * 0.5
		var center := Vector2(lot.position.x, lot.position.z)
		var lower := (center - half).max(-land_edge)
		var upper := (center + half).min(land_edge)
		if upper.x <= lower.x or upper.y <= lower.y:
			$Lots.remove_child(lot)
			lot.queue_free()
			continue
		if upper - lower != half * 2.0:
			var mesh := lot.mesh.duplicate() as BoxMesh
			mesh.size = Vector3(upper.x - lower.x, size.y, upper.y - lower.y)
			lot.mesh = mesh
			lot.position = Vector3((lower.x + upper.x) * 0.5, lot.position.y, (lower.y + upper.y) * 0.5)

	# The central east-west road stays available even when the outer avenue is cut off.
	var marker_edge := play_edge - minf(4.0, play_edge * 0.25)
	# Leave room for a 0.42 m human capsule on metre-scale maps.
	marker_edge = minf(marker_edge, play_edge - 0.43)
	$HumanSpawn.position.z = maxf($HumanSpawn.position.z, -marker_edge)
	$GiantSpawn.position.z = minf($GiantSpawn.position.z, marker_edge)


## Drops the lot-pad instances that fall outside the land on compact maps.
func _trim_lot_batch(lot: MultiMeshInstance3D, land_edge: Vector2) -> void:
	var mm := lot.multimesh
	var kept: Array[Transform3D] = []
	for i in mm.instance_count:
		var pose := mm.get_instance_transform(i)
		var center := Vector2(pose.origin.x, pose.origin.z)
		# The pad mesh is a 24 m box; keep it only while it fits inside the land.
		if absf(center.x) + 12.0 <= land_edge.x and absf(center.y) + 12.0 <= land_edge.y:
			kept.append(pose)
	if kept.size() == mm.instance_count:
		return
	if kept.is_empty():
		$Lots.remove_child(lot)
		lot.queue_free()
		return
	mm.instance_count = kept.size()
	for i in kept.size():
		mm.set_instance_transform(i, kept[i])


func _process(delta: float) -> void:
	_cull_in -= delta
	if _cull_in > 0.0:
		return
	_cull_in = CULL_INTERVAL
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var at := to_local(camera.global_position)
	var flat := Vector2(at.x, at.z)
	if building_batches != null:
		building_batches.call(&"update_for_camera", at)
	var camera_id := camera.get_instance_id()
	var range_m := float(camera.get_meta(&"district_draw_distance", DRAW_DISTANCE))
	if camera_id == _last_camera_id and range_m == _last_draw_distance and _last_cull_position.distance_squared_to(flat) < 0.25:
		return
	_last_camera_id = camera_id
	_last_cull_position = flat
	_last_draw_distance = range_m
	var point := flat / CHUNK_SIZE
	for key: Vector2i in _render_chunks:
		var was_active := _active_chunks.has(key)
		var nearest := point.clamp(Vector2(key), Vector2(key + Vector2i.ONE))
		var distance_sq := point.distance_squared_to(nearest) * CHUNK_SIZE * CHUNK_SIZE
		var limit := range_m + CULL_MARGIN if was_active else range_m
		var active := distance_sq <= limit * limit
		if active == was_active:
			continue
		if active:
			_active_chunks[key] = true
		else:
			_active_chunks.erase(key)
		for item: Node3D in _render_chunks[key]:
			if item.has_method(&"set_render_active"):
				item.set_render_active(active)
			else:
				item.visible = active
