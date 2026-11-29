extends SceneTree
## Runtime importer, picker-to-round workflow, and all four built-in VRM skins.

const Loader := preload("res://scenes/vrm_loader.gd")
const Library := preload("res://scenes/vrm_library.gd")
const BuiltinSkins := preload("res://scenes/builtin_vrm_skins.gd")
const MAIN := preload("res://scenes/main.tscn")
const GIANT := preload("res://scenes/giant.tscn")

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# A unique App data directory is used by the test command, so test imports are disposable.
	if not OS.get_environment("XDG_DATA_HOME").contains("vrm-test"):
		push_error("Use an isolated XDG_DATA_HOME containing vrm-test for the VRM playtest.")
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	var source := args[0] if not args.is_empty() else "res://assets/characters/vrm/snow_fox.vrm"
	var bytes := Loader.read(source)
	var avatar := Loader.decode(bytes)
	_check(avatar.error.is_empty(), "VRM 1.0 loads via FileAccess and GLTFDocument: " + avatar.error)
	if avatar.scene == null:
		quit(1)
		return
	_check(not Loader.decode(bytes.slice(0, 32)).error.is_empty(), "Truncated GLB is rejected")
	var legacy := Loader.decode(_legacy_fixture(bytes))
	_check(legacy.error.is_empty() and legacy.legacy and legacy.bones.get("hips") == &"CustomPelvis",
			"VRM 0.x uses humanoid metadata with arbitrary joint names: " + legacy.error)
	_check(legacy.first_person.get(&"Face") == "thirdpersononly", "Legacy first-person mesh annotation is read")
	_check_pose(avatar, legacy)

	var sample := "user://Runtime Fox.vrm"
	_write(sample, bytes)
	var bad := "user://Broken.vrm"
	_write(bad, bytes.slice(0, 32))
	var game := MAIN.instantiate()
	root.add_child(game)
	current_scene = game
	await process_frame
	var view := game.get_node("Interface")
	var open := view.find_child("MenuSkins", true, false) as BaseButton
	open.pressed.emit()
	var panel := view.find_child("SkinManager", true, false) as Control
	_check(panel.visible, "Main menu opens the skin manager")
	var picker := view.get_node("VrmFilePicker") as FileDialog
	picker.file_selected.emit(bad)
	for i in 4:
		await process_frame
	_check(Library.files().is_empty() and Library.selected().is_empty(),
			"Invalid imports leave the library and player selection unchanged")
	picker.file_selected.emit(sample)
	for i in 4:
		await process_frame
	var selected := Library.selected()
	_check(selected == "Runtime Fox.vrm" and selected in Library.files()
			and not FileAccess.file_exists(Library.DIRECTORY.path_join(selected) + ".import"),
			"Picker copies and selects the raw VRM in user://")
	_check(view.handle_back() and not panel.visible, "Back closes the manager")
	game.start_sandbox()
	var giant := game.get_node("MapSlot").get_child(0).get_node("Giant")
	_check(giant.skin_name == &"Custom VRM", "New player giant uses the saved VRM")
	game.restart()
	giant = game.get_node("MapSlot").get_child(0).get_node("Giant")
	_check(giant.skin_name == &"Custom VRM", "Restart uses the saved VRM again")
	game.show_menu()
	game.start_growth_spectator()
	giant = game.get_node("MapSlot").get_child(0).get_node("Giant")
	_check(giant.skin_name != &"Custom VRM", "The AI giant uses an internal skin")
	game.show_menu()
	open.pressed.emit()
	var random := panel.find_child("RandomSkin", true, false) as Button
	random.button_pressed = true
	random.pressed.emit()
	(panel.find_child("UseVrm", true, false) as BaseButton).pressed.emit()
	_check(Library.selected().is_empty() and Library.active_avatar() == null, "Player can switch back to random skins")
	var imported := panel.find_child("ImportedSkin", true, false) as Button
	imported.button_pressed = true
	imported.pressed.emit()
	(panel.find_child("UseVrm", true, false) as BaseButton).pressed.emit()
	_check(Library.selected() == selected and Library.active_avatar() != null, "Player can reselect a saved file")
	(panel.find_child("RemoveVrm", true, false) as BaseButton).pressed.emit()
	(view.get("_skin_confirm") as ConfirmationDialog).confirmed.emit()
	_check(Library.files().is_empty() and Library.selected().is_empty(), "Deleting the active VRM restores random skins")
	game.queue_free()
	await process_frame
	quit(0 if _failures == 0 else 1)


