extends Node3D
## Standalone interactive preview & visual verification stage for the giant's
## small front kick (小幅度踢腿) animation. Not wired into production gameplay yet.

const GIANT_SCENE := preload("res://scenes/giant.tscn")
const LOOP_HOLD_SECONDS := 0.45
const SCRUB_STEP := 1.0 / 120.0
const RING_SECONDS := 0.32
const RING_COLOR := Color("#ffd27a")
const SKINS := [
	[&"Snow Fox", "1:Snow Fox"],
	[&"つらら", "2:つらら"],
	[&"witch", "3:witch"],
	[&"nekomimi", "4:nekomimi"],
]
const CAMERA_PRESETS := [
	{"name": "前侧 3/4", "yaw": 0.62, "pitch": -0.18, "dist": 46.0, "target": Vector3(0.0, 10.4, -1.5)},
	{"name": "正侧面", "yaw": 1.57, "pitch": -0.12, "dist": 42.0, "target": Vector3(0.0, 9.0, -2.0)},
	{"name": "低角度前侧", "yaw": 0.44, "pitch": 0.02, "dist": 30.0, "target": Vector3(0.0, 5.0, -2.5)},
	{"name": "低踢特写", "yaw": 1.15, "pitch": -0.06, "dist": 22.0, "target": Vector3(1.0, 1.6, -3.8)},
	{"name": "背面 3/4", "yaw": 2.50, "pitch": -0.16, "dist": 46.0, "target": Vector3(0.0, 10.0, -1.0)},
]
const PHASE_NAMES := {
	"plant": "站稳支撑腿",
	"windup": "低位起脚",
	"strike": "快速低踢",
	"hold": "触击停留",
	"retract": "低位收腿",
	"recover": "落回站姿",
}

var giant: CharacterBody3D
var _camera: Camera3D
var _orbit_yaw := 0.62
var _orbit_pitch := -0.18
var _orbit_dist := 46.0
var _orbit_target := Vector3(0.0, 10.4, -1.5)
var _dragging := false

var _playing := true
var _looping := true
var _speed_scale := 1.0
var _duration := 0.90
var _progress := 0.0
var _hold := 0.0
var _phase := "plant"
var _impact_triggered := false
var _foot_world := Vector3.ZERO
var _toe_world := Vector3.ZERO
var _shake_intensity := 0.0
var _shake_time := 0.0

var _ring: Sprite3D
var _ring_life := -1.0

var _phase_label: Label
var _time_label: Label
var _skin_label: Label
var _slider: HSlider
var _updating_slider := false
var _play_button: Button
var _loop_button: Button
var _speed_button: Button


func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_giant()
	_build_impact_ring()
	_build_camera()
	_build_ui()
	reset_preview()


func _build_environment() -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.48, 0.68)
	sky_mat.sky_horizon_color = Color(0.76, 0.71, 0.64)
	sky_mat.ground_bottom_color = Color(0.24, 0.27, 0.30)
	sky_mat.ground_horizon_color = Color(0.56, 0.55, 0.52)
	sky.sky_material = sky_mat
	env.environment.sky = sky
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.environment.ambient_light_energy = 0.44
	env.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-44.0, 34.0, 0.0)
	sun.light_color = Color(1.0, 0.94, 0.85)
	sun.light_energy = 0.96
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-22.0, -145.0, 0.0)
	fill.light_color = Color(0.76, 0.84, 0.96)
	fill.light_energy = 0.28
	add_child(fill)


func _build_ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)

	var col := CollisionShape3D.new()
	col.shape = WorldBoundaryShape3D.new()
	body.add_child(col)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(200.0, 200.0)
	ground.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.27, 0.29, 0.32)
	gmat.roughness = 0.94
	ground.material_override = gmat
	add_child(ground)

	# 5 m harbor grid: a clean scale reference for a 25 m body and its small kick.
	var line_mat := StandardMaterial3D.new()
	line_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line_mat.albedo_color = Color(0.68, 0.70, 0.72, 0.30)
	line_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for offset in range(-40, 45, 5):
		var line_x := MeshInstance3D.new()
		var bx := BoxMesh.new()
		bx.size = Vector3(90.0, 0.012, 0.10)
		line_x.mesh = bx
		line_x.position = Vector3(0.0, 0.008, float(offset))
		line_x.material_override = line_mat
		line_x.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(line_x)

		var line_z := MeshInstance3D.new()
		var bz := BoxMesh.new()
		bz.size = Vector3(0.10, 0.012, 90.0)
		line_z.mesh = bz
		line_z.position = Vector3(float(offset), 0.008, 0.0)
		line_z.material_override = line_mat
		line_z.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(line_z)


