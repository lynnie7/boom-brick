class_name Match
extends Control

const Phase := MatchState.Phase
const PLAYER_SCENE := preload("res://scenes/match/player.tscn")

const READY_TIMEOUT := 3.0
const WAITING_TEXT_DELAY := 0.4
const SEND_RATE := 30.0
const VIEW_RECT := Rect2(Vector2(0.0, ArenaGrid.CELL_SIZE / 2.0),
		Arena.PIXEL_SIZE - Vector2(0.0, ArenaGrid.CELL_SIZE))
const SIDE_GUTTER := 172.0
const TOP_GUTTER := 96.0
const MARGIN := 8.0
const STING_DUCK_TIME := 1.6

var bot_driver: BotDriver
var pilot_controller: PilotController
var bomb_system: BombSystem
var item_system: ItemSystem
var keeper_system: KeeperSystem
var hazard_system: HazardSystem
var presence_system: PresenceSystem
var power_up_system: PowerUpSystem
var oxygen_system: OxygenSystem
var space_system: SpaceSystem
var trap_system: TrapSystem
var map_maker: MapMaker

var _state := MatchState.new()
var _map_kind := MapGen.Kind.JUNGLE
var _target_score := Tuning.DEFAULT_TARGET_SCORE
var _scores: Dictionary[int, int] = {}

var _clock := RoundClock.new(DevFlags.has("sim-clock") and Net.solo)
var _freeze: EndFreeze
var _pace := 1.0

var _ready_peers: Dictionary[int, bool] = {}
var _ready_deadline := 0
var _waiting_tween: Tween
var _hold := false
var _holder := 0
var _match_over := false
var _break_ends_ms := 0
## Host: a death asked for a round end check; it runs once all deaths of the frame are applied.
var _round_check_pending := false
var _started_with_several := false
var _showdown_wait := -1.0
var _profiling := DevFlags.has("profile")
var _frame_us := PackedInt64Array()

@onready var _view: Control = %View
@onready var _world: Node2D = %World
@onready var _arena: Arena = %Arena
@onready var _aim: ItemAim = %Aim
@onready var _closing: ClosingWalls = %ClosingWalls
@onready var _hud: Hud = %Hud
@onready var _frames: Array[ArenaFrame] = [%FrameBack, %FrameFront]


func _init() -> void:
	bot_driver = BotDriver.new(self, _state)
	pilot_controller = PilotController.new(self, _state)
	bomb_system = BombSystem.new(self, _state)
	item_system = ItemSystem.new(self, _state)
	keeper_system = KeeperSystem.new(self, _state)
	hazard_system = HazardSystem.new(self, _state)
	presence_system = PresenceSystem.new(self, _state, _clock)
	power_up_system = PowerUpSystem.new(self, _state)
	oxygen_system = OxygenSystem.new(self, _state)
	space_system = SpaceSystem.new(self, _state)
	trap_system = TrapSystem.new(self, _state)
	map_maker = MapMaker.new(_state)
	_freeze = EndFreeze.new(_state)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_view.process_mode = Node.PROCESS_MODE_PAUSABLE
	resized.connect(_layout)
	_hud.safe_area_changed.connect(_layout)
	_layout.call_deferred()
	_hud.leave_confirmed.connect(Net.leave)
	Net.player_left.connect(_on_player_left)
	Net.player_away_changed.connect(_on_player_away_changed)
	Net.player_rekeyed.connect(_on_player_rekeyed)
	Net.host_away_changed.connect(presence_system.on_host_away_changed)
	Net.app_paused.connect(presence_system.on_app_paused)
	Net.app_resumed.connect(presence_system.on_app_resumed)
	_hud.leave_dialog_toggled.connect(presence_system.on_leave_dialog_toggled)
	_hud.hold_pressed.connect(_on_hold_pressed)
	_state.arena = _arena
	_state.hud = _hud
	_state.power_up_layer = %PowerUps
	_state.mine_layer = %Mines
	_state.bomb_layer = %Bombs
	_state.flame_layer = %Flames
	_state.player_layer = %Players
	_state.dart_layer = %Darts
	_state.pineapple_layer = %Pineapples
	_state.is_solid = Movement.solid_check(_arena.grid, _state.bombs)
	var cannons := hazard_system.add_view(_world, _arena, _closing)
	var zoo := keeper_system.add_view(_world, cannons)
	space_system.add_view(_world, _arena)
	oxygen_system.add_views(_world, zoo)
	if DevFlags.has("fast-rounds"):
		_pace = Tuning.FAST_ROUNDS_PACE
	_set_arena_visible(false)
	_hud.set_players(Net.get_player_ids(), Net.my_id(), Net.target_score)
	_hud.set_local_stats(PlayerStats.new())
	_waiting_tween = create_tween()
	_waiting_tween.tween_callback(_show_waiting_text).set_delay(WAITING_TEXT_DELAY)
	print("[Match] ready with %d players" % Net.players.size())
	if Net.is_host():
		_state.rng.seed = int(DevFlags.get_value("seed", str(randi())))
		print("[Match] seed=%d (single player, first match after the launch: add --seed=%d to the same flags to replay)" % [_state.rng.seed, _state.rng.seed])
		_target_score = maxi(1, int(DevFlags.get_value("target-score", str(Net.target_score))))
		_started_with_several = Net.players.size() > 1
		_ready_peers[Net.HOST_ID] = true
		map_maker.start()
		get_tree().create_timer(READY_TIMEOUT).timeout.connect(_host_start_first_round)
		_host_check_ready()
	else:
		_rpc_client_ready.rpc_id(Net.HOST_ID)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		if _hud.is_leave_dialog_open():
			_hud.close_leave_dialog()
		else:
			_hud.open_leave_dialog()