func _check_pose(avatar: Loader.Avatar, legacy: Loader.Avatar) -> void:
	var giant := GIANT.instantiate()
	root.add_child(giant)
	var driver: Skeleton3D = giant.get_node("Model/metarig/Skeleton3D")
	_check(driver.get_bone_count() == 115 and driver.get_child_count() == 0,
			"Kawaii contributes only its driver skeleton")
	# Authored height in source model units, with the three new skins measured to the crown.
	var heights := {&"Snow Fox": 1.452811, &"つらら": 1.286142, &"witch": 1.512303,
		&"nekomimi": 1.433454, &"Custom VRM": 1.452811}
	_check(BuiltinSkins.SKINS.size() == heights.size() - 1, "The built-in catalog has exactly four entries")
	var fox_gaze: Array[Vector3] = []
	for skin_name: StringName in heights:
		giant._set_skin(skin_name, avatar if skin_name == &"Custom VRM" else null)
		giant.show_motion(0.0, -1.0, 0.0)
		var skin: Node3D = giant._active_skin
		_check(giant.skin_name == skin_name and absf(skin.scale.y * float(heights[skin_name]) - 1.7047) < 0.002,
				"%s fits the driver height" % skin_name)
		if skin_name not in [&"Snow Fox", &"Custom VRM"]:
			_check(skin.avatar.display_name == String(skin_name), "%s uses its VRM metadata title" % skin_name)
		_check(skin.soles.size() == 2 and skin.soles[0] != null and skin.soles[1] != null
				and skin.soles[0].outline.size() >= 8 and skin.soles[1].outline.size() >= 8,
				"%s builds both convex shoe outlines" % skin_name)
		_check(_shoes_touch_ground(skin), "%s rests both skinned shoes on the ground in idle" % skin_name)
		var body := skin.skeleton.find_child("Body", true, false) as MeshInstance3D
		var full := body.mesh
		var shoe := _shoe_material(full)
		_check(shoe != null and shoe.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL
				and not shoe.emission_enabled and shoe.roughness > 0.8,
				"%s tempers the shoe material" % skin_name)
		giant.set_first_person(true)
		var hair := skin.skeleton.find_child("Hair", true, false) as MeshInstance3D
		var face := skin.skeleton.find_child("Face", true, false) as MeshInstance3D
		_check(body.mesh != full and _shoe_material(body.mesh) == shoe
				and hair.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
				and face.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
				"%s crops the head and hair and retains visible shoes and head shadows" % skin_name)
		if skin_name in [&"つらら", &"nekomimi"]:
			_check(_material_matching(full, "CatEar") != null and _material_matching(body.mesh, "CatEar") == null,
					"%s crops the ears embedded in the body mesh" % skin_name)
		giant.set_first_person(false)
		_check(body.mesh == full and hair.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON,
				"%s restores the complete third-person mesh" % skin_name)
		var directions := _check_face(giant, skin, String(skin_name))
		if skin_name == &"Snow Fox":
			fox_gaze = directions
		if skin_name != &"Custom VRM":
			for frame in 45:
				giant.show_sit_idle(1.0 / 60.0, false)
			_check(_shoes_touch_ground(skin), "%s rests both skinned shoes on the ground while seated" % skin_name)
			giant.finish_sit_idle()
			giant.free()
			giant = GIANT.instantiate()
			root.add_child(giant)
	if legacy.scene != null:
		giant._set_skin(&"Snow Fox")
		giant._set_skin(&"Custom VRM", legacy)
		var skin: Node3D = giant._active_skin
		var rig: Skeleton3D = skin.skeleton
		var toe := rig.find_bone(legacy.bones["leftToes"])
		var foot := rig.find_bone(legacy.bones["leftFoot"])
		var direction := rig.to_global(rig.get_bone_global_pose(toe).origin) \
				- rig.to_global(rig.get_bone_global_pose(foot).origin)
		_check(direction.z < 0.0, "VRM 0.x faces gameplay forward")
		giant.show_motion(0.0, -1.0, 0.0)
		_check(legacy.blink.is_empty() and skin.face_debug()["blink_targets"] == 1,
				"VRM 0.x without blendShapeMaster falls back to Fcl_EYE_Close")
		var legacy_gaze := _check_face(giant, skin, "Legacy Fox")
		var same := legacy_gaze.size() == fox_gaze.size() and not fox_gaze.is_empty()
		for i in mini(legacy_gaze.size(), fox_gaze.size()):
			same = same and legacy_gaze[i].distance_to(fox_gaze[i]) <= fox_gaze[i].length() * 0.01 + 0.00001
		_check(same, "VRM 0.x and 1.0 builds of one model turn their eyes identically")
	giant.free()


