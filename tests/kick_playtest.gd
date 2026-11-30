extends SceneTree
## Automated biomechanical, visual-contact, multi-skin, and preview-scene verification
## for the giant's low direct kick (不抬脚的小幅度踢腿) animation (unintegrated test stage).

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	seed(20261130)
	await _verify_driver_kick_biomechanics()
	await _verify_walk_transition_and_pause_freeze()
	await _verify_all_vrm_skins()
	await _verify_preview_scene_end_to_end()
	await process_frame
	print("Kick tests: %d passed, %d failed" % [_checks - _failures, _failures])
	quit(1 if _failures else 0)


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if condition:
		print("PASS  ", description)
	else:
		_failures += 1
		push_error("FAIL  " + description)


func _verify_driver_kick_biomechanics() -> void:
	var giant := (load("res://scenes/giant.tscn") as PackedScene).instantiate() as CharacterBody3D
	root.add_child(giant)
	await process_frame
	giant.call("_set_skin", &"Snow Fox")
	giant.show_motion(0.0, -1.0, 0.0)

	var skel: Skeleton3D = giant.get_node("Model/metarig/Skeleton3D")
	var idx_hip := skel.find_bone("spine")
	var idx_chest := skel.find_bone("spine.003")
	var idx_thigh_r := skel.find_bone("thigh.R")
	var idx_knee_r := skel.find_bone("shin.R")
	var idx_foot_l := skel.find_bone("foot.L")
	var idx_foot_r := skel.find_bone("foot.R")
	var idx_hand_l := skel.find_bone("hand.L")

	var idle_hip := skel.get_bone_global_pose(idx_hip).origin
	var idle_chest := skel.get_bone_global_pose(idx_chest).origin
	var idle_foot_l := skel.get_bone_global_pose(idx_foot_l).origin
	var idle_foot_r := skel.get_bone_global_pose(idx_foot_r).origin
	var idle_hand_l := skel.get_bone_global_pose(idx_hand_l).origin
	var sole_below_ankle: float = -giant._right.sole_offset.y

	var duration: float = giant.KICK_DURATION
	var impact_time: float = giant.KICK_IMPACT_TIME
	_check(duration >= 0.6 and duration <= 1.2,
			"Kick is a fast compact commit (%.2fs reference duration)" % duration)
	_check(impact_time > 0.2 and impact_time < 0.7,
			"Kick impact lands in the middle of the timeline (t=%.3f)" % impact_time)

	var steps := 240
	var dt := duration / float(steps)
	var impact_count := 0
	var impact_t := -1.0
	var max_lift := 0.0
	var max_forward := 0.0
	var max_hip_drop := 0.0
	var max_chest_shift := 0.0
	var max_left_slip := 0.0
	var min_sole_clearance := INF
	var max_frame_hip_jump := 0.0
	var max_frame_foot_jump := 0.0
	var max_frame_hand_jump := 0.0
	var impact_foot := Vector3.ZERO
	var impact_knee_bend := -1.0
	var prev_hip := idle_hip
	var prev_foot := idle_foot_r
	var prev_hand := idle_hand_l

	for step in steps + 1:
		var t := float(step) / float(steps)
		var res: Dictionary = giant.show_kick(t, dt)
		var hip := skel.get_bone_global_pose(idx_hip).origin
		var chest := skel.get_bone_global_pose(idx_chest).origin
		var thigh := skel.get_bone_global_pose(idx_thigh_r).origin
		var knee := skel.get_bone_global_pose(idx_knee_r).origin
		var foot_l := skel.get_bone_global_pose(idx_foot_l).origin
		var foot_r := skel.get_bone_global_pose(idx_foot_r).origin
		var hand_l := skel.get_bone_global_pose(idx_hand_l).origin

		max_lift = maxf(max_lift, foot_r.y - idle_foot_r.y)
		max_forward = maxf(max_forward, foot_r.z - idle_foot_r.z)
		max_hip_drop = maxf(max_hip_drop, idle_hip.y - hip.y)
		max_chest_shift = maxf(max_chest_shift, Vector2(chest.x - idle_chest.x, chest.z - idle_chest.z).length())
		max_left_slip = maxf(max_left_slip, foot_l.distance_to(idle_foot_l))
		min_sole_clearance = minf(min_sole_clearance, foot_r.y - sole_below_ankle)
		max_frame_hip_jump = maxf(max_frame_hip_jump, hip.distance_to(prev_hip))
		max_frame_foot_jump = maxf(max_frame_foot_jump, foot_r.distance_to(prev_foot))
		max_frame_hand_jump = maxf(max_frame_hand_jump, hand_l.distance_to(prev_hand))
		if res["impact_just_hit"]:
			impact_count += 1
			impact_t = t
			impact_foot = foot_r
			var v1 := (knee - thigh).normalized()
			var v2 := (foot_r - knee).normalized()
			impact_knee_bend = rad_to_deg(acos(clampf(v1.dot(v2), -1.0, 1.0)))
		if absf(t - impact_time) < 0.0001:
			_check(String(res["phase"]) == "hold", "Impact frame reports the hold phase")
		prev_hip = hip
		prev_foot = foot_r
		prev_hand = hand_l

	var end_hip := skel.get_bone_global_pose(idx_hip).origin
	var end_foot_r := skel.get_bone_global_pose(idx_foot_r).origin
	var end_foot_l := skel.get_bone_global_pose(idx_foot_l).origin

	_check(impact_count == 1 and impact_t >= 0.0 and absf(impact_t - impact_time) <= dt + 0.001,
			"Kick emits exactly one impact event at t=%.3f (got %d at %.3f)" % [impact_time, impact_count, impact_t])
	_check(max_lift > 0.02 and max_lift < 0.12,
			"Kicking foot stays near the ground without a chamber lift (max +%.3f skeleton units)" % max_lift)
	_check(max_forward > 0.20 and max_forward < 0.45,
			"Kicking foot reaches forward with a compact low snap (max +%.3f)" % max_forward)
	_check(max_hip_drop > 0.005 and max_hip_drop < 0.09,
			"Pelvis answers with a small weight shift, not a deep crouch (drop %.4f)" % max_hip_drop)
	_check(max_left_slip < 0.001,
			"Support foot stays planted with zero slip through the kick (slip=%.5f)" % max_left_slip)
	_check(min_sole_clearance > -0.004,
			"Kicking shoe never sinks into the ground (min sole clearance %.4f)" % min_sole_clearance)
	_check(impact_foot.x < -0.05 and impact_foot.z > idle_foot_r.z + 0.25,
			"Impact lands on the right side and clearly in front (%s)" % impact_foot)
	_check(impact_knee_bend > 5.0 and impact_knee_bend < 80.0,
			"Knee stays softly bent instead of snapping straight (%.1f deg)" % impact_knee_bend)
	_check(end_hip.distance_to(idle_hip) < 0.04 and end_foot_r.distance_to(idle_foot_r) < 0.006
			and end_foot_l.distance_to(idle_foot_l) < 0.006,
			"Animation finishes back at the standing idle stance")
	_check(max_frame_hip_jump < 0.06 and max_frame_foot_jump < 0.12 and max_frame_hand_jump < 0.06,
			"All joints move continuously without teleports (hip=%.4f foot=%.4f hand=%.4f)" % [
				max_frame_hip_jump, max_frame_foot_jump, max_frame_hand_jump])
	_check(max_chest_shift < 0.10,
			"Torso only counter-leans a little (max chest shift %.3f)" % max_chest_shift)

	# Finish mid-pose and blend smoothly back into idle locomotion.
	var pre_exit := skel.get_bone_global_pose(idx_foot_r).origin
	giant.finish_kick()
	giant.show_motion(0.0, -1.0, 1.0 / 60.0)
	_check(skel.get_bone_global_pose(idx_foot_r).origin.distance_to(pre_exit) < 0.08,
			"Exiting the kick back to show_motion blends without an instant snap")
	giant.free()


