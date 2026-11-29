extends "res://scenes/giant_skin.gd"
## Retargets VRM humanoid slots onto the Kawaii driver and fits the model to its height.

const Loader := preload("res://scenes/vrm_loader.gd")
const DRIVER_HEIGHT := 1.7047
const TORSO := {
	"hips": "spine", "spine": "spine.001", "chest": "spine.002", "upperChest": "spine.003",
	"neck": "Neck", "head": "Head",
}
const LIMBS := {
	"Shoulder": "shoulder", "UpperArm": "upper_arm", "LowerArm": "forearm", "Hand": "hand",
	"UpperLeg": "thigh", "LowerLeg": "shin", "Foot": "foot", "Toes": "toe",
}
const FINGERS := {
	"Index": "f_index", "Middle": "f_middle", "Ring": "f_ring", "Little": "f_pinky", "Thumb": "thumb",
}

# --- Face life: periodic blink + leftEye/rightEye gaze --------------------------------------
const BLINK_GAP := Vector2(2.4, 6.0)
const BLINK_CLOSE := 0.065
const BLINK_HOLD := 0.035
const BLINK_OPEN := 0.13
const DOUBLE_BLINK_CHANCE := 0.15
const DOUBLE_BLINK_GAP := 0.10
## Used only when the file declares no blink expression (VRoid exports always carry these).
const BLINK_FALLBACK_SHAPES: PackedStringArray = ["Fcl_EYE_Close", "Blink", "blink", "EyeClose", "eye_close", "まばたき"]
# Gaze is authored as a target angle in degrees (x: yaw +character-left, y: pitch +down) and then
# mapped through the model's VRM range map, exactly like a VRM look-at target would be.
const SACCADE_GAP := Vector2(0.35, 2.2)
const SACCADE_YAW := 22.0
const SACCADE_PITCH := 9.0
const SACCADE_RATE := 30.0
const FEET_GLANCE_GAP := Vector2(6.0, 13.0)
const FEET_GLANCE_TIME := Vector2(0.9, 1.8)
const FEET_FOCUS_RATE := 4.0
## Model-space point the eyes settle on when looking at the feet (driver units, +Z forward).
const FEET_TARGET := Vector3(0.0, 0.0, 0.30)
## Head pitched this far down (sine of the angle) hands the eyes to the feet target.
const HEAD_DOWN_FEET := Vector2(0.26, 0.5)
# Absolute bone caps in degrees on top of the model's own range map, so a bad or missing map can
# never roll the iris under the upper lid (翻白眼). Upward is the dangerous direction.
const EYE_MAX_YAW := 14.0
const EYE_MAX_DOWN := 12.0
const EYE_MAX_UP := 6.0
const DEFAULT_RANGE := Vector2(90.0, 10.0)


class EyeBone:
	var bone: int
	var rest: Quaternion
	var global_rest: Quaternion
	## +1 for the left eye: looking toward character-left is outward for it.
	var outward: float


class Sole:
	var offset: Vector2
	var half_extents: Vector2
	var outline: Array[Vector2] = []
	var bone_center: Vector3


class SharedResources:
	var shaded_meshes: Dictionary[ArrayMesh, ArrayMesh] = {}
	var first_person_meshes: Dictionary[NodePath, ArrayMesh] = {}
	var soles: Array[Sole] = []


var avatar: Loader.Avatar
var crown_height := 0.0
var shared_resources := SharedResources.new()
var soles: Array[Sole] = []
var _first_person_only: Array[MeshInstance3D] = []

var _blink_targets: Array[Array] = [] # [MeshInstance3D, blend shape index, weight]
var _blink_binary := false
var _eyes: Array[EyeBone] = []
var _look_ranges: Array[Vector2] = [DEFAULT_RANGE, DEFAULT_RANGE, DEFAULT_RANGE, DEFAULT_RANGE]
## Character frame expressed in skeleton space. VRM 1.0 faces +Z and VRM 0.x faces -Z in their own
## skeleton space; both are derived from the skin parent, which always faces +Z.
var _face_forward := Vector3.BACK
var _face_up := Vector3.UP
var _face_left := Vector3.RIGHT
var _skel_from_model := Transform3D.IDENTITY
var _head_index := -1
var _head_rest := Quaternion.IDENTITY
var _face_rng := RandomNumberGenerator.new()
var _face_active := false
var _detail_tier := 0
var _first_person := false
var _blink_wait := 2.0
var _blink_time := -1.0
var _blink_doubled := false
var _blink_weight := 0.0
var _saccade_wait := 0.5
var _saccade_target := Vector2.ZERO
var _saccade := Vector2.ZERO
var _glance_wait := 8.0
var _glance_left := 0.0
var _feet_focus := 0.0
var _gaze := Vector2.ZERO