## Blink, eye axes, safety caps, feet focus, and the tier-2 / first-person skips for one skin.
## Returns the eye turns (relative to neutral, in the giant's frame) for cross-version comparison.
func _check_face(giant: Node3D, skin: Node3D, label: String) -> Array[Vector3]:
	var turns: Array[Vector3] = []
	var info: Dictionary = skin.face_debug()
	_check(info["blink_targets"] >= 1 and info["eyes"] == 2 and info["running"],
			"%s finds its blink shape and both eye bones" % label)
	if info["blink_targets"] < 1 or info["eyes"] != 2:
		return turns
	var target: Array = skin._blink_targets[0]
	var face := target[0] as MeshInstance3D
	var shape_name := String((face.mesh as ArrayMesh).get_blend_shape_name(target[1]))
	_check(shape_name.to_upper().ends_with("FCL_EYE_CLOSE"), "%s blinks with Fcl_EYE_Close (%s)" % [label, shape_name])

	skin.trigger_blink()
	var peak := 0.0
	var reopened := false
	for frame in 30:
		skin.update_face(1.0 / 60.0)
		var value := face.get_blend_shape_value(target[1])
		peak = maxf(peak, value)
		reopened = reopened or (peak > 0.99 and value < 0.001 and skin.blink_weight() < 0.001)
	_check(peak > 0.99 and reopened,
			"%s closes fully and reopens within half a second" % label)
	var blinks := 0
	var closed := false
	var worst_up := 0.0
	var rig: Skeleton3D = skin.skeleton
	for frame in 60 * 30:
		skin.update_face(1.0 / 60.0)
		if skin.blink_weight() > 0.9 and not closed:
			blinks += 1
		closed = skin.blink_weight() > 0.9
		if frame % 5 == 0:
			worst_up = maxf(worst_up, _eye_elevation(skin, 0))
	_check(blinks >= 4 and blinks <= 16, "%s blinks periodically (%d in 30 s)" % [label, blinks])
	_check(worst_up <= 6.05, "%s never lifts the iris more than 6° during idle saccades (%.2f°)" % [label, worst_up])

	var left_eye := rig.get_bone_global_pose(skin._eyes[0].bone).origin
	var right_eye := rig.get_bone_global_pose(skin._eyes[1].bone).origin
	_check((left_eye - right_eye).dot(info["left"]) > 0.0, "%s resolves character-left on the leftEye side" % label)

	var model := skin.get_parent_node_3d()
	var giant_left := (model.global_basis * Vector3.RIGHT).normalized()
	var giant_up := (model.global_basis * Vector3.UP).normalized()
	skin.set_gaze(Vector2.ZERO)
	var neutral: Array[Vector3] = [skin.eye_direction(0), skin.eye_direction(1)]
	var probes := [Vector2(40.0, 0.0), Vector2(-40.0, 0.0), Vector2(0.0, 40.0), Vector2(0.0, -90.0)]
	var ok_left := true
	var ok_down := true
	for probe: Vector2 in probes:
		skin.set_gaze(probe)
		for eye in 2:
			var turned: Vector3 = skin.eye_direction(eye)
			var delta := turned - neutral[eye]
			turns.append(model.global_basis.inverse() * delta)
			if probe.x != 0.0:
				ok_left = ok_left and signf(delta.dot(giant_left)) == signf(probe.x) and absf(delta.dot(giant_up)) < 0.01
			else:
				ok_down = ok_down and signf(delta.dot(giant_up)) == -signf(probe.y)
	_check(ok_left, "%s yaw turns both eyes toward the gaze side without vertical drift" % label)
	_check(ok_down, "%s pitch turns both eyes down for positive gaze and up for negative" % label)
	skin.set_gaze(Vector2(0.0, -90.0))
	var up_angle := rad_to_deg(neutral[0].angle_to(skin.eye_direction(0)))
	skin.set_gaze(Vector2(90.0, 90.0))
	var far_angle := rad_to_deg(neutral[0].angle_to(skin.eye_direction(0)))
	_check(up_angle <= 6.01 and far_angle <= 19.0, "%s caps the eye bones (up %.2f°, corner %.2f°)" % [label, up_angle, far_angle])

	# Head pitched 35° down hands the eyes to the feet: below the head line, never above it.
	var head: int = skin._head_index
	var head_pose: Quaternion = rig.get_bone_pose_rotation(head)
	var parent_rot := rig.get_bone_global_pose(rig.get_bone_parent(head)).basis.orthonormalized().get_rotation_quaternion()
	var world_down := Quaternion(info["left"], deg_to_rad(35.0)) * rig.get_bone_global_pose(head).basis.orthonormalized().get_rotation_quaternion()
	rig.set_bone_pose_rotation(head, parent_rot.inverse() * world_down)
	for frame in 60:
		skin.update_face(1.0 / 60.0)
	var gaze: Vector2 = skin.face_debug()["gaze"]
	_check(skin.face_debug()["feet_focus"] > 0.99 and gaze.y > 15.0 and absf(gaze.x) < 12.0 and _eye_elevation(skin, 0) < 0.0,
			"%s looks at its feet when the head bows (gaze %s)" % [label, gaze])
	rig.set_bone_pose_rotation(head, head_pose)

	giant.set_detail_tier(2)
	var at_rest: bool = rig.get_bone_pose_rotation(skin._eyes[0].bone).is_equal_approx(skin._eyes[0].rest) \
			and skin.blink_weight() == 0.0
	_check(not skin.face_running() and not skin.is_processing() and at_rest, "%s freezes the face at rest on detail tier 2" % label)
	giant.set_detail_tier(0)
	_check(skin.face_running() and skin.is_processing(), "%s resumes the face up close" % label)
	giant.set_first_person(true)
	_check(not skin.face_running(), "%s skips the face in first person" % label)
	giant.set_first_person(false)
	_check(skin.face_running(), "%s resumes the face in third person" % label)
	return turns