func _verify_walk_transition_and_pause_freeze() -> void:
	var giant := (load("res://scenes/giant.tscn") as PackedScene).instantiate() as CharacterBody3D
	var floor := StaticBody3D.new()
	var ground_shape := BoxShape3D.new()
	ground_shape.size = Vector3(30.0, 1.0, 30.0)
	var ground_collision := CollisionShape3D.new()
	ground_collision.shape = ground_shape
	floor.add_child(ground_collision)
	floor.position.y = -0.5
	root.add_child(floor)
	root.add_child(giant)
	giant.position.y = 0.02
	await process_frame
	giant.call("_set_skin", &"Snow Fox")
	var skel: Skeleton3D = giant.get_node("Model/metarig/Skeleton3D")
	var idx_hip := skel.find_bone("spine")
	var idx_foot_r := skel.find_bone("foot.R")

	# Enter the kick while a walking shoe is already airborne.
	var had_locked_foot := false
	for i in 105:
		await physics_frame
		giant.velocity = Vector3(0.0, -1.0, -7.0)
		giant.move_and_slide()
		giant.show_motion(7.0, -1.0, 1.0 / 60.0)
		if giant.heavy_step_preview().get("locked", false):
			had_locked_foot = true
			break
	var pre_hip := skel.get_bone_global_pose(idx_hip).origin
	var pre_foot := skel.get_bone_global_pose(idx_foot_r).origin
	giant.show_kick(0.0, 1.0 / 60.0)
	_check(had_locked_foot and giant.heavy_step_preview().is_empty(),
			"Entering a kick cancels the pending walking footfall")
	var entry_hip_jump := skel.get_bone_global_pose(idx_hip).origin.distance_to(pre_hip)
	var entry_foot_jump := skel.get_bone_global_pose(idx_foot_r).origin.distance_to(pre_foot)
	_check(entry_hip_jump < 0.005 and entry_foot_jump < 0.005,
			"Entering the kick from walking blends smoothly (hip=%.5f foot=%.5f)" % [
				entry_hip_jump, entry_foot_jump])

	# Advance into the chamber and freeze with delta = 0.
	for i in 60:
		giant.show_kick(0.30 * float(i + 1) / 60.0, 1.0 / 60.0)
	var frozen_hair: float = giant._hair_bounce
	var frozen_hip := skel.get_bone_global_pose(idx_hip).origin
	var frozen_foot := skel.get_bone_global_pose(idx_foot_r).origin
	var frozen_eye: Vector2 = giant.get("_eye_gaze")
	for i in 15:
		giant.show_kick(0.30, 0.0)
	_check(is_equal_approx(giant._hair_bounce, frozen_hair)
			and skel.get_bone_global_pose(idx_hip).origin.is_equal_approx(frozen_hip)
			and skel.get_bone_global_pose(idx_foot_r).origin.is_equal_approx(frozen_foot)
			and (giant.get("_eye_gaze") as Vector2).is_equal_approx(frozen_eye),
			"Pause (delta=0) freezes kick pose, hair springs, and eye gaze")

	var exit_from := skel.get_bone_global_pose(idx_foot_r).origin
	giant.finish_kick()
	giant.show_motion(0.0, -1.0, 1.0 / 60.0)
	_check(skel.get_bone_global_pose(idx_foot_r).origin.distance_to(exit_from) < 0.08,
			"Exiting the kick from the windup blends smoothly")
	giant.free()
	floor.free()