func _physics_process(delta: float) -> void:
	if get_tree().paused:
		return
	var start_us := Time.get_ticks_usec()
	_tick(delta)
	if _profiling and _state.is_live():
		_frame_us.append(Time.get_ticks_usec() - start_us)


func _exit_tree() -> void:
	map_maker.finish()
	get_tree().paused = false
	_clock.end_showdown()
	Net.admit_now = false
	if _profiling and not _frame_us.is_empty():
		_frame_us.sort()
		var total := 0
		for value: int in _frame_us:
			total += value
		print("[Profile] physics frame avg %.1f us, p99 %d us, max %d us over %d frames" % [
				float(total) / _frame_us.size(), _frame_us[int(_frame_us.size() * 0.99)],
				_frame_us[-1], _frame_us.size()])


func _tick(delta: float) -> void:
	if _freeze.active:
		_aim.hide()
		return
	if not _state.flames.is_empty():
		for cell: Vector2i in _state.flames.keys():
			_state.flames[cell] -= delta
			if _state.flames[cell] <= 0.0:
				_state.flames.erase(cell)
	if _state.is_live():
		item_system.tick_timers(delta)
	pilot_controller.control_local(delta)
	if _state.is_live():
		_clock.step(delta)
		_sync_round_clock()
		hazard_system.advance(delta)
		keeper_system.advance()
		oxygen_system.advance(delta)
		space_system.advance(delta)
		if Net.is_host():
			bot_driver.drive_bots(delta)
		pilot_controller.drift(delta)
		pilot_controller.slide(delta)
		bomb_system.advance(delta)
		item_system.advance_darts(delta)
		item_system.advance_pineapples(delta)
		if Net.is_host():
			bomb_system.host_drift_items()
			_host_tick(delta)
			bot_driver.send_states(delta)
	_aim.follow_local_player(_state)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_client_ready() -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not Net.is_host() or not Net.players.has(sender):
		return
	_ready_peers[sender] = true
	_host_check_ready()
	if _state.phase == Phase.ROUND_OVER and _state.round_number > 0 and not _match_over:
		var left_ms := maxi(_break_ends_ms - Time.get_ticks_msec(), 0)
		_rpc_round_break.rpc_id(sender, _state.round_number, _scores.duplicate(), _target_score, _hold, _holder,
				left_ms / 1000.0 * Engine.time_scale)
	elif _state.phase != Phase.WAITING and _state.phase != Phase.ROUND_OVER \
			and (not _state.players.has(sender) or presence_system.missed_start(sender)):
		_rpc_join_next_round.rpc_id(sender, _scores.duplicate(), _target_score)


@rpc("authority", "call_remote", "reliable")
func _rpc_join_next_round(scores: Dictionary, target_score: int) -> void:
	if _state.phase != Phase.WAITING:
		return
	_waiting_tween.kill()
	_target_score = target_score
	_scores.assign(scores)
	_hud.set_players(Net.get_player_ids(), Net.my_id(), _target_score)
	_hud.set_scores(_scores)
	_hud.show_big_text("You play from\nthe next round", 64)
	print("[Match] joined mid-round, waiting for the next round")


@rpc("authority", "call_remote", "reliable")
func _rpc_round_break(round_number: int, scores: Dictionary, target_score: int, holding: bool, holder: int,
		seconds_left: float) -> void:
	if _state.phase != Phase.WAITING:
		return
	_state.round_number = round_number
	_state.phase = Phase.ROUND_OVER
	_target_score = target_score
	_scores.assign(scores)
	_hold = holding
	_holder = holder
	var ids := Net.get_player_ids()
	_hud.set_players(ids, Net.my_id(), _target_score)
	_hud.set_scores(_scores)
	_hud.set_round(round_number + 1, "Soon")
	_hud.show_scoreboard(ids, _scores, not Net.solo, _hold, Net.get_player_name(_holder),
			Tuning.SCOREBOARD_TIME * _pace, clampf(seconds_left, 0.0, Tuning.SCOREBOARD_TIME * _pace))
	print("[Match] joined at the round break after round %d (held=%s)" % [round_number, holding])