## Elevation in degrees of an eye's look direction above its head's own forward line.
func _eye_elevation(skin: Node3D, eye: int) -> float:
	var rig: Skeleton3D = skin.skeleton
	var head_delta: Quaternion = skin._head_delta()
	var face_up: Vector3 = skin._face_up
	var up := (rig.global_basis * (head_delta * face_up)).normalized()
	return rad_to_deg(asin(clampf(skin.eye_direction(eye).dot(up), -1.0, 1.0)))


func _shoe_material(mesh: Mesh) -> StandardMaterial3D:
	return _material_matching(mesh, "Shoes")


func _material_matching(mesh: Mesh, fragment: String) -> StandardMaterial3D:
	for index in mesh.get_surface_count():
		var material := mesh.surface_get_material(index) as StandardMaterial3D
		if material != null and material.resource_name.contains(fragment):
			return material
	return null


func _shoes_touch_ground(skin: Node3D) -> bool:
	var rig: Skeleton3D = skin.skeleton
	var bones: Dictionary = skin.avatar.bones
	var feet := PackedInt32Array([rig.find_bone(bones["leftFoot"]), rig.find_bone(bones["rightFoot"])])
	var points: Array[PackedVector3Array] = [PackedVector3Array(), PackedVector3Array()]
	for mesh: MeshInstance3D in skin.meshes:
		if mesh.skin != null and mesh.get_node_or_null(mesh.skeleton) == rig:
			skin._collect_foot_vertices(mesh, feet, points)
	for sole_points in points:
		var lowest := INF
		for point in sole_points:
			lowest = minf(lowest, rig.to_global(point).y)
		# At 25.2 m height, allow the skinned surface 0.0014 of actor height around its contact plane.
		if absf(lowest) > 0.035:
			return false
	return true