func configure(driver: Skeleton3D) -> void:
	var model := avatar.scene.instantiate() as Node3D
	add_child(model)
	skeleton = model.get_node(avatar.rig_path) as Skeleton3D
	for mesh in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh != null:
			meshes.append(mesh)
	if avatar.legacy:
		rotation.y = PI # VRM 0.x faces -Z, VRM 1.0 and the driver face +Z.
	_fit_height()
	# Calibration is shared by actors, so sample the avatar before applying a live driver pose.
	if shared_resources.soles.is_empty():
		_measure_soles(avatar.bones)
		shared_resources.soles = soles
	else:
		soles = shared_resources.soles
	_retarget(driver, avatar.bones, avatar.legacy)
	_configure_avatar_visibility(avatar.first_person)
	_apply_materials()
	_configure_face()
	follow_pose()


func _fit_height() -> void:
	var world_to_skin := global_transform.affine_inverse()
	var bottom := INF
	var top := -INF
	for mesh in meshes:
		var bounds: AABB = (world_to_skin * mesh.global_transform) * mesh.get_aabb()
		bottom = minf(bottom, bounds.position.y)
		top = maxf(top, bounds.end.y)
	if crown_height > bottom and crown_height > 0.0:
		top = crown_height
	if is_finite(bottom) and is_finite(top) and top - bottom > 0.001:
		var fit := DRIVER_HEIGHT / (top - bottom)
		scale = Vector3.ONE * fit
		position.y = -bottom * fit


func _retarget(driver: Skeleton3D, bones: Dictionary, legacy := false) -> void:
	var driver_slots := TORSO.duplicate()
	var chains := [["hips", "spine", "chest", "upperChest", "neck", "head"]]
	var yaw_slots := {}
	for side in ["left", "right"]:
		var suffix := ".L" if side == "left" else ".R"
		for limb: String in LIMBS:
			driver_slots[side + limb] = LIMBS[limb] + suffix
		chains.append([side + "Shoulder", side + "UpperArm", side + "LowerArm", side + "Hand"])
		chains.append([side + "UpperLeg", side + "LowerLeg", side + "Foot"])
		if bones.has(side + "Toes") and skeleton.find_bone(bones[side + "Toes"]) >= 0:
			yaw_slots[bones[side + "Foot"]] = bones[side + "Toes"]
		for digit: String in FINGERS:
			var segments := ["Proximal", "Intermediate", "Distal"]
			if digit == "Thumb" and not legacy:
				segments = ["Metacarpal", "Proximal", "Distal"]
			for index in segments.size():
				driver_slots[side + digit + segments[index]] = "%s.%02d%s" % [FINGERS[digit], index + 1, suffix]

	var mapping := {}
	for slot: String in driver_slots:
		if bones.has(slot) and skeleton.find_bone(bones[slot]) >= 0 and driver.find_bone(driver_slots[slot]) >= 0:
			mapping[String(bones[slot])] = driver_slots[slot]
	var alignments := {}
	for chain: Array in chains:
		var previous := ""
		for slot: String in chain:
			var bone := String(bones.get(slot, ""))
			if not mapping.has(bone):
				continue
			if not previous.is_empty():
				alignments[previous] = bone
			previous = bone
	_configure_pose(driver, mapping, alignments, yaw_slots)


func _apply_materials() -> void:
	_shade_vrm_materials()


