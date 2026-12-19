class_name BotDriver
extends RefCounted

var _match: Match
var _state: MatchState
var _brains: Dictionary[int, BotBrain] = {}
var _send_cooldown := 0.0
var _shared: BotBrain.Snapshot
var _own: Dictionary[int, BotBrain.Snapshot] = {}  # each brain's snapshot, refilled every update
var _shared_frame := -1


func _init(match_node: Match, state: MatchState) -> void:
	_match = match_node
	_state = state


func add_brain(peer_id: int, brain: BotBrain) -> void:
	_brains[peer_id] = brain


func has_brain(peer_id: int) -> bool:
	return _brains.has(peer_id)


func remove_brain(peer_id: int) -> void:
	_brains.erase(peer_id)
	_own.erase(peer_id)


func clear() -> void:
	_brains.clear()
	_own.clear()
	_shared = null


func drive_bots(delta: float) -> void:
	for peer_id: int in _brains:
		var player: Player = _state.players.get(peer_id)
		if peer_id != Net.my_id() and player != null and player.alive:
			drive(peer_id, delta)


func drive(peer_id: int, delta: float) -> void:
	var intent := _brains[peer_id].update(_snapshot(peer_id), delta)
	if intent.direction != Vector2i.ZERO:
		_match.pilot_controller.drive_straight(peer_id, intent.direction, intent.max_distance, delta)
	else:
		_state.pilots[peer_id].push_cooldown -= delta
	if intent.face != Vector2i.ZERO:
		_match.pilot_controller.turn(peer_id, intent.face)
	if intent.use_item:
		_match.pilot_controller.use_item(peer_id)
	elif intent.drop_bomb and not _state.stats_of(peer_id).has_item():
		_match.pilot_controller.request_bomb(peer_id)
	if intent.push_direction != Vector2i.ZERO:
		_match.pilot_controller.request_push(peer_id, intent.push_direction)


func _snapshot(peer_id: int) -> BotBrain.Snapshot:
	var shared := _shared_snapshot()
	var snap: BotBrain.Snapshot = _own.get(peer_id)
	if snap == null:
		snap = BotBrain.Snapshot.new()
		_own[peer_id] = snap
	snap.enemies.clear()
	snap.enemy_details.clear()
	snap.mines.clear()
	var stats := _state.stats_of(peer_id)
	snap.grid = shared.grid
	snap.bombs = shared.bombs
	snap.flames = shared.flames
	snap.power_ups = shared.power_ups
	snap.pineapples = shared.pineapples
	snap.closing = shared.closing
	snap.keeper_post = shared.keeper_post
	snap.keeper_time_left = shared.keeper_time_left
	snap.hurry = shared.hurry
	snap.vents = shared.vents
	snap.no_go = shared.no_go
	snap.air = INF
	if not shared.vents.is_empty():
		snap.air = BotAir.planned_air(_state.air_of(peer_id), _state.sudden_death_at - _state.round_time)
	snap.me_id = peer_id
	snap.position = _state.players[peer_id].position
	snap.speed = stats.speed()
	snap.bombs_left = stats.bomb_capacity - _state.count_bombs(peer_id)
	snap.flame_range = stats.flame_range
	snap.can_push = stats.glove
	snap.item = stats.item
	snap.item_uses = stats.item_uses
	snap.confused = stats.is_confused()
	snap.frozen_left = _state.pilots[peer_id].busy if _state.pilots.has(peer_id) else 0.0
	snap.sliding = _state.pilots.has(peer_id) and _state.pilots[peer_id].slide != Vector2i.ZERO
	for other_id: int in _state.players:
		var other := _state.players[other_id]
		if other_id != peer_id and other.alive:
			snap.add_enemy(other_id, other.latest_position, Player.direction_of(other.facing),
					_state.stats_of(other_id).item)
	var my_cell := ArenaGrid.world_to_cell(snap.position)
	if Net.is_host():
		for mine: Items.Mine in _state.mines.values():
			if mine.owner_id == peer_id:
				snap.add_mine(mine.cell, mine.flame_range, mine.armed)
	elif peer_id == Net.my_id():
		for marker: Sprite2D in _state.mine_markers.values():
			var cell := ArenaGrid.world_to_cell(marker.position)
			snap.add_mine(cell, stats.flame_range, cell != my_cell)
	return snap


func _shared_snapshot() -> BotBrain.Snapshot:
	var frame := Engine.get_physics_frames()
	if _shared != null and _shared_frame == frame:
		return _shared
	_shared_frame = frame
	_shared = build_shared_snapshot()
	return _shared