@rpc("authority", "call_local", "reliable")
func _rpc_start_round(round_number: int, map_kind: int, grid_data: PackedByteArray, scores: Dictionary,
		target_score: int, round_seconds: float, closing: PackedInt32Array, corners: PackedByteArray) -> void:
	var grid := ArenaGrid.from_array(grid_data)
	if grid == null or map_kind < 0 or map_kind >= MapGen.NAMES.size():
		push_error("[Match] invalid arena data")
		return
	# Sudden death layout: final area (x, y), start corner, clockwise (1) or not (0).
	var final_area := Rect2i(closing[0], closing[1], Tuning.FINAL_AREA, Tuning.FINAL_AREA) \
			if closing.size() == 4 else Rect2i()
	if not SuddenDeath.is_valid_area(final_area) or closing[2] < 0 or closing[2] >= SuddenDeath.Corner.size() \
			or closing[3] < 0 or closing[3] > 1:
		push_error("[Match] invalid sudden death layout")
		return
	if not Seats.valid_corners(corners, Net.MAX_PLAYERS):
		push_error("[Match] invalid start corners")
		return
	_state.round_number = round_number
	# Back from a pause the host has not seen yet: its autopilot plays this round until the handover.
	_state.awaiting_handover = not Net.is_host() and Net.is_away(Net.my_id())
	_hold = false
	_holder = 0
	_match_over = false
	_ready_deadline = 0
	if Net.is_host():
		Net.admit_now = false
	else:
		Net.mark_rejoin_point()
	_map_kind = map_kind as MapGen.Kind
	_target_score = target_score
	_scores.assign(scores)
	_clear_round()
	_arena.build(grid, _map_kind)
	for frame: ArenaFrame in _frames:
		frame.set_map(_map_kind)
	_set_arena_visible(true)
	_state.has_water = _arena.has_water()
	_state.has_ice = grid.has_ice()
	_state.has_cannons = _map_kind == MapGen.Kind.PIRATE
	_state.has_keeper = _map_kind == MapGen.Kind.ZOO
	_state.has_reef = _map_kind == MapGen.Kind.REEF
	_state.has_space = _map_kind == MapGen.Kind.SPACE
	keeper_system.reset_round()
	oxygen_system.reset_round()
	space_system.reset_round()
	_state.is_solid = _state.solid_check(grid)
	hazard_system.reset_round(round_seconds, SuddenDeath.closing_order(final_area, closing[2], closing[3] == 1))
	Audio.set_music_speed(1.0)
	Audio.play_music(MapGen.NAMES[_map_kind].to_lower())
	print("[Match] round %d grid hash=%s map=%s final area=%s" % [_state.round_number,
			grid_data.hex_encode().md5_text().left(12), MapGen.NAMES[_map_kind], final_area.position])

	var ids := Net.get_player_ids()
	var spawns := ArenaGrid.spawn_cells()
	var leader := Scoring.leader(_scores, ids)
	if Net.is_host():
		_state.record.start_round(ids)
	for peer_id: int in ids:
		var corner := Seats.corner_of(corners, Net.get_color_index(peer_id))
		_spawn_player(peer_id, ArenaGrid.cell_to_world(spawns[corner]), peer_id == leader)
	_state.round_player_count = ids.size()

	_hud.set_players(ids, Net.my_id(), _target_score)
	_hud.set_scores(_scores)
	_hud.set_round(_state.round_number, MapGen.NAMES[_map_kind])
	_hud.set_local_stats(_state.my_stats())
	_hud.hide_overlays()
	_show_match_point(ids)
	_hud.set_controls_active(true)
	_state.phase = Phase.COUNTDOWN
	if Net.is_host():
		presence_system.cover_missed_start(_ready_peers)
	var countdown := Tuning.COUNTDOWN_TIME * _pace
	_show_count(3)
	_after(countdown / 3.0, _show_count.bind(2))
	_after(countdown * 2.0 / 3.0, _show_count.bind(1))
	hazard_system.peek(countdown)
	keeper_system.peek(countdown)
	if Net.is_host():
		_after(countdown, _host_go)


func _spawn_player(peer_id: int, spawn: Vector2, crowned: bool) -> void:
	var host_driven := Net.is_bot(peer_id) or Net.is_away(peer_id)
	var driven_here := peer_id == Net.my_id() or (Net.is_host() and host_driven)
	var player := PLAYER_SCENE.instantiate() as Player
	_state.player_layer.add_child(player)
	player.setup(peer_id, Net.get_color_index(peer_id), Net.get_look_level(peer_id), spawn, driven_here)
	if peer_id == Net.my_id():
		player.show_you_marker(Net.get_color(peer_id))
	_state.players[peer_id] = player
	_state.stats[peer_id] = PlayerStats.new()
	player.set_crown(crowned)
	if driven_here:
		_state.pilots[peer_id] = PilotController.Pilot.new()
	var brain: BotBrain = null
	if Net.is_host() and Net.is_bot(peer_id):
		brain = BotBrain.new(Net.get_bot_level(peer_id) as BotBrain.Level)
	elif Net.is_host() and Net.is_away(peer_id):
		brain = BotBrain.new(Tuning.AUTOPILOT_LEVEL as BotBrain.Level)
		print("[Match] autopilot on for %d" % peer_id)
	elif peer_id == Net.my_id() and DevFlags.has("bot"):
		brain = BotBrain.new()
	if brain != null:
		if Net.is_host():
			brain.set_seed(_state.rng.randi())
		bot_driver.add_brain(peer_id, brain)