func _shade_vrm_materials(tint := Callable(), convert_all := false) -> void:
	for mesh in meshes:
		var source := mesh.mesh as ArrayMesh
		if source == null:
			continue
		if not shared_resources.shaded_meshes.has(source):
			var shaded: ArrayMesh
			for surface in source.get_surface_count():
				var material := source.surface_get_material(surface) as StandardMaterial3D
				if material == null:
					continue
				var is_toon := material.has_meta(&"vrm_mtoon") or material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
				if not convert_all and not is_toon:
					continue
				if shaded == null:
					shaded = source.duplicate() as ArrayMesh
				shaded.surface_set_material(surface, matte_material(material, tint))
			shared_resources.shaded_meshes[source] = shaded
		var shaded := shared_resources.shaded_meshes[source]
		if shaded != null:
			mesh.mesh = shaded
			if body_meshes.has(mesh):
				body_meshes[mesh] = shaded


func _configure_avatar_visibility(annotations: Dictionary) -> void:
	head_bone = avatar.bones["head"]
	var head := skeleton.find_bone(head_bone)
	for mesh in meshes:
		match annotations.get(mesh.name, "auto"):
			"both":
				continue
			"thirdpersononly":
				head_parts.append(mesh)
			"firstpersononly":
				_first_person_only.append(mesh)
				mesh.hide()
			_:
				var attachment := _bone_attachment(mesh)
				if attachment != null and _under_bone(attachment.get_bone_idx(), head):
					head_parts.append(mesh)
				elif mesh.skin != null and mesh.get_node_or_null(mesh.skeleton) == skeleton and mesh.mesh is ArrayMesh:
					body_meshes[mesh] = mesh.mesh


func _bone_attachment(node: Node3D) -> BoneAttachment3D:
	var parent := node.get_parent()
	while parent != null and parent != self:
		if parent is BoneAttachment3D and parent.get_parent() == skeleton:
			return parent
		parent = parent.get_parent()
	return null


func set_first_person(enabled: bool) -> void:
	var head := skeleton.find_bone(head_bone)
	for body in body_meshes:
		var source := body_meshes[body]
		var path := get_path_to(body)
		if enabled and not shared_resources.first_person_meshes.has(path):
			shared_resources.first_person_meshes[path] = _crop_head(body.skin, source, head)
		var cropped: ArrayMesh = shared_resources.first_person_meshes.get(path)
		if cropped == null:
			# Entirely head-bound meshes still cast their complete shadow.
			if enabled and not head_parts.has(body):
				head_parts.append(body)
		else:
			body.mesh = cropped if enabled else source
	for part in head_parts:
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if enabled \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for part in _first_person_only:
		part.visible = enabled
	_first_person = enabled
	_refresh_face()


## Detail tier from giant_visual: tier 2 (far) freezes the face at rest to save the per-frame work.
func set_detail_tier(tier: int) -> void:
	_detail_tier = tier
	_refresh_face()


func _configure_face() -> void:
	_face_rng.seed = hash(get_instance_id())
	var model := get_parent_node_3d()
	var model_from_skel := skeleton.global_transform if model == null \
			else model.global_transform.affine_inverse() * skeleton.global_transform
	_skel_from_model = model_from_skel.affine_inverse()
	_face_forward = (_skel_from_model.basis * Vector3.BACK).normalized()
	_face_up = (_skel_from_model.basis * Vector3.UP).normalized()
	_face_left = _face_up.cross(_face_forward).normalized()
	_head_index = skeleton.find_bone(head_bone)
	if _head_index >= 0:
		_head_rest = skeleton.get_bone_global_rest(_head_index).basis.orthonormalized().get_rotation_quaternion()

	_blink_binary = avatar.blink_binary
	for bind: Dictionary in avatar.blink:
		for mesh in meshes:
			if mesh.name == bind["node"] and int(bind["index"]) < mesh.get_blend_shape_count():
				_blink_targets.append([mesh, int(bind["index"]), float(bind["weight"])])
	if _blink_targets.is_empty():
		_blink_binary = false
		for mesh in meshes:
			var shape := _fallback_blink_shape(mesh)
			if shape >= 0:
				_blink_targets.append([mesh, shape, 1.0])

	if avatar.look_ranges.size() == 4:
		_look_ranges = avatar.look_ranges.duplicate()
	if avatar.look_at_type != "expression" and _head_index >= 0:
		for side in ["left", "right"]:
			var bone := skeleton.find_bone(avatar.bones.get(side + "Eye", &""))
			if bone < 0 or not _under_bone(bone, _head_index):
				continue
			var eye := EyeBone.new()
			eye.bone = bone
			eye.rest = skeleton.get_bone_rest(bone).basis.orthonormalized().get_rotation_quaternion()
			eye.global_rest = skeleton.get_bone_global_rest(bone).basis.orthonormalized().get_rotation_quaternion()
			eye.outward = 1.0 if side == "left" else -1.0
			_eyes.append(eye)
	_face_active = not _blink_targets.is_empty() or not _eyes.is_empty()
	_blink_wait = _face_rng.randf_range(0.6, BLINK_GAP.y)
	_glance_wait = _face_rng.randf_range(FEET_GLANCE_GAP.x, FEET_GLANCE_GAP.y)
	_refresh_face()