## Uncached: what everyone sees right now.
func build_shared_snapshot() -> BotBrain.Snapshot:
	var snap := BotBrain.Snapshot.new()
	snap.grid = _state.arena.grid
	snap.flames = _state.flames  # read-only for the brains, and not touched while they run
	for cell: Vector2i in _state.power_ups:
		snap.power_ups[cell] = _state.power_ups[cell].kind
	for bomb: Bomb in _state.bombs.values():
		# Clients do not count fuses; the bomb's age gives the same value.
		var left := bomb.fuse_left if Net.is_host() else Bomb.FUSE_TIME - bomb.age()
		var cell := slide_stop(bomb, left) if bomb.sliding else bomb.cell
		var drift_left := 0.0
		if bomb.drifting:
			drift_left = bomb.position.distance_to(ArenaGrid.cell_to_world(bomb.cell)) / Conveyor.SPEED_PIXELS
		snap.add_bomb(bomb.id, cell, bomb.flame_range, maxf(left, 0.0), bomb.owner_id, drift_left)
	for pineapple: Items.Pineapple in _state.pineapples.values():
		snap.add_pineapple(pineapple.landing, pineapple.flame_range, pineapple.time_left, pineapple.id,
				pineapple.owner_id)
	if _state.has_cannons:
		# The next cannon shot is seen like a bomb in the wall with a known fuse.
		var shot_in := Cannons.fire_time(_state.cannon_shots) - _state.round_time
		if shot_in <= Tuning.BOMB_FUSE:
			snap.add_pineapple(Cannons.cell(_state.cannon_shots), Cannons.RANGE, shot_in)
	if _state.has_keeper and _state.keeper_mood == Keeper.Mood.MAD and _state.keeper_visit >= 0:
		var time_left := Keeper.visit_time(_state.keeper_visit) - _state.round_time
		if time_left >= -Keeper.RANGE / Tuning.KEEPER_DART_SPEED:
			snap.keeper_post = _state.keeper_post
			snap.keeper_time_left = time_left
	if _state.has_reef and _state.round_time < _state.sudden_death_at:
		for vent: int in Oxygen.CELLS.size():
			var window := Oxygen.window(vent, _state.round_time, _state.sudden_death_at)
			snap.add_vent(Oxygen.CELLS[vent], window.x, window.y)
	if _state.round_time >= _state.sudden_death_at - BotBrain.CLOSING_HORIZON:
		snap.hurry = _state.round_time >= _state.sudden_death_at
		for index: int in range(_state.closed, _state.closing_order.size()):
			snap.closing[_state.closing_order[index]] = SuddenDeath.land_time(index, _state.sudden_death_at) - _state.round_time
	if _state.has_space:
		snap.no_go = _match.space_system.no_go_cells()
		for index: int in _state.meteors:
			var cell := _state.meteors[index]
			snap.closing[cell] = minf(snap.closing.get(cell, INF), Space.meteor_time(index) - _state.round_time)
	return snap


# A glove-pushed bomb whose fuse runs out goes off on the next cell centre, not at the slide's end.
static func slide_stop(bomb: Bomb, fuse_left: float) -> Vector2i:
	# bomb.cell is the centre it is heading to: the fuse must outlast that first stretch.
	var to_centre := bomb.position.distance_to(ArenaGrid.cell_to_world(bomb.cell)) / BombSlide.SPEED_PIXELS
	var cell := bomb.cell
	for step: int in ceili(maxf(fuse_left - to_centre, 0.0) * BombSlide.SPEED):
		if cell == bomb.slide_end:
			break
		cell += bomb.slide_direction
	return cell


func send_states(delta: float) -> void:
	_send_cooldown -= delta
	if _send_cooldown > 0.0:
		return
	_send_cooldown = maxf(_send_cooldown + 1.0 / Match.SEND_RATE, 0.0)
	var ids := PackedInt32Array()
	var positions := PackedVector2Array()
	var facings := PackedInt32Array()
	for peer_id: int in _state.players:
		var player := _state.players[peer_id]
		if (Net.is_bot(peer_id) or Net.is_away(peer_id)) and player.alive and has_brain(peer_id):
			ids.append(peer_id)
			positions.append(player.position)
			facings.append(player.sync_facing())
	if not ids.is_empty():
		_match._rpc_bot_states.rpc(_state.round_number, ids, positions, facings, Time.get_ticks_msec())