func _verify_all_vrm_skins() -> void:
	var catalog := preload("res://scenes/builtin_vrm_skins.gd")
	for sname: StringName in catalog.SKINS:
		var giant := (load("res://scenes/giant.tscn") as PackedScene).instantiate() as CharacterBody3D
		root.add_child(giant)
		await process_frame
		giant.call("_set_skin", sname)
		giant.show_motion(0.0, -1.0, 0.0)
		var model: Node3D = giant.get_node("Model")
		var driver: Skeleton3D = giant.get_node("Model/metarig/Skeleton3D")
		var driver_foot := driver.find_bone("foot.R")
		var skin: Node3D = giant._active_skin
		var skin_foot: int = skin.skeleton.find_bone(skin.avatar.bones["rightFoot"])
		var idle_driver_world := driver.to_global(driver.get_bone_global_pose(driver_foot).origin)
		var idle_skin_world: Vector3 = skin.skeleton.to_global(skin.skeleton.get_bone_global_pose(skin_foot).origin)
		var idle_driver := model.to_local(idle_driver_world)
		var idle_skin := model.to_local(idle_skin_world)
		var idle_right_low := _sole_lowest(skin, true)
		var idle_left_low := _sole_lowest(skin, false)

		var steps := 120
		var dt: float = giant.KICK_DURATION / float(steps)
		var max_driver_lift := 0.0
		var max_skin_lift := 0.0
		var max_track_error := 0.0
		var max_right_low := -INF
		var min_right_low := INF
		var max_left_low := -INF
		var min_left_low := INF
		for step in steps + 1:
			var t := float(step) / float(steps)
			giant.show_kick(t, dt)
			var driver_world := driver.to_global(driver.get_bone_global_pose(driver_foot).origin)
			var skin_world: Vector3 = skin.skeleton.to_global(skin.skeleton.get_bone_global_pose(skin_foot).origin)
			var driver_now := model.to_local(driver_world)
			var skin_now := model.to_local(skin_world)
			max_driver_lift = maxf(max_driver_lift, driver_world.y - idle_driver_world.y)
			max_skin_lift = maxf(max_skin_lift, skin_world.y - idle_skin_world.y)
			max_track_error = maxf(max_track_error,
					(skin_now - idle_skin).distance_to(driver_now - idle_driver))
			var right_low := _sole_lowest(skin, true)
			var left_low := _sole_lowest(skin, false)
			max_right_low = maxf(max_right_low, right_low)
			min_right_low = minf(min_right_low, right_low)
			max_left_low = maxf(max_left_low, left_low)
			min_left_low = minf(min_left_low, left_low)
		giant.finish_kick()
		_check(max_driver_lift > 0.5 and max_skin_lift > 0.5,
				"%s clears the kicking shoe off the ground (driver +%.2fm skin +%.2fm)" % [
					sname, max_driver_lift, max_skin_lift])
		_check(max_track_error < 0.30,
				"%s shoed foot follows the driver's kick path (max delta %.3fm)" % [sname, max_track_error])
		_check(min_right_low > -0.06 and max_right_low > 0.25 and max_right_low < 1.5,
				"%s kicking shoe skims the ground without a high lift (low %.2f..%.2f)" % [
					sname, min_right_low, max_right_low])
		_check(min_left_low > -0.06 and max_left_low < 0.10,
				"%s support shoe stays planted on the ground (low %.2f..%.2f)" % [
					sname, min_left_low, max_left_low])
		_check(absf(idle_right_low) < 0.05 and absf(idle_left_low) < 0.05,
				"%s rests both shoes on the ground before the kick" % sname)
		giant.free()