static func _fallback_blink_shape(mesh: MeshInstance3D) -> int:
	for shape_name in BLINK_FALLBACK_SHAPES:
		var index := mesh.find_blend_shape_by_name(shape_name)
		if index >= 0:
			return index
	# Prefixed VRoid exports, e.g. "Face.M_F00_000_Fcl_EYE_Close"; never the one-eye variants.
	var source := mesh.mesh
	if source is ArrayMesh:
		for index in (source as ArrayMesh).get_blend_shape_count():
			if String((source as ArrayMesh).get_blend_shape_name(index)).to_upper().ends_with("FCL_EYE_CLOSE"):
				return index
	return -1


func face_running() -> bool:
	return _face_active and _detail_tier < 2 and not _first_person


func _refresh_face() -> void:
	var run := face_running()
	if not run and is_processing():
		_reset_face()
	set_process(run)


func _reset_face() -> void:
	_blink_time = -1.0
	_saccade = Vector2.ZERO
	_saccade_target = Vector2.ZERO
	_feet_focus = 0.0
	_glance_left = 0.0
	_gaze = Vector2.ZERO
	_set_blink(0.0, true)
	for eye in _eyes:
		skeleton.set_bone_pose_rotation(eye.bone, eye.rest)


func _process(delta: float) -> void:
	if is_visible_in_tree():
		update_face(delta)


## One face step. Public so tests can drive it deterministically.
func update_face(delta: float) -> void:
	if not face_running():
		return
	var dt := clampf(delta, 0.0, 0.1)
	_step_blink(dt)
	_step_gaze(dt)


func trigger_blink() -> void:
	if _blink_time < 0.0 and not _blink_targets.is_empty():
		_blink_time = 0.0


func _step_blink(dt: float) -> void:
	if _blink_targets.is_empty():
		return
	if _blink_time < 0.0:
		_blink_wait -= dt
		if _blink_wait > 0.0:
			return
		_blink_time = 0.0
	_blink_time += dt
	var t := _blink_time
	var weight := 0.0
	if t < BLINK_CLOSE:
		weight = smoothstep(0.0, BLINK_CLOSE, t)
	elif t < BLINK_CLOSE + BLINK_HOLD:
		weight = 1.0
	elif t < BLINK_CLOSE + BLINK_HOLD + BLINK_OPEN:
		weight = 1.0 - smoothstep(0.0, BLINK_OPEN, t - BLINK_CLOSE - BLINK_HOLD)
	else:
		_blink_time = -1.0
		if not _blink_doubled and _face_rng.randf() < DOUBLE_BLINK_CHANCE:
			_blink_doubled = true
			_blink_wait = DOUBLE_BLINK_GAP
		else:
			_blink_doubled = false
			_blink_wait = _face_rng.randf_range(BLINK_GAP.x, BLINK_GAP.y)
	_set_blink(weight)


func _set_blink(weight: float, force := false) -> void:
	if _blink_binary:
		weight = 1.0 if weight > 0.5 else 0.0
	if not force and absf(weight - _blink_weight) < 0.0001:
		return
	_blink_weight = weight
	for target in _blink_targets:
		var mesh := target[0] as MeshInstance3D
		if is_instance_valid(mesh):
			mesh.set_blend_shape_value(target[1], weight * float(target[2]))


