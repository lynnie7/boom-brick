class_name HazardSystem
extends RefCounted
## Sudden death (hurry up, timer ticks, closing walls) and the pirate cannons, all on the round clock.

const HURRY_MUSIC_SPEED := 1.12

var _match: Match
var _state: MatchState
var _closing: ClosingWalls
var _cannons := CannonView.new()
var _hurried := false
var _last_tick := 0


func _init(match_node: Match, state: MatchState) -> void:
	_match = match_node
	_state = state


## Returns the cannon view: the next layer goes above it.
func add_view(world: Node2D, above: Node, closing: ClosingWalls) -> Node:
	_closing = closing
	_closing.setup(_state.arena, _state.closing_order)
	_cannons.name = "Cannons"
	_cannons.setup(_state.arena, _state.bombs)
	world.add_child(_cannons)
	world.move_child(_cannons, above.get_index() + 1)
	return _cannons


func reset_round(round_seconds: float, closing_order: Array[Vector2i]) -> void:
	_hurried = false
	_last_tick = 0
	_cannons.reset(_state.has_cannons)
	_state.sudden_death_at = maxf(round_seconds, 0.0)
	# Changed in place: the closing walls hold the same array.
	_state.closing_order.assign(closing_order)
	_closing.reset(_state.sudden_death_at)
	_state.hud.set_timer(_state.sudden_death_at)


func peek(countdown: float) -> void:
	if _state.has_cannons:
		_cannons.peek(countdown)


func stop() -> void:
	_closing.stop(_state.closed)
	_cannons.stop()


func advance(_delta: float) -> void:
	_advance_sudden_death()
	if _state.has_cannons:
		_advance_cannons()


## The walls start closing now if they were not yet.
func start_showdown(round_time: float) -> void:
	if round_time < _state.sudden_death_at:
		_state.sudden_death_at = maxf(round_time, 0.0)
		_closing.reset(_state.sudden_death_at)
	_hurried = true
	_state.hud.show_big_text("SHOWDOWN!", 110, 0.6, true)
	Audio.play("hurry_up", 0.0)
	Audio.set_music_speed(HURRY_MUSIC_SPEED)


func _advance_sudden_death() -> void:
	var seconds_left := _state.sudden_death_at - _state.round_time
	_state.hud.set_timer(seconds_left)
	_tick_timer(seconds_left)
	if not _hurried and _state.round_time >= _state.sudden_death_at:
		_hurried = true
		if _state.phase == MatchState.Phase.PLAYING:
			_state.hud.show_hurry_up()
			Audio.play("hurry_up", 0.0)
			Audio.set_music_speed(HURRY_MUSIC_SPEED)
		print("[Match] hurry up at %.0f s" % _state.round_time)
	while _state.closed < _state.closing_order.size() \
			and _state.round_time >= SuddenDeath.land_time(_state.closed, _state.sudden_death_at):
		_close_cell(_state.closing_order[_state.closed])
		_state.closed += 1
		if _state.closed == _state.closing_order.size():
			print("[Match] arena closed")
	_closing.advance(_state.round_time)


func _tick_timer(seconds_left: float) -> void:
	var whole := ceili(seconds_left)
	if _state.phase == MatchState.Phase.PLAYING and whole > 0 and whole <= Tuning.TIMER_ALERT \
			and whole != _last_tick:
		Audio.play("timer_tick", 0.0, 0.0, 1.08 if whole <= 3 else 1.0)
	_last_tick = whole


func _advance_cannons() -> void:
	var fired := Cannons.fired_by(_state.round_time)
	while _state.cannon_shots < fired:
		if Net.is_host() and _state.phase == MatchState.Phase.PLAYING:
			_match.bomb_system.host_fire_cannon(Cannons.cell(_state.cannon_shots))
		_state.cannon_shots += 1
	# Once the round is decided (ENDING) nothing fires: no boom or recoil without a flame.
	if _state.phase == MatchState.Phase.PLAYING:
		_cannons.advance(_state.round_time)


func _close_cell(cell: Vector2i) -> void:
	var victims: Array[int] = []
	if Net.is_host():
		for peer_id: int in _state.players:
			var player := _state.players[peer_id]
			if player.alive and SuddenDeath.hit(player.latest_position, cell) == SuddenDeath.Hit.KILL:
				victims.append(peer_id)
	_state.arena.close_cell(cell)
	_state.tree_timers.erase(cell)
	Audio.play("block_land", 0.08, _state.pan_at(ArenaGrid.cell_to_world(cell)))
	_match.pilot_controller.push_out(cell, victims)
	if Net.is_host():
		host_clear_cell(cell, victims, MatchRecord.Cause.WALL)


## A cell that just turned solid: its mine and power-up go, its bomb goes off, the monkeys on it die.
func host_clear_cell(cell: Vector2i, victims: Array[int], cause: MatchRecord.Cause) -> void:
	var mine_ids := PackedInt32Array()
	if _state.mines.has(cell):
		mine_ids.append(_state.mines[cell].id)
		_state.mines.erase(cell)
	var lost: Array[Vector2i] = []
	if _state.power_ups.has(cell):
		lost.append(cell)
	if not mine_ids.is_empty() or not lost.is_empty():
		_match._rpc_explosion.rpc(PackedInt32Array(), mine_ids, PackedInt32Array(), PackedInt32Array(),
				MatchState.pack_cells(lost), PackedInt32Array())
	var bomb: Bomb = _state.bombs.get(cell)
	if bomb != null:
		bomb.stop_slide()
		bomb.drifting = false
		_match.bomb_system.host_explode([cell] as Array[Vector2i])
	for victim: int in victims:
		_match._rpc_player_died.rpc(victim, 0, cause, PackedInt32Array())