@rpc("authority", "call_local", "reliable")
func _rpc_go(round_number: int, host_time_ms: int) -> void:
	if round_number != _state.round_number:
		return
	_state.phase = Phase.PLAYING
	_clock.start(float(host_time_ms), float(Time.get_ticks_msec()))
	_sync_round_clock()
	_hud.show_round_tag("")
	_hud.show_big_text("GO!", 140, 0.35)
	Audio.play("countdown_go", 0.0)
	if _state.players.has(Net.my_id()):
		_state.players[Net.my_id()].fade_you_marker()
	if Net.is_host():
		power_up_system.host_give_dev_items()
		_host_check_round_end()
	var fake_pause := DevFlags.get_value("fake-pause")
	if _state.round_number == 1 and not fake_pause.is_empty():
		get_tree().create_timer(float(fake_pause.get_slice(":", 0))).timeout.connect(
				Net.fake_pause.bind(float(fake_pause.get_slice(":", 1))))


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_position(round_number: int, player_position: Vector2, facing: int, time_ms: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if Net.is_host() and round_number == _state.round_number:
		presence_system.on_position_heard(sender)
	if round_number != _state.round_number or not _state.players.has(sender) or sender == Net.my_id() \
			or Net.is_away(sender) or not player_position.is_finite():
		return
	var player := _state.players[sender]
	if player.alive:
		player.push_snapshot(player_position.clamp(Vector2.ZERO, Arena.PIXEL_SIZE), facing, float(time_ms))


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_bot_states(round_number: int, ids: PackedInt32Array, positions: PackedVector2Array,
		facings: PackedInt32Array, time_ms: int) -> void:
	if round_number != _state.round_number or ids.size() != positions.size() or ids.size() != facings.size():
		return
	for index: int in ids.size():
		var player: Player = _state.players.get(ids[index])
		var host_driven := Net.is_bot(ids[index]) or Net.is_away(ids[index])
		if player != null and player.alive and host_driven and ids[index] != Net.my_id():
			player.push_snapshot(positions[index], facings[index], float(time_ms))


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_bomb(round_number: int, cell: Vector2i) -> void:
	var sender := _playing_sender(round_number)
	if sender != 0:
		bomb_system.host_try_place(sender, cell)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_push(round_number: int, cell: Vector2i, direction: Vector2i) -> void:
	var sender := _playing_sender(round_number)
	if sender != 0:
		bomb_system.host_try_push(sender, cell, direction)


@rpc("authority", "call_local", "reliable")
func _rpc_power_up_drift(from: Vector2i, to: Vector2i) -> void:
	power_up_system.apply_drift(from, to)


@rpc("authority", "call_local", "reliable")
func _rpc_tree_regrown(cell: Vector2i) -> void:
	_arena.set_tree(cell, true)
	Audio.play("tree_ripe", 0.03, _state.pan_at(ArenaGrid.cell_to_world(cell)))


@rpc("authority", "call_local", "reliable")
func _rpc_power_up_taken(cell: Vector2i, peer_id: int, bomb_capacity: int, flame_range: int,
		speed_bonuses: int, glove: bool, skate: bool, item: int, item_uses: int) -> void:
	power_up_system.apply_taken(cell, peer_id, bomb_capacity, flame_range, speed_bonuses, glove, skate, item,
			item_uses)


## killer_id: 0 when nobody (a wall, a cannon), the victim for an own goal; cause: a MatchRecord.Cause.
@rpc("authority", "call_local", "reliable")
func _rpc_player_died(peer_id: int, killer_id: int, cause: int, chain: PackedInt32Array) -> void:
	if not _state.players.has(peer_id):
		return
	if _state.players[peer_id].alive:
		Audio.play("player_death", 0.05, _state.pan_at(_state.players[peer_id].position))
		if peer_id == Net.my_id():
			Settings.vibrate(Settings.VIBRATION_DEATH_MS)
		elif killer_id == Net.my_id():
			Settings.vibrate(Settings.VIBRATION_KILL_MS)
			Audio.play("kill_confirm", 0.0)
		var known_cause := clampi(cause, 0, MatchRecord.Cause.size() - 1) as MatchRecord.Cause
		_hud.add_kill(killer_id, peer_id, known_cause)
		oxygen_system.on_death(peer_id, known_cause)
		if peer_id == Net.my_id():
			_hud.show_death_cause(killer_id, peer_id, known_cause, chain)
		if Net.is_host():
			_state.record.add_death(peer_id, killer_id, known_cause, _state.round_time, _state.sudden_death_at)
	_state.players[peer_id].die()
	_state.stats_of(peer_id).confused_left = 0.0
	_state.stats_of(peer_id).sleep_left = 0.0
	_state.item_actions.erase(peer_id)
	_hud.set_alive(peer_id, false)
	if peer_id == Net.my_id():
		_hud.set_controls_active(false)
	print("[Match] player %d died at %.0f s killer=%d cause=%d" % [peer_id, _state.round_time, killer_id, cause])
	# Players hit by the same blast die one by one: judge the round (or a showdown) after all of them.
	if Net.is_host() and not _round_check_pending:
		_round_check_pending = true
		_host_check_round_end_after_deaths.call_deferred()


func _host_check_round_end_after_deaths() -> void:
	_round_check_pending = false
	_host_check_round_end()


@rpc("authority", "call_local", "reliable")
func _rpc_round_over(round_number: int, winners: PackedInt32Array, scores: Dictionary,
		match_over: bool) -> void:
	if round_number != _state.round_number:
		return
	_clock.end_showdown()
	_state.phase = Phase.ROUND_OVER
	_match_over = match_over
	_hud.set_controls_active(false)
	item_system.stop()
	for bomb: Bomb in _state.bombs.values():
		bomb.set_process(false)
	hazard_system.stop()
	keeper_system.stop()
	oxygen_system.stop()
	space_system.stop()
	_scores.assign(scores)
	_hud.set_scores(_scores)
	var names := PackedStringArray()
	for peer_id: int in winners:
		names.append(Net.get_player_name(peer_id))
	var text := "Draw!"
	if names.size() == 1 and _state.has_keeper and not match_over:
		text = "%s is the star of the zoo!" % names[0]
	elif names.size() == 1 and _state.has_space and not match_over:
		text = "%s rules the galaxy!" % names[0]
	elif names.size() == 1:
		text = "%s wins the %s!" % [names[0], "match" if match_over else "round"]
	elif names.size() > 1:
		text = "%s score!" % " & ".join(names)
	_hud.show_big_text(text, 52, 0.0, true)
	Audio.play("round_draw" if names.is_empty() else "match_win" if match_over else "round_win", 0.0)
	Audio.duck_music(STING_DUCK_TIME)
	if Net.my_id() in winners:
		Settings.vibrate(Settings.VIBRATION_WIN_MS)
	var winner_id := winners[0] if winners.size() == 1 else 0
	print("[Match] round %d over winner=%d winners=%s scores=%s after %.0f s" % [_state.round_number, winner_id,
			winners, _scores, _state.round_time])
	if not match_over:
		_after(Tuning.BANNER_TIME * _pace, _show_scoreboard)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_item(round_number: int, cell: Vector2i, direction: Vector2i) -> void:
	var sender := _playing_sender(round_number)
	if sender != 0:
		item_system.host_try_use(sender, cell, direction)


@rpc("authority", "call_local", "reliable")
func _rpc_bomb_placed(bomb_id: int, cell: Vector2i, owner_id: int, flame_range: int) -> void:
	bomb_system.place(bomb_id, cell, owner_id, flame_range)


@rpc("authority", "call_local", "reliable")
func _rpc_bomb_pushed(bomb_id: int, from: Vector2i, direction: Vector2i, end: Vector2i) -> void:
	bomb_system.apply_push(bomb_id, from, direction, end)


@rpc("authority", "call_local", "reliable")
func _rpc_bomb_drift(bomb_id: int, from: Vector2i, to: Vector2i) -> void:
	bomb_system.apply_drift(bomb_id, from, to)


@rpc("authority", "call_remote", "reliable")
func _rpc_bomb_stopped(bomb_id: int, cell: Vector2i) -> void:
	bomb_system.apply_stop(bomb_id, cell)


@rpc("authority", "call_local", "reliable")
func _rpc_explosion(flames: PackedInt32Array, bombs: PackedInt32Array, bricks: PackedInt32Array,
		trees: PackedInt32Array, lost_power_ups: PackedInt32Array, new_power_ups: PackedInt32Array) -> void:
	bomb_system.apply_explosion(flames, bombs, bricks, trees, lost_power_ups, new_power_ups)


@rpc("authority", "call_local", "reliable")
func _rpc_item_used(peer_id: int, kind: int, direction: Vector2i, item: int, uses: int) -> void:
	item_system.apply_used(peer_id, kind, direction, item, uses)


@rpc("authority", "call_remote", "reliable")
func _rpc_mine_buried(mine_id: int, cell: Vector2i) -> void:
	item_system.apply_mine_buried(mine_id, cell)


@rpc("authority", "call_local", "reliable")
func _rpc_dart_shot(dart_id: int, owner_id: int, from: Vector2, direction: Vector2i, start_time: float) -> void:
	item_system.apply_dart_shot(dart_id, owner_id, from, direction, start_time)


@rpc("authority", "call_local", "reliable")
func _rpc_dart_ended(dart_id: int, end: Vector2, victim_id: int, from_keeper: bool) -> void:
	item_system.apply_dart_ended(dart_id, end, victim_id, from_keeper)


@rpc("authority", "call_local", "reliable")
func _rpc_pineapple_thrown(pineapple_id: int, owner_id: int, from: Vector2i, landing: Vector2i,
		flame_range: int, start_time: float) -> void:
	item_system.apply_pineapple_thrown(pineapple_id, owner_id, from, landing, flame_range, start_time)


@rpc("authority", "call_local", "reliable")
func _rpc_power_up_lost(peer_id: int, kind: int, cell: Vector2i, bomb_capacity: int, flame_range: int,
		speed_bonuses: int, glove: bool, skate: bool) -> void:
	power_up_system.apply_lost(peer_id, kind, cell, bomb_capacity, flame_range, speed_bonuses, glove, skate)


@rpc("authority", "call_local", "reliable")
func _rpc_hammer_smash(peer_id: int, cell: Vector2i, smash: int, drop: int) -> void:
	item_system.apply_hammer_smash(peer_id, cell, smash, drop)


func _host_check_ready() -> void:
	for peer_id: int in Seats.active_humans(Net.players, Net.get_player_ids()):
		if not _ready_peers.has(peer_id):
			return
	_host_start_first_round()


func _host_start_first_round() -> void:
	if _state.phase == Phase.WAITING and _state.round_number == 0 and is_inside_tree() and not _match_over:
		if _host_too_few_players():
			_match_over = true
			_host_end_match(_host_last_player())
			return
		_host_start_round()


func _host_start_round() -> void:
	var grid := map_maker.take()
	var final_area := SuddenDeath.pick_final_area(grid, _state.rng)
	var closing := PackedInt32Array([final_area.position.x, final_area.position.y,
			_state.rng.randi_range(0, SuddenDeath.Corner.size() - 1), _state.rng.randi_range(0, 1)])
	var colors: Array[int] = []
	for peer_id: int in Net.get_player_ids():
		colors.append(Net.get_color_index(peer_id))
	var corners := Seats.spawn_corners(colors, Net.MAX_PLAYERS, _state.rng)
	presence_system.end_missed_starts(_ready_peers)
	_rpc_start_round.rpc(_state.round_number + 1, map_maker.kind, grid.to_array(), _scores.duplicate(), _target_score,
			_host_round_seconds(), closing, corners)
	map_maker.start()


func _host_round_seconds() -> float:
	var forced := float(DevFlags.get_value("sudden-death", "0"))
	if forced > 0.0:
		return forced
	return Tuning.FAST_ROUND_TIME if DevFlags.has("fast-rounds") else Tuning.ROUND_TIME


func _host_go() -> void:
	_rpc_go.rpc(_state.round_number, Time.get_ticks_msec())


func _sync_round_clock() -> void:
	var host: Player = _state.players.get(Net.HOST_ID)
	var host_offset := host.clock_offset() if host != null and not Net.is_host() else INF
	_state.round_time = _clock.now(float(Time.get_ticks_msec()), host_offset)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_air(round_number: int, ids: PackedInt32Array, levels: PackedFloat32Array) -> void:
	if round_number == _state.round_number and ids.size() == levels.size():
		oxygen_system.apply_air(ids, levels)


@rpc("authority", "call_local", "reliable")
func _rpc_gasp(round_number: int, peer_id: int, on: bool) -> void:
	if round_number == _state.round_number:
		oxygen_system.apply_gasp(peer_id, on)


@rpc("authority", "call_local", "reliable")
func _rpc_keeper_visit(round_number: int, visit: int, mood: int, post: Vector2i, cells: PackedInt32Array) -> void:
	if round_number == _state.round_number:
		keeper_system.apply_visit(visit, mood, post, cells)


@rpc("authority", "call_local", "reliable")
func _rpc_meteor(round_number: int, index: int, cell: Vector2i) -> void:
	if round_number == _state.round_number:
		space_system.apply_meteor(index, cell)


@rpc("authority", "call_local", "reliable")
func _rpc_keeper_fed(round_number: int, drops: PackedInt32Array) -> void:
	if round_number == _state.round_number:
		keeper_system.apply_fed(drops)


func _host_tick(delta: float) -> void:
	bomb_system.host_tick(delta)
	item_system.host_tick_actions(delta)

	if not _state.tree_timers.is_empty():
		for cell: Vector2i in _state.tree_timers.keys():
			_state.tree_timers[cell] -= delta
			if _state.tree_timers[cell] <= 0.0:
				_state.tree_timers.erase(cell)
				_rpc_tree_regrown.rpc(cell)

	for peer_id: int in _state.players:
		var player := _state.players[peer_id]
		if not player.alive:
			continue
		var cell := ArenaGrid.world_to_cell(player.latest_position)
		if _state.flames.has(cell):
			var credit: MatchState.FlameCredit = _state.flame_credits.get(cell)
			if credit != null:
				var killer := trap_system.host_killer(peer_id, credit.owner_id)
				var cause := MatchRecord.Cause.TRAP if killer != credit.owner_id else credit.cause
				_rpc_player_died.rpc(peer_id, killer, cause, credit.chain)
			else:
				_rpc_player_died.rpc(peer_id, 0, MatchRecord.Cause.BOMB, PackedInt32Array())
			continue
		power_up_system.host_pick_up(peer_id, cell)
	trap_system.host_tick()

	if _showdown_wait > 0.0:
		_showdown_wait = maxf(_showdown_wait - delta, 0.0)
		if _showdown_wait == 0.0:
			_host_check_round_end()



func _host_check_round_end() -> void:
	if _state.phase != Phase.PLAYING:
		return
	var ids: Array[int] = []
	ids.assign(_state.players.keys())
	var humans := Seats.active_humans(Net.players, ids)
	if Scoring.round_over(_state.alive_ids(), _state.round_player_count):
		_rpc_round_ending.rpc(_state.round_number)
		_after(Tuning.END_DELAY * _pace, _host_finish_round)
		return
	var showdown := Scoring.showdown(_state.alive_ids(), humans, _state.round_player_count)
	if showdown and not _clock.showdown:
		if _showdown_wait < 0.0:
			_showdown_wait = Tuning.SHOWDOWN_DELAY * _pace
		if _showdown_wait > 0.0:
			return
	_showdown_wait = -1.0
	if showdown != _clock.showdown:
		_sync_round_clock()
		_rpc_showdown.rpc(_state.round_number, showdown, _state.round_time, Time.get_ticks_msec())


@rpc("authority", "call_local", "reliable")
func _rpc_round_ending(round_number: int) -> void:
	if round_number == _state.round_number and _state.phase == Phase.PLAYING:
		_state.phase = Phase.ENDING
		var survivors: Array[Player] = []
		for peer_id: int in _state.alive_ids():
			survivors.append(_state.players[peer_id])
		_freeze.start(survivors, (Tuning.END_DELAY + Tuning.END_CHEER_AFTER_BANNER) * _pace)


@rpc("authority", "call_local", "reliable")
func _rpc_showdown(round_number: int, on: bool, round_time: float, host_ms: int) -> void:
	if round_number != _state.round_number or _state.phase != Phase.PLAYING or on == _clock.showdown \
			or not is_finite(round_time):
		return
	var now := float(Time.get_ticks_msec())
	var host: Player = _state.players.get(Net.HOST_ID)
	var switch_ms := float(host_ms) if Net.is_host() else now
	if not Net.is_host() and host != null and host.clock_offset() != INF:
		switch_ms = minf(now, host_ms + host.clock_offset())
	if on:
		hazard_system.start_showdown(round_time)
	_clock.set_showdown(on, round_time, switch_ms, host_ms, now)
	_sync_round_clock()
	print("[Match] showdown %s at %.0f s" % ["on" if on else "off", round_time])


func _host_finish_round() -> void:
	var winners := Scoring.round_winners(_state.alive_ids(), _state.round_player_count)
	for peer_id: int in winners:
		_scores[peer_id] = _scores.get(peer_id, 0) + 1
	_state.record.end_round(winners, _state.round_time, _state.sudden_death_at, _scores)
	var winner := Scoring.match_winner(_scores, _target_score)
	var match_over := winner != 0
	if not match_over and _host_too_few_players():
		match_over = true
		winner = _host_last_player()
	var max_rounds := int(DevFlags.get_value("max-rounds", "0"))
	if not match_over and max_rounds > 0 and _state.round_number >= max_rounds:
		match_over = true
		winner = Scoring.match_winner(_scores, 1)
	if match_over:
		winners.clear()
		if winner != 0:
			winners.append(winner)
	_rpc_round_over.rpc(_state.round_number, PackedInt32Array(winners), _scores.duplicate(), match_over)
	if match_over:
		_after((Tuning.BANNER_TIME + 1.0) * _pace, _host_end_match.bind(winner))
	else:
		Net.admit_now = true
		Net.admit_held()
		_break_ends_ms = Time.get_ticks_msec() + int((Tuning.BANNER_TIME + Tuning.SCOREBOARD_TIME) * _pace * 1000.0
				/ Engine.time_scale)
		_after((Tuning.BANNER_TIME + Tuning.SCOREBOARD_TIME) * _pace, _host_next_round)


func _host_next_round() -> void:
	if _hold or _state.phase != Phase.ROUND_OVER or _match_over:
		return
	if _host_too_few_players():
		_match_over = true
		_host_end_match(_host_last_player())
		return
	if not _all_ready():
		if _ready_deadline == 0:
			_ready_deadline = Time.get_ticks_msec() + int(READY_TIMEOUT * 1000.0)
		if Time.get_ticks_msec() < _ready_deadline:
			_after(0.1, _host_next_round)
			return
	_host_start_round()


func _host_too_few_players() -> bool:
	return _started_with_several and Net.players.size() < 2


func _host_last_player() -> int:
	return Net.get_player_ids()[0] if Net.players.size() == 1 else 0


func _all_ready() -> bool:
	if Net.has_pending_joins():
		return false
	for peer_id: int in Seats.active_humans(Net.players, Net.get_player_ids()):
		if not _ready_peers.has(peer_id):
			return false
	return true


func _host_end_match(winner_id: int) -> void:
	var summary := _state.record.summary(Net.get_player_ids(), winner_id)
	var awarded := PackedStringArray()
	for award: Dictionary in summary["awards"]:
		awarded.append("%s=%d" % [award["id"], award["peer_id"]])
	print("[Match] match over winner=%d awards=%s" % [winner_id, ",".join(awarded)])
	Net.end_match(_scores, winner_id, summary)


func _show_match_point(ids: Array[int]) -> void:
	var ready := Scoring.match_point_ids(_scores, ids, _target_score)
	if ready.is_empty():
		return
	var names := PackedStringArray()
	for peer_id: int in ready:
		names.append(Net.get_player_name(peer_id))
	_hud.show_round_tag("MATCH POINT\n%s" % " & ".join(names))
	print("[Match] match point for %s" % [ready])


func _show_count(value: int) -> void:
	if _state.phase == Phase.COUNTDOWN:
		_hud.show_big_text(str(value), 140)
		Audio.play("countdown_beep", 0.0)


func _show_scoreboard() -> void:
	_hud.show_scoreboard(Net.get_player_ids(), _scores, not Net.solo, _hold, Net.get_player_name(_holder),
			Tuning.SCOREBOARD_TIME * _pace)
	var hold_break := float(DevFlags.get_value("hold-break", "0"))
	if hold_break > 0.0 and _state.round_number == 1 and not _hold:
		_on_hold_pressed()
		_after(hold_break, _on_hold_pressed)


func _set_arena_visible(shown: bool) -> void:
	_view.visible = shown
	for frame: ArenaFrame in _frames:
		frame.visible = shown


func _show_waiting_text() -> void:
	if _state.phase == Phase.WAITING:
		_hud.show_big_text("Waiting for\nthe other players", 64)


func _layout() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	var safe := ScreenSafe.safe_rect(self, size)
	var shown_size := VIEW_RECT.size
	var framed := shown_size + Vector2.ONE * 2.0 * ArenaFrame.POST_OUT
	var side_scale := minf((safe.size.x - 2.0 * (SIDE_GUTTER + 2.0 * MARGIN)) / framed.x,
			safe.size.y / framed.y)
	var top_scale := minf(safe.size.x / framed.x,
			(safe.size.y - 2.0 * (TOP_GUTTER + 2.0 * MARGIN)) / framed.y)
	var side_mode := side_scale >= top_scale
	var zoom := maxf(maxf(side_scale, top_scale), 0.05)
	var shown := (shown_size * zoom).round()
	var origin := (safe.position + (safe.size - shown) / 2.0).round()
	_view.position = origin
	_view.size = shown
	_world.scale = Vector2.ONE * zoom
	_world.position = -VIEW_RECT.position * zoom
	for frame: ArenaFrame in _frames:
		frame.place(Rect2(origin, shown), zoom)
	_hud.place(Rect2(origin, shown), side_mode, safe, MARGIN)


func _on_player_left(peer_id: int) -> void:
	print("[Match] player %d left" % peer_id)
	_remove_round_player(peer_id)
	_scores.erase(peer_id)
	if not Net.is_host():
		return
	_ready_peers.erase(peer_id)
	_host_recheck()


func _host_recheck() -> void:
	if _state.phase == Phase.WAITING:
		_host_check_ready()
	else:
		_host_check_round_end()


func _remove_round_player(peer_id: int) -> void:
	bot_driver.remove_brain(peer_id)
	_state.pilots.erase(peer_id)
	if _state.players.has(peer_id):
		_state.players[peer_id].queue_free()
		_state.players.erase(peer_id)
	_state.stats.erase(peer_id)
	_state.item_actions.erase(peer_id)
	_hud.remove_player(peer_id)


func _on_player_away_changed(peer_id: int, away: bool) -> void:
	presence_system.on_away_changed(peer_id, away)
	if Net.is_host():
		_host_recheck()


@rpc("authority", "call_remote", "reliable")
func _rpc_handover(round_number: int, at: Vector2, facing: int) -> void:
	presence_system.apply_handover(round_number, at, facing)


func _on_player_rekeyed(old_id: int, new_id: int) -> void:
	print("[Match] seat %d now played by %d" % [old_id, new_id])
	if _scores.has(old_id):
		_scores[new_id] = _scores[old_id]
		_scores.erase(old_id)
	_state.record.rekey(old_id, new_id)
	_ready_peers.erase(old_id)
	if _state.players.has(old_id) and _state.phase != Phase.ROUND_OVER:
		_remove_round_player(old_id)
		_host_check_round_end()
	for peer_id: int in _ready_remote_peers():
		_rpc_sync_scores.rpc_id(peer_id, _scores.duplicate())


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_scores(scores: Dictionary) -> void:
	_scores.assign(scores)
	_hud.set_scores(_scores)
	if _hud.is_scoreboard_visible():
		_hud.update_scoreboard(Net.get_player_ids(), _scores)


func _on_hold_pressed() -> void:
	if Net.solo or _state.phase != Phase.ROUND_OVER:
		return
	if Net.is_host():
		_host_set_hold(not _hold, Net.my_id())
	else:
		_rpc_request_hold.rpc_id(Net.HOST_ID, _state.round_number, not _hold)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_hold(round_number: int, holding: bool) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if Net.is_host() and round_number == _state.round_number and Net.players.has(sender) and not Net.is_bot(sender):
		_host_set_hold(holding, sender)


func _host_set_hold(holding: bool, by_id: int) -> void:
	if _state.phase != Phase.ROUND_OVER or _match_over or holding == _hold:
		return
	for peer_id: int in _ready_remote_peers():
		_rpc_hold.rpc_id(peer_id, _state.round_number, holding, by_id)
	_rpc_hold(_state.round_number, holding, by_id)


# Peers whose match screen is loaded: a phone that just joined has none until it says it is ready.
func _ready_remote_peers() -> Array[int]:
	var result: Array[int] = []
	for peer_id: int in multiplayer.get_peers():
		if _ready_peers.has(peer_id):
			result.append(peer_id)
	return result


@rpc("authority", "call_local", "reliable")
func _rpc_hold(round_number: int, holding: bool, by_id: int) -> void:
	if round_number != _state.round_number or _state.phase != Phase.ROUND_OVER:
		return
	_hold = holding
	_holder = by_id if holding else 0
	_hud.set_hold(holding, Net.get_player_name(by_id))
	print("[Match] round break %s by %d" % ["held" if holding else "released", by_id])
	if Net.is_host() and not holding:
		_host_next_round()


func _clear_round() -> void:
	for layer: Node2D in [_state.power_up_layer, _state.mine_layer, _state.bomb_layer, _state.flame_layer,
			_state.player_layer, _state.dart_layer, _state.pineapple_layer]:
		for child: Node in layer.get_children():
			child.queue_free()
	_state.clear_round()
	bot_driver.clear()
	pilot_controller.clear()
	_freeze.clear()
	_clock.end_showdown()
	_showdown_wait = -1.0


func _after(seconds: float, callback: Callable) -> void:
	get_tree().create_timer(seconds, false).timeout.connect(_run_if_same_round.bind(_state.round_number, callback))


func _run_if_same_round(round_number: int, callback: Callable) -> void:
	if round_number == _state.round_number:
		callback.call()


## Host: the peer behind a gameplay request, or 0 when it may not play in this round.
func _playing_sender(round_number: int) -> int:
	var sender := multiplayer.get_remote_sender_id()
	if Net.is_host() and round_number == _state.round_number and _state.phase == Phase.PLAYING \
			and _state.players.has(sender) \
			and not Net.is_away(sender):
		return sender
	return 0