func blink_weight() -> float:
	return _blink_weight


func _step_gaze(dt: float) -> void:
	if _eyes.is_empty():
		return
	_saccade_wait -= dt
	if _saccade_wait <= 0.0:
		_saccade_wait = _face_rng.randf_range(SACCADE_GAP.x, SACCADE_GAP.y)
		# Fixations cluster near the centre and lean slightly downward, like a resting gaze.
		var spread := _face_rng.randf() * _face_rng.randf()
		_saccade_target = Vector2(_face_rng.randf_range(-1.0, 1.0) * SACCADE_YAW * (0.35 + spread),
				_face_rng.randf_range(-0.6, 1.0) * SACCADE_PITCH)
	_saccade = _saccade.lerp(_saccade_target, minf(dt * SACCADE_RATE, 1.0))

	if _glance_left > 0.0:
		_glance_left -= dt
	else:
		_glance_wait -= dt
		if _glance_wait <= 0.0:
			_glance_left = _face_rng.randf_range(FEET_GLANCE_TIME.x, FEET_GLANCE_TIME.y)
			_glance_wait = _face_rng.randf_range(FEET_GLANCE_GAP.x, FEET_GLANCE_GAP.y)
	var head_delta := _head_delta()
	var head_down := -(head_delta * _face_forward).dot(_face_up)
	var want_feet := maxf(smoothstep(HEAD_DOWN_FEET.x, HEAD_DOWN_FEET.y, head_down), 1.0 if _glance_left > 0.0 else 0.0)
	var was_down := _feet_focus >= 0.5
	_feet_focus = move_toward(_feet_focus, want_feet, dt * FEET_FOCUS_RATE)
	if (_feet_focus >= 0.5) != was_down and _face_rng.randf() < 0.5:
		trigger_blink() # Large gaze shifts naturally carry a blink.
	var feet := _feet_gaze(head_delta) + _saccade * 0.3
	set_gaze(_saccade.lerp(feet, _feet_focus))


## Head rotation relative to its rest, in skeleton space.
func _head_delta() -> Quaternion:
	var head := skeleton.get_bone_global_pose(_head_index).basis.orthonormalized().get_rotation_quaternion()
	return head * _head_rest.inverse()


## Head-relative gaze angles (degrees) toward the ground just ahead of the feet.
func _feet_gaze(head_delta: Quaternion) -> Vector2:
	var eye_center := Vector3.ZERO
	for eye in _eyes:
		eye_center += skeleton.get_bone_global_pose(eye.bone).origin
	eye_center /= float(_eyes.size())
	var direction := head_delta.inverse() * (_skel_from_model * FEET_TARGET - eye_center)
	var ahead := direction.dot(_face_forward)
	var side := direction.dot(_face_left)
	if ahead <= 0.0001:
		return Vector2(0.0, 90.0)
	return Vector2(rad_to_deg(atan2(side, ahead)),
			rad_to_deg(atan2(-direction.dot(_face_up), Vector2(side, ahead).length())))


## Points both eyes at a head-relative gaze (degrees, x: yaw +character-left, y: pitch +down).
## Rotations are built in the character frame and conjugated into each eye's rest frame, so
## VRM 1.0 (+Z, rolled eye rests) and VRM 0.x (-Z, identity rests) turn the same way.
func set_gaze(gaze: Vector2) -> void:
	_gaze = gaze
	for eye in _eyes:
		var bone_angles := eye_bone_angles(gaze, eye.outward)
		var turn := Quaternion(_face_up, deg_to_rad(bone_angles.x)) * Quaternion(_face_left, deg_to_rad(bone_angles.y))
		skeleton.set_bone_pose_rotation(eye.bone, eye.rest * (eye.global_rest.inverse() * turn * eye.global_rest))


