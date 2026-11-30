extends SceneTree
## 200 m giant view probe: four fixed views (overview, looking down at the feet, the moment
## a stomp flattens a block, footprint close-up) plus the live game camera. For every view
## it waits for the scene to settle, averages FPS / draw calls / primitives / objects over
## FRAMES frames from the Godot Performance monitors and saves a screenshot.
##
## Needs a real window. Run it ONLY inside an isolated virtual display (AGENTS.md):
##
##   Xvfb :97 -screen 0 1920x1080x24 & XVPID=$!
##   XDG_DATA_HOME="$PWD/build/xdg" DISPLAY=:97 timeout 600 godot --path . --gpu-index 0 \
##       --resolution 1280x720 --script res://tests/giant_view_probe.gd -- --tag=after --profile=desktop
##   kill $XVPID
##
## `--gpu-index 0` pins Vulkan to the AMD Renoir iGPU (GPU1 is the NVIDIA dGPU); check the
## "Using Device" line in the log. `--profile=android` mirrors the shipped Android project
## overrides (Mobile renderer, MSAA off from `msaa_3d.mobile=0`) at a 20:9 1600x720 phone
## landscape size. It is a same-machine emulation, NOT a phone measurement.
##
## Android profile: pass `--resolution 1600x720` instead.
## Screenshots: res://build/tmp/giant_view/<tag>_<profile>_<view>.png
## The probe prints only and always exits 0; it is not part of the gameplay suite.

const HEIGHT := 200.0
const FRAMES := 90
const SETTLE := 45
const WARM_FRAMES := 600
const WARM_FPS := 20.0
const WARM_RUN := 30
const SHOTS := "res://build/tmp/giant_view/"

var _game: Node
var _round: Node
var _district: Node
var _giant: Node3D
var _camera: Camera3D
var _tag := "probe"
var _profile := "desktop"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--tag="):
			_tag = arg.trim_prefix("--tag=")
		elif arg.begins_with("--profile="):
			_profile = arg.trim_prefix("--profile=")
	# Window size comes from `--resolution` (1280x720 desktop, 1600x720 android profile).
	if _profile == "android":
		root.msaa_3d = Viewport.MSAA_DISABLED
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOTS))
	seed(4242)
	_game = load("res://scenes/main.tscn").instantiate()
	_game.settings_path = "user://giant-view-probe-%d.cfg" % OS.get_process_id()
	root.add_child(_game)
	await process_frame
	var sandbox: Dictionary = _game.default_mode_settings(0)
	sandbox.merge({"giant_count": 1, "npc_initial": 0, "npc_respawn": false,
			"giant_height": HEIGHT, "giant_max_height": maxf(HEIGHT, 500.0)}, true)
	_game.save_all_mode_settings(sandbox, _game.default_mode_settings(1),
			_game.default_mode_settings(2))
	_game.start_sandbox()
	_round = _game.get_node("MapSlot/Round")
	_district = _round.get_node("District")
	_giant = _round.get_node("Giant")
	_camera = _round.get_node("Orbit/Arm/Camera")
	# Pre-warm footprint shader so its first-frame compile doesn't skew steady-state FPS.
	var effects := _round.get_node("Effects")
	effects.footfall_effect(Vector3(0.0, 0.0, 0.0), 0.0, Vector2(2.0, 4.0), false, 40.0, false)
	var warm := await _warm_up()
	var window := DisplayServer.window_get_size()
	print("GIANT_VIEW tag=%s profile=%s window=%dx%d msaa=%d renderer=%s adapter=%s warm=%d height=%.1f" % [
		_tag, _profile, window.x, window.y, root.msaa_3d,
		ProjectSettings.get_setting("rendering/renderer/rendering_method"),
		RenderingServer.get_video_adapter_name(), warm, _giant_height()])
	var h := _giant_height()
	var feet := _giant.global_position
	var forward := -_giant.global_basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length() > 0.01 else Vector3.FORWARD
	var side := forward.cross(Vector3.UP).normalized()
	# 1. Overview: high behind the giant, looking far across the city & Y-river.
	await _measure("overview", _view(feet - forward * h * 0.9 + Vector3.UP * h * 1.55,
			feet + forward * h * 2.4))
	var bnode := _district.get_node_or_null("BuildingBatches")
	if bnode != null:
		print("GIANT_VIEW overview_batches %s" % [bnode.call(&"stats")])
	# 2. Looking down at the feet: the real first-person camera, pitched fully down.
	_round.call(&"set_camera_view", 2)
	Input.action_press("look_down")
	for frame in 150:
		await process_frame
	Input.action_release("look_down")
	await _measure("feet_down", null)
	_round.call(&"set_camera_view", 0)
	# 3. Footprint close-up on open plaza/park ground (not water or buildings).
	var half := Vector2(h * 0.034, h * 0.075)
	var print_at := _open_ground(Vector3(0.0, 0.0, 0.0), half.y * 2.2, h * 1.5)
	effects.footfall_effect(print_at, _giant.global_rotation.y, half, false, h, true)
	var fp_from := _clear_camera_pos(print_at,
			print_at - forward * half.y * 2.2 + side * half.y * 0.6 + Vector3.UP * half.y * 1.9, 12.0)
	await _measure("footprint", _view(fp_from, print_at), 6)
	# 4. Stomp: flatten a low-rise south-west cluster so no tower hides the collapse.
	var stomp_center := _nearest_building(Vector3(-500.0, 0.0, 580.0), 70.0)
	var struck := _stomp(stomp_center, 52.0)
	var stomp_from := _clear_camera_pos(stomp_center,
			stomp_center + Vector3(-48.0, 42.0, 66.0), 10.0)
	var stomp_cam := _view(stomp_from, stomp_center + Vector3.UP * 8.0)
	await _measure("stomp", stomp_cam, 45)
	print("GIANT_VIEW stomp_struck=%d active_collapses=%d at=%s" % [
		struck, preload("res://scenes/damageable.gd").active_collapse_count(), stomp_center])
	# 5. River Y-junction & main bridge close-up view (verifies continuous single-level deck, parapets & piers).
	var bridge_focus := Vector3(-18.0, 0.0, -775.0)
	await _measure("river", _view(bridge_focus + Vector3(82.0, 30.0, 72.0), bridge_focus))
	var batches := _district.get_node_or_null("BuildingBatches")
	if batches != null:
		print("GIANT_VIEW batches %s" % [batches.call(&"stats")])
	_game.show_menu()
	DirAccess.remove_absolute(_game.settings_path)
	quit(0)