func _legacy_fixture(bytes: PackedByteArray) -> PackedByteArray:
	var json_end := 20 + bytes.decode_u32(12)
	var gltf: Dictionary = JSON.parse_string(bytes.slice(20, json_end).get_string_from_utf8())
	var vrm: Dictionary = gltf.extensions["VRMC_vrm"]
	var bones := []
	for slot: String in vrm.humanoid.humanBones:
		var index: int = vrm.humanoid.humanBones[slot].node
		bones.append({"bone": slot, "node": index})
		if slot == "hips":
			gltf.nodes[index].name = "CustomPelvis"
	# Turn the source from VRM 1.0 +Z to VRM 0.x -Z.
	gltf.nodes.append({"name": "LegacyOrientation", "rotation": [0, 1, 0, 0], "children": gltf.scenes[0].nodes})
	gltf.scenes[0].nodes = [gltf.nodes.size() - 1]
	gltf.extensions = {"VRM": {"specVersion": "0.0", "meta": {"title": "Legacy Fox"},
		"humanoid": {"humanBones": bones},
		"firstPerson": {"meshAnnotations": [{"mesh": 0, "firstPersonFlag": "ThirdPersonOnly"}],
			"lookAtTypeName": "Bone"}}}
	# Same eye limits as the 1.0 source, in the 0.x curve-map layout.
	for key: String in ["HorizontalInner", "HorizontalOuter", "VerticalDown", "VerticalUp"]:
		var source: Dictionary = vrm.lookAt["rangeMap" + key]
		gltf.extensions.VRM.firstPerson["lookAt" + key] = {"curve": [0, 0, 0, 1, 1, 1, 1, 0],
			"xRange": source.inputMaxValue, "yRange": source.outputScale}
	gltf.extensionsUsed = ["KHR_texture_transform", "KHR_materials_unlit", "VRM"]
	var json := JSON.stringify(gltf).to_utf8_buffer()
	while json.size() % 4 != 0:
		json.append(32)
	var result := bytes.slice(0, 20)
	result.append_array(json)
	result.append_array(bytes.slice(json_end))
	result.encode_u32(8, result.size())
	result.encode_u32(12, json.size())
	return result


func _write(path: String, bytes: PackedByteArray) -> void:
	var output := FileAccess.open(path, FileAccess.WRITE)
	output.store_buffer(bytes)
	output.close()


func _check(condition: bool, summary: String) -> void:
	if condition:
		print("PASS ", summary)
	else:
		_failures += 1
		printerr("FAIL ", summary)