## Bone yaw/pitch in degrees for one eye after the VRM range map and the hard safety caps.
func eye_bone_angles(gaze: Vector2, outward: float) -> Vector2:
	var horizontal := _look_ranges[1] if gaze.x * outward >= 0.0 else _look_ranges[0]
	var vertical := _look_ranges[2] if gaze.y >= 0.0 else _look_ranges[3]
	var yaw := minf(_range_map(absf(gaze.x), horizontal), EYE_MAX_YAW) * signf(gaze.x)
	var pitch := minf(_range_map(absf(gaze.y), vertical), EYE_MAX_DOWN if gaze.y >= 0.0 else EYE_MAX_UP) * signf(gaze.y)
	return Vector2(yaw, pitch)


static func _range_map(angle: float, range_map: Vector2) -> float:
	if range_map.x <= 0.0:
		range_map = DEFAULT_RANGE
	return clampf(angle, 0.0, range_map.x) / range_map.x * range_map.y


## World-space look direction of eye `index` (0 left, 1 right) for checks and debugging.
func eye_direction(index: int) -> Vector3:
	var eye := _eyes[index]
	var pose := skeleton.get_bone_global_pose(eye.bone).basis.orthonormalized().get_rotation_quaternion()
	return (skeleton.global_basis * (pose * eye.global_rest.inverse() * _face_forward)).normalized()


func face_debug() -> Dictionary:
	return {"blink_targets": _blink_targets.size(), "eyes": _eyes.size(), "running": face_running(),
		"processing": is_processing(), "gaze": _gaze, "feet_focus": _feet_focus, "blink": _blink_weight,
		"forward": _face_forward, "left": _face_left, "up": _face_up}


func _under_bone(bone: int, ancestor: int) -> bool:
	while bone >= 0:
		if bone == ancestor:
			return true
		bone = skeleton.get_bone_parent(bone)
	return false


func _bind_bone(skin: Skin, bind: int) -> int:
	var named := skin.get_bind_name(bind)
	return skeleton.find_bone(named) if not named.is_empty() else skin.get_bind_bone(bind)


func _crop_head(skin: Skin, source: ArrayMesh, head: int) -> ArrayMesh:
	var hidden_binds := PackedByteArray()
	hidden_binds.resize(skin.get_bind_count())
	for bind in hidden_binds.size():
		hidden_binds[bind] = int(_under_bone(_bind_bone(skin, bind), head))
	var result := ArrayMesh.new()
	result.blend_shape_mode = source.blend_shape_mode
	for shape in source.get_blend_shape_count():
		result.add_blend_shape(source.get_blend_shape_name(shape))

	for surface in source.get_surface_count():
		var arrays := source.surface_get_arrays(surface)
		if arrays[Mesh.ARRAY_BONES] != null and source.surface_get_primitive_type(surface) == Mesh.PRIMITIVE_TRIANGLES:
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var binds: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var head_vertices := PackedByteArray()
			head_vertices.resize(vertices.size())
			var influences := binds.size() / vertices.size()
			for vertex in vertices.size():
				var weight := 0.0
				for slot in influences:
					var index := vertex * influences + slot
					if hidden_binds[binds[index]]:
						weight += weights[index]
				head_vertices[vertex] = int(weight >= 0.5)

			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var count := vertices.size() if indices.is_empty() else indices.size()
			var kept := PackedInt32Array()
			for i in range(0, count - 2, 3):
				var a := i if indices.is_empty() else indices[i]
				var b := i + 1 if indices.is_empty() else indices[i + 1]
				var c := i + 2 if indices.is_empty() else indices[i + 2]
				if not (head_vertices[a] or head_vertices[b] or head_vertices[c]):
					kept.append(a)
					kept.append(b)
					kept.append(c)
			if kept.is_empty():
				continue
			arrays[Mesh.ARRAY_INDEX] = kept
		var flags := source.surface_get_format(surface) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		result.add_surface_from_arrays(source.surface_get_primitive_type(surface), arrays,
				source.surface_get_blend_shape_arrays(surface), {}, flags)
		result.surface_set_material(result.get_surface_count() - 1, source.surface_get_material(surface))
	return result if result.get_surface_count() > 0 else null