func _giant_height() -> float:
	var snap: Dictionary = _round.snapshot()
	return float(snap.get("giant_height", snap.get("height", HEIGHT)))


func _warm_up() -> int:
	var steady := 0
	for frame in WARM_FRAMES:
		await process_frame
		if Performance.get_monitor(Performance.TIME_FPS) >= WARM_FPS:
			steady += 1
			if steady >= WARM_RUN:
				return frame + 1
		else:
			steady = 0
	return WARM_FRAMES


func _view(from: Vector3, target: Vector3) -> Camera3D:
	var extra := Camera3D.new()
	extra.fov = _camera.fov
	extra.far = _camera.far
	extra.near = clampf(_camera.near, 0.05, 2.0)
	extra.set_meta(&"district_draw_distance", _camera.get_meta(&"district_draw_distance", 300.0))
	_district.add_child(extra)
	extra.global_position = from
	extra.look_at(target, Vector3.UP)
	return extra


func _nearest_building(around: Vector3, reach: float, prefer_dir := Vector3.ZERO) -> Vector3:
	var best := around
	var best_d := reach
	var dir2 := Vector2(prefer_dir.x, prefer_dir.z).normalized()
	for target: Node3D in _district.get_node("Targets").get_children():
		if not target.get(&"batched") or target.get(&"kind") != "building":
			continue
		var off := Vector2(target.global_position.x - around.x, target.global_position.z - around.z)
		var d := off.length()
		if dir2.length_squared() > 0.5 and off.length() > 1.0 and off.normalized().dot(dir2) < -0.2:
			continue
		if d < best_d:
			best_d = d
			best = target.global_position
	return Vector3(best.x, 0.0, best.z)