func _verify_preview_scene_end_to_end() -> void:
	var preview: Node3D = (load("res://tests/kick_preview.tscn") as PackedScene).instantiate()
	root.add_child(preview)
	await process_frame
	preview.reset_preview(false)

	var st0: Dictionary = preview.get_preview_state()
	_check(String(st0["phase"]) == "plant" and not st0["impact_triggered"]
			and is_equal_approx(float(st0["progress"]), 0.0),
			"Preview starts at the planted part of the kick")

	var dt := 0.02
	for i in 15:
		preview.step_preview(dt)
	var st1: Dictionary = preview.get_preview_state()
	_check(float(st1["progress"]) > 0.25 and float(st1["progress"]) < 0.45,
			"Preview advances through the windup (progress %.2f)" % float(st1["progress"]))
	for i in 4:
		preview.step_preview(dt)
	var st2: Dictionary = preview.get_preview_state()
	_check(bool(st2["impact_triggered"]),
			"Preview fires the impact feedback at the contact beat")
	_check((st2["foot_world"] as Vector3).y > 1.0,
			"Preview reports the kicked foot above the ground at impact (y=%.2f)" % [
				(st2["foot_world"] as Vector3).y])
	for i in 50:
		preview.step_preview(dt)
	var st3: Dictionary = preview.get_preview_state()
	_check(bool(st3["looping"]) and float(st3["progress"]) < 0.5,
			"Preview loops back to the start after a completed kick (progress %.2f)" % float(st3["progress"]))
	preview.queue_free()
	await process_frame


## Lowest world-space Y of the skinned shoe vertices weighted to one foot (as vrm_playtest).
func _sole_lowest(skin: Node3D, right: bool) -> float:
	var rig: Skeleton3D = skin.skeleton
	var bones: Dictionary = skin.avatar.bones
	var feet := PackedInt32Array([rig.find_bone(bones["leftFoot"]), rig.find_bone(bones["rightFoot"])])
	var points: Array[PackedVector3Array] = [PackedVector3Array(), PackedVector3Array()]
	for mesh: MeshInstance3D in skin.meshes:
		if mesh.skin != null and mesh.get_node_or_null(mesh.skeleton) == rig:
			skin._collect_foot_vertices(mesh, feet, points)
	var lowest := INF
	for point in points[1 if right else 0]:
		lowest = minf(lowest, rig.to_global(point).y)
	return lowest