func _build_giant() -> void:
	giant = GIANT_SCENE.instantiate() as CharacterBody3D
	add_child(giant)
	_duration = float(giant.KICK_DURATION)
	giant.call("_set_skin", &"Snow Fox")
	_ground_giant()
	giant.show_motion(0.0, -1.0, 0.0)


func _ground_giant() -> void:
	if giant == null:
		return
	giant.velocity = Vector3(0.0, -2.0, 0.0)
	giant.move_and_slide()
	giant.position.y = 0.0


func _build_impact_ring() -> void:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.54, 0.70, 1.0])
	grad.colors = PackedColorArray([
		Color(RING_COLOR, 0.0),
		Color(RING_COLOR, 0.0),
		Color(RING_COLOR, 0.92),
		Color(RING_COLOR, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 128
	tex.height = 128
	_ring = Sprite3D.new()
	_ring.name = "KickImpactRing"
	_ring.texture = tex
	_ring.pixel_size = 0.016
	_ring.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_ring.no_depth_test = true
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.visible = false
	add_child(_ring)


func _build_camera() -> void:
	_camera = Camera3D.new()
	_camera.fov = 44.0
	_camera.near = 0.1
	_camera.far = 500.0
	add_child(_camera)
	_camera.current = true
	_update_camera_transform()


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "PreviewHUD"
	add_child(layer)

	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.10, 0.12, 0.84)
	style.border_color = Color(0.95, 0.62, 0.30, 0.72)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", style)
	layer.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(370, 0)
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "巨人动作测试预览 · 不抬脚小幅度踢腿（未接入正式玩法）"
	title.add_theme_color_override("font_color", Color("#f6ede0"))
	vbox.add_child(title)

	var info_row := HBoxContainer.new()
	info_row.add_theme_constant_override("separation", 12)
	vbox.add_child(info_row)

	_phase_label = Label.new()
	_phase_label.text = "阶段：站稳支撑腿"
	_phase_label.add_theme_color_override("font_color", Color("#ffa64c"))
	info_row.add_child(_phase_label)

	_time_label = Label.new()
	_time_label.text = "0.00s / 0.90s (0%)"
	_time_label.add_theme_color_override("font_color", Color("#d4dbe2"))
	info_row.add_child(_time_label)

	_skin_label = Label.new()
	_skin_label.text = "外观：Snow Fox"
	_skin_label.add_theme_color_override("font_color", Color("#8ad7c6"))
	vbox.add_child(_skin_label)

	_slider = HSlider.new()
	_slider.min_value = 0.0
	_slider.max_value = 1.0
	_slider.step = 0.001
	_slider.value_changed.connect(_on_slider_changed)
	vbox.add_child(_slider)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	vbox.add_child(btn_row)

	_play_button = Button.new()
	_play_button.text = "暂停 [Space]"
	_play_button.pressed.connect(toggle_play)
	btn_row.add_child(_play_button)

	var replay_btn := Button.new()
	replay_btn.text = "重播 [R]"
	replay_btn.pressed.connect(func() -> void: reset_preview())
	btn_row.add_child(replay_btn)

	_loop_button = Button.new()
	_loop_button.text = "循环:开 [L]"
	_loop_button.pressed.connect(toggle_loop)
	btn_row.add_child(_loop_button)

	_speed_button = Button.new()
	_speed_button.text = "1.0x [T]"
	_speed_button.pressed.connect(cycle_speed)
	btn_row.add_child(_speed_button)

	var skin_row := HBoxContainer.new()
	skin_row.add_theme_constant_override("separation", 6)
	vbox.add_child(skin_row)
	for entry in SKINS:
		var b := Button.new()
		b.text = entry[1]
		var sname: StringName = entry[0]
		b.pressed.connect(func() -> void: set_skin(sname))
		skin_row.add_child(b)

	var cam_row := HBoxContainer.new()
	cam_row.add_theme_constant_override("separation", 4)
	vbox.add_child(cam_row)
	for i in CAMERA_PRESETS.size():
		var b := Button.new()
		b.text = CAMERA_PRESETS[i]["name"]
		var idx := i
		b.pressed.connect(func() -> void: set_camera_preset(idx))
		cam_row.add_child(b)

	var hint := Label.new()
	hint.text = "左键/单指拖动旋转 · 滚轮缩放 · 方向键逐帧 · 拖动进度条检查任意阶段"
	hint.add_theme_color_override("font_color", Color("#9ba5b0"))
	vbox.add_child(hint)


func reset_preview(autoplay := true) -> void:
	_progress = 0.0
	_hold = 0.0
	_phase = "plant"
	_impact_triggered = false
	_shake_intensity = 0.0
	_shake_time = 0.0
	_ring_life = -1.0
	_playing = autoplay
	_update_play_button()
	giant.finish_kick(true)
	giant.position = Vector3.ZERO
	giant.rotation = Vector3.ZERO
	_ground_giant()
	giant.call("_reset_turn_tracks")
	giant.show_motion(0.0, -1.0, 0.0)
	_reset_ring()
	_apply_frame(0.0, 0.0)


func step_preview(delta: float) -> Dictionary:
	var dt := clampf(delta, 0.0, 0.05) * _speed_scale
	_progress = minf(_progress + dt / _duration, 1.0)
	_apply_frame(_progress, dt)
	if _progress >= 1.0:
		if _looping:
			_hold += dt
			if _hold >= LOOP_HOLD_SECONDS:
				reset_preview(true)
		else:
			_playing = false
			_update_play_button()
			giant.finish_kick()
	return get_preview_state()


func _physics_process(delta: float) -> void:
	if _playing:
		step_preview(delta)
	else:
		_update_vfx(delta)


func _apply_frame(t: float, dt: float) -> void:
	var res: Dictionary = giant.show_kick(t, dt)
	_phase = String(res["phase"])
	_foot_world = res["foot_world"]
	_toe_world = res["toe_world"]
	if res["impact_just_hit"]:
		_impact_triggered = true
		_shake_intensity = 0.34
		_shake_time = 0.0
		_ring.global_position = _toe_world
		_ring_life = 0.0
		_ring.visible = true
		_ring.modulate = Color(1.0, 1.0, 1.0, 1.0)
		_ring.scale = Vector3.ONE
	_update_vfx(dt)
	_update_camera_transform()
	_update_hud(t)


func _update_vfx(dt: float) -> void:
	if _ring_life >= 0.0:
		_ring_life += dt
		var u := clampf(_ring_life / RING_SECONDS, 0.0, 1.0)
		_ring.scale = Vector3.ONE * (1.0 + 2.6 * u)
		_ring.modulate.a = (1.0 - u) * (1.0 - u)
		if u >= 1.0:
			_ring_life = -1.0
			_ring.visible = false
	if _shake_intensity > 0.001:
		_shake_time += dt
		_shake_intensity = maxf(0.0, _shake_intensity - dt * 2.1)
	_update_camera_transform()


func _reset_ring() -> void:
	_ring_life = -1.0
	if _ring != null:
		_ring.visible = false


func _update_camera_transform() -> void:
	if _camera == null:
		return
	var offset := Vector3(
		sin(_orbit_yaw) * cos(_orbit_pitch),
		-sin(_orbit_pitch),
		-cos(_orbit_yaw) * cos(_orbit_pitch)
	) * _orbit_dist
	var shake := Vector3.ZERO
	if _shake_intensity > 0.001:
		var amp := _shake_intensity * _shake_intensity * 0.9
		shake = Vector3(
			sin(_shake_time * 52.0) * 0.45,
			cos(_shake_time * 68.0) * 0.85,
			sin(_shake_time * 43.0 + 1.2) * 0.35
		) * amp
	var cam_pos := _orbit_target + offset + shake
	cam_pos.y = maxf(cam_pos.y, 0.8)
	_camera.look_at_from_position(cam_pos, _orbit_target + shake * 0.35, Vector3.UP)


func _update_hud(t: float) -> void:
	if _phase_label == null:
		return
	_phase_label.text = "阶段：%s" % String(PHASE_NAMES.get(_phase, _phase))
	_time_label.text = "%.2fs / %.2fs (%d%%)" % [t * _duration, _duration, int(round(t * 100.0))]
	_updating_slider = true
	_slider.value = t
	_updating_slider = false


func _update_play_button() -> void:
	if _play_button != null:
		_play_button.text = "暂停 [Space]" if _playing else "播放 [Space]"


func get_preview_state() -> Dictionary:
	return {
		"progress": _progress,
		"time": _progress * _duration,
		"phase": _phase,
		"playing": _playing,
		"looping": _looping,
		"speed": _speed_scale,
		"impact_triggered": _impact_triggered,
		"foot_world": _foot_world,
		"skin": String(giant.skin_name),
		"duration": _duration,
	}


func toggle_play() -> void:
	_playing = not _playing
	_update_play_button()


func toggle_loop() -> void:
	_looping = not _looping
	if _loop_button != null:
		_loop_button.text = "循环:%s [L]" % ("开" if _looping else "关")


func cycle_speed() -> void:
	var speeds := [0.25, 0.5, 1.0, 1.5]
	var index := speeds.find(_speed_scale)
	_speed_scale = speeds[(index + 1) % speeds.size()]
	if _speed_button != null:
		_speed_button.text = "%sx [T]" % str(_speed_scale)


func set_skin(sname: StringName) -> void:
	giant.call("_set_skin", sname)
	if _skin_label != null:
		_skin_label.text = "外观：%s" % String(sname)
	reset_preview(_playing)


func set_camera_preset(index: int) -> void:
	var preset: Dictionary = CAMERA_PRESETS[clampi(index, 0, CAMERA_PRESETS.size() - 1)]
	_orbit_yaw = preset["yaw"]
	_orbit_pitch = preset["pitch"]
	_orbit_dist = preset["dist"]
	_orbit_target = preset["target"]
	_update_camera_transform()


func set_progress(t: float) -> void:
	_playing = false
	_update_play_button()
	giant.finish_kick(true)
	giant.show_motion(0.0, -1.0, 0.0)
	_progress = clampf(t, 0.0, 1.0)
	_hold = 0.0
	_impact_triggered = _progress >= giant.KICK_IMPACT_TIME
	_shake_intensity = 0.0
	_reset_ring()
	_apply_frame(_progress, 0.0)


func _step_scrub(direction: float) -> void:
	set_progress(clampf(_progress + direction * SCRUB_STEP, 0.0, 1.0))


func _on_slider_changed(val: float) -> void:
	if _updating_slider:
		return
	set_progress(val)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_orbit_dist = maxf(12.0, _orbit_dist - 2.5)
			_update_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_orbit_dist = minf(90.0, _orbit_dist + 2.5)
			_update_camera_transform()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_orbit_yaw -= mm.relative.x * 0.008
		_orbit_pitch = clampf(_orbit_pitch - mm.relative.y * 0.006, -1.25, 0.25)
		_update_camera_transform()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		_orbit_yaw -= sd.relative.x * 0.008
		_orbit_pitch = clampf(_orbit_pitch - sd.relative.y * 0.006, -1.25, 0.25)
		_update_camera_transform()
	elif event is InputEventKey and event.pressed and not event.echo:
		var k := (event as InputEventKey).physical_keycode
		match k:
			KEY_SPACE:
				toggle_play()
			KEY_R:
				reset_preview(true)
			KEY_L:
				toggle_loop()
			KEY_T:
				cycle_speed()
			KEY_1:
				set_skin(&"Snow Fox")
			KEY_2:
				set_skin(&"つらら")
			KEY_3:
				set_skin(&"witch")
			KEY_4:
				set_skin(&"nekomimi")
			KEY_LEFT:
				_step_scrub(-1.0)
			KEY_RIGHT:
				_step_scrub(1.0)
			KEY_F1:
				set_camera_preset(0)
			KEY_F2:
				set_camera_preset(1)
			KEY_F3:
				set_camera_preset(2)
			KEY_F4:
				set_camera_preset(3)
			KEY_F5:
				set_camera_preset(4)
