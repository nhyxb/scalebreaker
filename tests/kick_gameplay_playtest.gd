extends SceneTree
## End-to-end verification of the giant's low kick in real rounds: punch-size
## fallback, the dedicated kick key, and free attacks with no target in range.

const OPEN_STREET := Vector3(0.0, 0.01, -34.0)

var _game: Node
var _checks := 0
var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	seed(20261201)
	_game = load("res://scenes/main.tscn").instantiate()
	_game.settings_path = "user://kick-gameplay-%d.cfg" % OS.get_process_id()
	root.add_child(_game)
	await process_frame
	await _verify_punch_falls_back_to_kick()
	await _verify_dedicated_kick_key()
	await _verify_punch_wins_when_size_allows()
	await _verify_free_attacks_without_target()
	_game.show_menu()
	DirAccess.remove_absolute(_game.settings_path)
	print("Kick gameplay: %d passed, %d failed" % [_checks - _failures, _failures])
	quit(1 if _failures else 0)


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if condition:
		print("PASS  ", description)
	else:
		_failures += 1
		push_error(description)


func _start(overrides: Dictionary) -> void:
	var options: Dictionary = _game.default_mode_settings(1)
	options.merge({"giant_count": 1, "npc_initial": 0, "npc_respawn": false,
			"coin_count": 0, "respawn_delay": 60.0}, true)
	options.merge(overrides, true)
	_game.save_all_mode_settings(_game.get_mode_settings(0), options, _game.get_mode_settings(2))
	_game.start_growth()


func _two_giant_arena(player_height: float, rival_height: float) -> Dictionary:
	_start({"giant_count": 2, "giant_height": player_height})
	var round := _round()
	round.call("debug_resize_giant", 0, player_height)
	round.call("debug_resize_giant", 1, rival_height)
	var player: CharacterBody3D = round.get_node("Giant")
	var rival: CharacterBody3D = round.get_node("OtherGiants/Giant2")
	var rival_spot := OPEN_STREET + Vector3.FORWARD * 5.2
	player.position = OPEN_STREET
	player.rotation = Vector3.ZERO
	for frame in 8:
		rival.position = rival_spot
		await physics_frame
	return {"round": round, "player": player, "rival": rival, "spot": rival_spot}


func _hold_rival(round: Node, rival: CharacterBody3D, spot: Vector3, frames: int) -> void:
	for frame in frames:
		rival.position = spot
		await physics_frame
	if not str(round.snapshot().hand_action).is_empty():
		# Let the action reach its contact frame even if the fixed rival nudged it.
		for frame in 20:
			rival.position = spot
			await physics_frame


func _verify_punch_falls_back_to_kick() -> void:
	var arena: Dictionary = await _two_giant_arena(10.0, 30.0)
	var round: Node = arena["round"]
	var rival: CharacterBody3D = arena["rival"]
	var spot: Vector3 = arena["spot"]
	var before := float(round.growth_actors()[1]["health"])
	round.call("tap_punch")
	for frame in 5:
		rival.position = spot
		await physics_frame
	var snap: Dictionary = round.snapshot()
	_check(String(snap["hand_action"]) == "kick"
			and String(snap.get("hand_action_target", "")) == "giant",
			"A punch press on an oversized rival falls back to the kick")
	await _hold_rival(round, rival, spot, 35)
	var after := float(round.growth_actors()[1]["health"])
	_check(after < before - 0.005,
			"The fallback kick damages the too-large rival (%.4f -> %.4f)" % [before, after])


func _verify_dedicated_kick_key() -> void:
	var arena: Dictionary = await _two_giant_arena(10.0, 30.0)
	var round: Node = arena["round"]
	var rival: CharacterBody3D = arena["rival"]
	var spot: Vector3 = arena["spot"]
	var before := float(round.growth_actors()[1]["health"])
	Input.action_press("kick")
	await physics_frame
	Input.action_release("kick")
	for frame in 4:
		rival.position = spot
		await physics_frame
	var snap: Dictionary = round.snapshot()
	_check(String(snap["hand_action"]) == "kick"
			and String(snap.get("hand_action_target", "")) == "giant",
			"The dedicated kick key starts a kick on the target")
	await _hold_rival(round, rival, spot, 35)
	var after := float(round.growth_actors()[1]["health"])
	_check(after < before - 0.005,
			"The dedicated kick key also deals low-kick damage (%.4f -> %.4f)" % [before, after])


func _verify_punch_wins_when_size_allows() -> void:
	var arena: Dictionary = await _two_giant_arena(20.0, 20.0)
	var round: Node = arena["round"]
	var rival: CharacterBody3D = arena["rival"]
	var spot: Vector3 = arena["spot"]
	round.call("tap_punch")
	for frame in 5:
		rival.position = spot
		await physics_frame
	var snap: Dictionary = round.snapshot()
	_check(String(snap["hand_action"]) == "punch"
			and String(snap.get("hand_action_target", "")) == "giant",
			"A punchable rival still gets the punch instead of the kick")


func _verify_free_attacks_without_target() -> void:
	_start({"giant_count": 1, "giant_height": 3.0})
	var round := _round()
	var giant: CharacterBody3D = round.get_node("Giant")
	giant.position = OPEN_STREET
	giant.rotation = Vector3.ZERO
	for frame in 6:
		await physics_frame
	round.call("tap_punch")
	await _ticks(4)
	var punch: Dictionary = round.snapshot()
	_check(String(punch["hand_action"]) == "punch"
			and String(punch.get("hand_action_target", "")) == "air",
			"The punch key plays a free swing with no target")
	for frame in 140:
		if str(round.snapshot().hand_action).is_empty():
			break
		await physics_frame
	round.call("tap_kick")
	await _ticks(4)
	var kick: Dictionary = round.snapshot()
	_check(String(kick["hand_action"]) == "kick"
			and String(kick.get("hand_action_target", "")) == "air",
			"The kick key plays a free kick with no target")


func _ticks(count: int) -> void:
	for frame in count:
		await physics_frame


func _round() -> Node:
	return _game.get_node("MapSlot/Round")