func _measure_soles(bones: Dictionary) -> void:
	var feet := PackedInt32Array([skeleton.find_bone(bones["leftFoot"]), skeleton.find_bone(bones["rightFoot"])])
	var points: Array[PackedVector3Array] = [PackedVector3Array(), PackedVector3Array()]
	for mesh in meshes:
		if mesh.skin == null or mesh.get_node_or_null(mesh.skeleton) != skeleton:
			continue
		_collect_foot_vertices(mesh, feet, points)

	var world_to_forward := Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO) * get_parent_node_3d().global_transform.affine_inverse()
	var rig_to_forward := world_to_forward * skeleton.global_transform
	for side in feet.size():
		var ankle := rig_to_forward * skeleton.get_bone_global_pose(feet[side])
		var toe := skeleton.find_bone(bones.get("leftToes" if side == 0 else "rightToes", &""))
		var heading := Vector3.FORWARD
		if toe >= 0:
			var toe_position := rig_to_forward * skeleton.get_bone_global_pose(toe).origin
			var toe_heading := (toe_position - ankle.origin).slide(Vector3.UP).normalized()
			if not toe_heading.is_zero_approx():
				heading = toe_heading
		var axes := Basis(Vector3.UP, atan2(-heading.x, -heading.z))
		soles.append(_measure_sole(points[side], rig_to_forward, ankle, axes))


func _collect_foot_vertices(mesh: MeshInstance3D, feet: PackedInt32Array,
		points: Array[PackedVector3Array]) -> void:
	var transforms: Array[Transform3D] = []
	var sides := PackedInt32Array()
	for bind in mesh.skin.get_bind_count():
		var bone := _bind_bone(mesh.skin, bind)
		transforms.append(skeleton.get_bone_global_pose(bone) * mesh.skin.get_bind_pose(bind) if bone >= 0 else Transform3D.IDENTITY)
		var side := -1
		if _under_bone(bone, feet[0]):
			side = 0
		elif _under_bone(bone, feet[1]):
			side = 1
		sides.append(side)

	for surface in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(surface)
		if arrays[Mesh.ARRAY_BONES] == null:
			continue
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var joints: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var influences := joints.size() / vertices.size()
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var seen := PackedByteArray()
		seen.resize(vertices.size())
		var count := vertices.size() if indices.is_empty() else indices.size()
		for i in count:
			var vertex := i if indices.is_empty() else indices[i]
			if seen[vertex]:
				continue
			seen[vertex] = 1
			var foot_weight := Vector2.ZERO
			var start := vertex * influences
			for weight_index in range(start, start + influences):
				var side := sides[joints[weight_index]]
				if side >= 0:
					foot_weight[side] += weights[weight_index]
			if maxf(foot_weight.x, foot_weight.y) < 0.45:
				continue
			var point := Vector3.ZERO
			for weight_index in range(start, start + influences):
				point += (transforms[joints[weight_index]] * vertices[vertex]) * weights[weight_index]
			var side := 0 if foot_weight.x > foot_weight.y else 1
			points[side].append(point)


static func _measure_sole(points: PackedVector3Array, rig_to_forward: Transform3D,
		ankle: Transform3D, axes: Basis) -> Sole:
	var low := INF
	var local_points := PackedVector3Array()
	var forward_to_shoe := axes.inverse()
	for point in points:
		var relative := forward_to_shoe * (rig_to_forward * point - ankle.origin)
		local_points.append(relative)
		low = minf(low, relative.y)
	var bottom := PackedVector2Array()
	for point in local_points:
		if point.y < low + 0.02:
			bottom.append(Vector2(point.x, point.z))
	var hull := Geometry2D.convex_hull(bottom) if bottom.size() >= 3 else PackedVector2Array()
	if hull.size() < 4:
		return null
	var bounds := Rect2(hull[0], Vector2.ZERO)
	for point in hull:
		bounds = bounds.expand(point)
	var sole := Sole.new()
	sole.offset = bounds.get_center()
	sole.half_extents = bounds.size * 0.5
	if minf(sole.half_extents.x, sole.half_extents.y) < 0.002:
		return null
	var center := Vector3(sole.offset.x, low, sole.offset.y)
	sole.bone_center = ankle.affine_inverse() * (ankle.origin + axes * center)
	# Geometry2D repeats the start vertex at the end. The footprint API closes the polygon itself.
	for i in hull.size() - 1:
		sole.outline.append((hull[i] - sole.offset) / sole.half_extents)
	return sole