## Nearest point on a coarse spiral around `around` with no building inside `clear`.
func _open_ground(around: Vector3, clear: float, reach: float) -> Vector3:
	var targets := _district.get_node("Targets").get_children()
	var step := clear * 0.5
	var ring := 0.0
	while ring <= reach:
		var samples := maxi(1, int(TAU * ring / step))
		for i in samples:
			var a := TAU * float(i) / float(samples)
			var p := around + Vector3(cos(a), 0.0, sin(a)) * ring
			if preload("res://scenes/district_expansion.gd").is_open_water(Vector2(p.x, p.z)):
				continue
			var free := true
			for target: Node3D in targets:
				var fp: Vector3 = target.get(&"footprint")
				var r := clear + maxf(fp.x, fp.z) * 0.5
				if Vector2(target.global_position.x - p.x, target.global_position.z - p.z).length() < r:
					free = false
					break
			if free:
				return Vector3(p.x, 0.0, p.z)
		ring += step
	return Vector3(around.x, 0.0, around.z)


## Lifts `from` above any intact building standing between `from` and `focus`.
func _clear_camera_pos(focus: Vector3, from: Vector3, margin: float) -> Vector3:
	var targets := _district.get_node("Targets").get_children()
	var pos := from
	for target: Node3D in targets:
		if target.get(&"kind") != "building":
			continue
		var fp: Vector3 = target.get(&"footprint")
		var r := maxf(fp.x, fp.z) * 0.5 + margin
		var p2 := Vector2(target.global_position.x, target.global_position.z)
		var a := Vector2(focus.x, focus.z)
		var b := Vector2(pos.x, pos.z)
		var ab := b - a
		var len_sq := ab.length_squared()
		var t := clampf((p2 - a).dot(ab) / len_sq, 0.0, 1.0) if len_sq > 0.001 else 1.0
		var closest := a + ab * t
		if closest.distance_to(p2) < r and target.global_position.distance_to(focus) > 12.0:
			var cam_h_at_t := lerpf(focus.y, pos.y, t)
			if cam_h_at_t < fp.y + margin:
				pos.y = maxf(pos.y, (fp.y + margin - focus.y) / maxf(t, 0.25) + focus.y)
	return pos


## Destroys every batched building whose centre is inside `radius` of `center`, the way a
## direct foot hit does. Returns how many fell.
func _stomp(center: Vector3, radius: float) -> int:
	var count := 0
	for target: Node3D in _district.get_node("Targets").get_children():
		if not target.get(&"batched") or target.get(&"kind") != "building":
			continue
		var offset := target.global_position - center
		if Vector2(offset.x, offset.z).length() > radius:
			continue
		target.call(&"strike", true, _giant)
		count += 1
	return count


func _measure(label: String, extra: Camera3D, shot_after := -1) -> void:
	if extra != null:
		extra.make_current()
	else:
		_camera.make_current()
	var shot: Image = null
	if shot_after >= 0:
		# Catch transient effects (collapse, fresh footprint) before the averaging window.
		for frame in shot_after:
			await process_frame
		await RenderingServer.frame_post_draw
		shot = root.get_texture().get_image()
	else:
		for frame in SETTLE:
			await process_frame
	var fps := 0.0
	var draws := 0.0
	var prims := 0.0
	var objects := 0.0
	var worst := 1000.0
	for frame in FRAMES:
		await process_frame
		var frame_fps: float = Performance.get_monitor(Performance.TIME_FPS)
		fps += frame_fps
		if frame_fps > 0.0:
			worst = minf(worst, frame_fps)
		draws += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		prims += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		objects += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	if shot == null:
		await RenderingServer.frame_post_draw
		shot = root.get_texture().get_image()
	shot.save_png(SHOTS + "%s_%s_%s.png" % [_tag, _profile, label])
	print("GIANT_VIEW %-12s fps=%6.1f worst=%6.1f draws=%6.0f prims=%10.0f objects=%6.0f" % [
		label, fps / FRAMES, worst, draws / FRAMES, prims / FRAMES, objects / FRAMES])
	if extra != null:
		_camera.make_current()
		extra.queue_free()
		await process_frame
