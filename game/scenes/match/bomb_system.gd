class_name BombSystem
extends RefCounted

const BOMB_SCENE := preload("res://scenes/match/bomb.tscn")
const FLAME_SCENE := preload("res://scenes/match/flame.tscn")

var _match: Match
var _state: MatchState


func _init(match_node: Match, state: MatchState) -> void:
	_match = match_node
	_state = state


func host_tick(delta: float) -> void:
	var expired: Array[Vector2i] = []
	for cell: Vector2i in _state.bombs:
		var bomb := _state.bombs[cell]
		bomb.fuse_left -= delta
		if bomb.fuse_left <= 0.0 and not bomb.is_moving():
			expired.append(cell)
	for cell: Vector2i in _match.item_system.host_triggered_mines(delta):
		if not expired.has(cell):
			expired.append(cell)
	if not expired.is_empty():
		host_explode(expired)


func host_try_place(peer_id: int, cell: Vector2i) -> void:
	if not _state.is_live():
		return
	var player: Player = _state.players.get(peer_id)
	if player == null or not player.alive:
		return
	if _state.bombs.has(cell) or _state.arena.grid.is_solid(cell) or _state.flames.has(cell) \
			or _state.item_actions.has(peer_id):
		return
	if _state.count_bombs(peer_id) >= _state.stats[peer_id].bomb_capacity or _state.stats[peer_id].is_asleep():
		return
	var known := ArenaGrid.world_to_cell(player.latest_position)
	if absi(known.x - cell.x) + absi(known.y - cell.y) > Tuning.MAX_BOMB_DISTANCE:
		return
	var before := _match.trap_system.host_threats()
	_match._rpc_bomb_placed.rpc(_state.next_bomb_id, cell, peer_id, _state.stats[peer_id].flame_range)
	_state.next_bomb_id += 1
	_match.trap_system.host_check(peer_id, before)
	_state.record.line(peer_id).bombs += 1


func host_try_push(peer_id: int, cell: Vector2i, direction: Vector2i) -> void:
	if not _state.is_live():
		return
	var player: Player = _state.players.get(peer_id)
	if player == null or not player.alive or not _state.stats[peer_id].glove:
		return
	var bomb: Bomb = _state.bombs.get(cell)
	if bomb == null or bomb.is_moving():
		return
	if not BombSlide.is_valid_push(ArenaGrid.world_to_cell(player.latest_position), cell, direction):
		return
	var end := BombSlide.end_cell(cell, direction, _slide_blocked)
	if end != cell:
		var before := _match.trap_system.host_threats()
		_match._rpc_bomb_pushed.rpc(bomb.id, cell, direction, end)
		_state.record.line(peer_id).pushes += 1
		_match.trap_system.host_check(peer_id, before)


## extra: blasts with no bomb (a pineapple, a cannon shot), owned by `extra_owner` (0: nobody).
func host_explode(triggered: Array[Vector2i], extra: Dictionary[Vector2i, int] = {}, extra_owner: int = 0,
		extra_cause: MatchRecord.Cause = MatchRecord.Cause.BOMB) -> void:
	# Moving bombs stay out of the chain: a flame on their cell (or the one they just
	# left) burns their fuse out, so they explode on their next cell centre.
	var ranges: Dictionary[Vector2i, int] = {}
	for cell: Vector2i in _state.bombs:
		if not _state.bombs[cell].is_moving():
			ranges[cell] = _state.bombs[cell].flame_range
	for cell: Vector2i in _state.mines:
		ranges[cell] = maxi(ranges.get(cell, 0), _state.mines[cell].flame_range)
	for cell: Vector2i in extra:
		ranges[cell] = maxi(ranges.get(cell, 0), extra[cell])
	var result := Explosion.compute(_state.blast_grid(), ranges, triggered)
	# Power-ups burn where they are drawn: a drifting one is keyed on the cell it is heading to.
	for cell: Vector2i in _state.power_ups:
		if result.has_flame(_state.power_ups[cell].drawn_cell()):
			result.destroyed_power_ups.append(cell)

	for bomb: Bomb in _state.bombs.values():
		if bomb.is_moving() and (result.has_flame(bomb.cell) or result.has_flame(bomb.previous_cell)):
			bomb.fuse_left = 0.0
	_host_credit(result, extra, extra_owner, extra_cause)

	var flames := PackedInt32Array()
	for cell: Vector2i in result.flames:
		flames.append_array([cell.x, cell.y, result.flames[cell].links])
	var drops := PackedInt32Array()
	for cell: Vector2i in result.destroyed_bricks:
		var kind := PowerUp.roll(_state.rng)
		if kind != PowerUp.Kind.NONE:
			drops.append_array([cell.x, cell.y, kind])
	var shaken: Array[Vector2i] = []
	var spots: Array[Vector2i] = []
	var taken: Dictionary[Vector2i, bool] = {}
	for cell: Vector2i in result.hit_trees:
		var spot := host_banana_spot(cell, result, taken)
		if spot == cell:
			continue
		taken[spot] = true
		shaken.append(cell)
		spots.append(spot)
		drops.append_array([spot.x, spot.y, PowerUp.roll(_state.rng, 1.0)])
		_state.tree_timers[cell] = Tuning.TREE_REGROW_TIME
	var bomb_ids := PackedInt32Array()
	for cell: Vector2i in result.exploded_bombs:
		var bomb: Bomb = _state.bombs.get(cell)
		if bomb != null and not bomb.is_moving():
			bomb_ids.append(bomb.id)
		if _state.mines.has(cell):
			bomb_ids.append(_state.mines[cell].id)
			_state.mines.erase(cell)
	_match._rpc_explosion.rpc(flames, bomb_ids, MatchState.pack_cells(result.destroyed_bricks),
			MatchState.pack_cells(shaken), MatchState.pack_cells(result.destroyed_power_ups), drops)
	host_start_slides(shaken, spots)


func _host_credit(result: Explosion.Result, extra: Dictionary[Vector2i, int], extra_owner: int,
		extra_cause: MatchRecord.Cause) -> void:
	var owners: Dictionary[Vector2i, MatchState.FlameCredit] = {}
	for origin: Vector2i in result.exploded_bombs:
		# Two blasts on one cell (a bomb on a mine, a pineapple on a bomb) go off as the larger one:
		# credit the one that set its range, the bomb on a tie.
		var credit := MatchState.FlameCredit.new()
		var best := 0
		var bomb: Bomb = _state.bombs.get(origin)
		if bomb != null and not bomb.is_moving():
			credit.owner_id = bomb.owner_id
			best = bomb.flame_range
		if _state.mines.has(origin) and _state.mines[origin].flame_range > best:
			credit.owner_id = _state.mines[origin].owner_id
			credit.cause = MatchRecord.Cause.MINE
			best = _state.mines[origin].flame_range
		if extra.has(origin) and (extra[origin] > best or best == 0):
			credit.owner_id = extra_owner
			credit.cause = extra_cause
		owners[origin] = credit
	for origin: Vector2i in result.exploded_bombs:
		var ids: Array[int] = []
		for cell: Vector2i in result.chain(origin):
			ids.append(owners[cell].owner_id)
		owners[origin].chain = PackedInt32Array(MatchRecord.chain_story(ids))
	for cell: Vector2i in result.sources:
		var origin := result.sources[cell]
		var from: MatchState.FlameCredit = owners.get(origin)
		if from == null:
			continue
		if result.destroyed_bricks.has(cell):
			if from.owner_id != 0:
				_state.record.line(from.owner_id).bricks += 1
			continue
		var credit := MatchState.FlameCredit.new()
		credit.owner_id = from.owner_id
		credit.cause = from.cause
		credit.chain = from.chain
		_state.flame_credits[cell] = credit


func host_fire_cannon(cell: Vector2i) -> void:
	var extra: Dictionary[Vector2i, int] = {cell: Cannons.RANGE}
	host_explode([cell] as Array[Vector2i], extra, 0, MatchRecord.Cause.CANNON)
	print("[Match] cannon fired cell=%s" % cell)


func host_banana_spot(tree: Vector2i, result: Explosion.Result, taken: Dictionary[Vector2i, bool]) -> Vector2i:
	var calm: Array[Vector2i] = []
	var burning: Array[Vector2i] = []
	for direction: Vector2i in Explosion.DIRECTIONS:
		var cell := tree + direction
		if _state.arena.grid.is_solid(cell) or taken.has(cell):
			continue
		if (_state.bombs.has(cell) or _state.mines.has(cell)) and not result.exploded_bombs.has(cell):
			continue
		if _state.power_ups.has(cell) and not result.destroyed_power_ups.has(cell):
			continue
		if result.has_flame(cell) or _state.flames.has(cell):
			burning.append(cell)
		else:
			calm.append(cell)
	var spots := calm if not calm.is_empty() else burning
	if spots.is_empty():
		return tree
	return spots[_state.rng.randi_range(0, spots.size() - 1)]


func host_drift_items() -> void:
	if _state.has_ice:
		_host_slide_power_ups()
	if not _state.has_water:
		return
	for bomb: Bomb in _state.bombs.values():
		if bomb.is_moving() or bomb.fuse_left <= 0.0 or not _state.arena.grid.is_water(bomb.cell):
			continue
		var next := Conveyor.next_cell(_state.arena.grid, bomb.cell, _has_bomb)
		if next != bomb.cell:
			_match._rpc_bomb_drift.rpc(bomb.id, bomb.cell, next)
	for item: PowerUpItem in _state.power_ups.values():
		if item.is_drifting() or not _state.arena.grid.is_water(item.cell):
			continue
		var next := Conveyor.next_cell(_state.arena.grid, item.cell, _has_power_up)
		if next != item.cell:
			_match._rpc_power_up_drift.rpc(item.cell, next)


func host_start_slides(trees: Array[Vector2i], spots: Array[Vector2i]) -> void:
	for index: int in trees.size():
		var item: PowerUpItem = _state.power_ups.get(spots[index])
		if item != null and _state.arena.grid.is_ice(spots[index]):
			item.slide = spots[index] - trees[index]


func _host_slide_power_ups() -> void:
	for item: PowerUpItem in _state.power_ups.values():
		if item.slide == Vector2i.ZERO or item.is_drifting():
			continue
		var next := Ice.next_cell(_state.arena.grid, item.cell, item.slide, _blocks_power_up)
		if next == item.cell:
			item.slide = Vector2i.ZERO
		else:
			_match._rpc_power_up_drift.rpc(item.cell, next)


func _blocks_power_up(cell: Vector2i) -> bool:
	return _state.power_ups.has(cell) or _state.bombs.has(cell)


func power_up_at(cell: Vector2i) -> Vector2i:
	var item: PowerUpItem = _state.power_ups.get(cell)
	if item != null and item.drawn_cell() == cell:
		return cell
	if _state.has_water or _state.has_ice:
		for key: Vector2i in _state.power_ups:
			if _state.power_ups[key].drawn_cell() == cell:
				return key
	return Items.NO_CELL


func advance(delta: float) -> void:
	var to_explode: Array[Vector2i] = []
	for bomb: Bomb in _state.bombs.values():
		if bomb.drifting:
			var centre := ArenaGrid.cell_to_world(bomb.cell)
			bomb.position = bomb.position.move_toward(centre, Conveyor.SPEED_PIXELS * delta)
			if bomb.position == centre:
				bomb.drifting = false
				if Net.is_host() and _state.flames.has(bomb.cell):
					bomb.fuse_left = 0.0
			continue
		var budget := BombSlide.SPEED_PIXELS * delta
		while bomb.sliding and budget > 0.0:
			var target := ArenaGrid.cell_to_world(bomb.cell)
			var gap := bomb.position.distance_to(target)
			if gap > budget:
				bomb.position = bomb.position.move_toward(target, budget)
				break
			bomb.position = target
			budget -= gap
			if not _on_centre(bomb, to_explode):
				break
	if not to_explode.is_empty():
		host_explode(to_explode)


func place(bomb_id: int, cell: Vector2i, owner_id: int, flame_range: int) -> void:
	var other: Bomb = _state.bombs.get(cell)
	if other != null and not _move_slide_ahead(other):
		return
	var bomb := BOMB_SCENE.instantiate() as Bomb
	_state.bomb_layer.add_child(bomb)
	bomb.setup(bomb_id, cell, owner_id, flame_range)
	_state.bombs[cell] = bomb
	_state.bomb_ids[bomb_id] = bomb
	_match.pilot_controller.let_off(cell)
	Audio.play("bomb_place", 0.06, _state.pan_at(bomb.position))
	if owner_id == Net.my_id():
		Settings.vibrate(Settings.VIBRATION_BOMB_MS)
	if Net.is_host():
		print("[Match] bomb placed cell=%s owner=%d" % [cell, owner_id])


func apply_push(bomb_id: int, from: Vector2i, direction: Vector2i, end: Vector2i) -> void:
	var bomb := _state.find_bomb(bomb_id)
	if bomb == null:
		return
	if bomb.cell != from:
		move_key(bomb, from)
	for pilot: PilotController.Pilot in _state.pilots.values():
		pilot.ignored.erase(from)
	bomb.start_slide(direction, end)
	Audio.play("bomb_kick", 0.06, _state.pan_at(bomb.position))
	if Net.is_host():
		print("[Match] bomb pushed from=%s dir=%s end=%s" % [from, direction, end])


func apply_drift(bomb_id: int, from: Vector2i, to: Vector2i) -> void:
	var bomb := _state.find_bomb(bomb_id)
	if bomb == null:
		return
	var other: Bomb = _state.bombs.get(to)
	if other != null and other != bomb and not _move_slide_ahead(other):
		return
	if bomb.cell != from or bomb.sliding:
		move_key(bomb, from)
		bomb.stop_slide()
	bomb.drifting = true
	move_key(bomb, to)


func apply_stop(bomb_id: int, cell: Vector2i) -> void:
	var bomb := _state.find_bomb(bomb_id)
	if bomb == null or not bomb.sliding:
		return
	var offset := cell - bomb.cell
	if offset.x * bomb.slide_direction.x + offset.y * bomb.slide_direction.y >= 0:
		# Not reached yet (the usual case: clients run slightly behind the host).
		bomb.slide_end = cell
	else:
		move_key(bomb, cell)
		land(bomb)


func apply_explosion(flames: PackedInt32Array, bombs: PackedInt32Array, bricks: PackedInt32Array,
		trees: PackedInt32Array, lost_power_ups: PackedInt32Array, new_power_ups: PackedInt32Array) -> void:
	for bomb_id: int in bombs:
		var bomb := _state.find_bomb(bomb_id)
		if bomb != null:
			_state.bombs.erase(bomb.cell)
			_state.bomb_ids.erase(bomb_id)
			bomb.queue_free()
		elif _state.mine_markers.has(bomb_id):
			_state.mine_markers[bomb_id].queue_free()
			_state.mine_markers.erase(bomb_id)
	var burned: Array[Vector2i] = []
	for cell: Vector2i in MatchState.unpack_cells(lost_power_ups):
		if _state.power_ups.has(cell):
			burned.append(cell)
			_state.power_ups[cell].queue_free()
			_state.power_ups.erase(cell)
	var brick_cells := MatchState.unpack_cells(bricks)
	for cell: Vector2i in brick_cells:
		_state.arena.destroy_brick(cell)
	for cell: Vector2i in MatchState.unpack_cells(trees):
		_state.arena.set_tree(cell, false)
	for index: int in range(0, flames.size() - 2, 3):
		var cell := Vector2i(flames[index], flames[index + 1])
		var flame := FLAME_SCENE.instantiate() as FlameCell
		flame.position = ArenaGrid.cell_to_world(cell)
		_state.flame_layer.add_child(flame)
		flame.setup(flames[index + 2])
		_state.flames[cell] = FlameCell.LIFETIME
	for index: int in range(0, new_power_ups.size() - 2, 3):
		_state.spawn_power_up(Vector2i(new_power_ups[index], new_power_ups[index + 1]),
				new_power_ups[index + 2] as PowerUp.Kind)
	_play_explosion(flames, brick_cells, burned, not trees.is_empty())
	if Net.is_host():
		print("[Match] explosion bombs=%d flames=%d bricks=%d trees=%d" % [bombs.size(),
				floori(flames.size() / 3.0), brick_cells.size(), floori(trees.size() / 2.0)])


func move_key(bomb: Bomb, cell: Vector2i) -> void:
	if bomb.cell == cell:
		return
	if _state.bombs.get(bomb.cell) == bomb:
		_state.bombs.erase(bomb.cell)
	for pilot: PilotController.Pilot in _state.pilots.values():
		pilot.ignored.erase(bomb.cell)
	bomb.previous_cell = bomb.cell
	bomb.cell = cell
	_state.bombs[cell] = bomb
	_match.pilot_controller.let_off(cell)


## Client only: a glove slide shown late still holds a cell the host has already left; it is
## further on. False when `bomb` rests there (or cannot move on).
func _move_slide_ahead(bomb: Bomb) -> bool:
	var ahead := bomb.cell + bomb.slide_direction
	if not bomb.sliding or _state.bombs.has(ahead) or _state.arena.grid.is_solid(ahead):
		return false
	move_key(bomb, ahead)
	return true


func land(bomb: Bomb) -> void:
	bomb.stop_slide()
	Audio.play("bomb_stop", 0.06, _state.pan_at(bomb.position))


func _on_centre(bomb: Bomb, to_explode: Array[Vector2i]) -> bool:
	if Net.is_host() and (bomb.fuse_left <= 0.0 or _state.flames.has(bomb.cell)):
		bomb.stop_slide()
		to_explode.append(bomb.cell)
		return false
	if bomb.cell == bomb.slide_end:
		land(bomb)
		return false
	var next := bomb.cell + bomb.slide_direction
	if Net.is_host():
		if _slide_blocked(next):
			land(bomb)
			_match._rpc_bomb_stopped.rpc(bomb.id, bomb.cell)
			return false
	elif _state.bombs.has(next) or _state.arena.grid.is_solid(next):
		return false
	move_key(bomb, next)
	return true


func _slide_blocked(cell: Vector2i) -> bool:
	return _state.arena.grid.is_solid(cell) or _state.bombs.has(cell)


func _has_bomb(cell: Vector2i) -> bool:
	return _state.bombs.has(cell)


func _has_power_up(cell: Vector2i) -> bool:
	return _state.power_ups.has(cell)


func _play_explosion(flames: PackedInt32Array, bricks: Array[Vector2i], burned: Array[Vector2i],
		shaken: bool) -> void:
	if flames.size() >= 3:
		var total := 0.0
		for index: int in range(0, flames.size() - 2, 3):
			total += flames[index]
		var centre_x := total / floorf(flames.size() / 3.0) + 0.5
		Audio.play("explosion", 0.07, Audio.pan_for(centre_x / ArenaGrid.WIDTH))
		if not burned.is_empty():
			Audio.play("powerup_burn", 0.06, _state.pan_at(ArenaGrid.cell_to_world(burned[0])))
	if not bricks.is_empty():
		Audio.play("brick_break", 0.06, _state.pan_at(ArenaGrid.cell_to_world(bricks[0])))
	if shaken:
		Audio.play("tree_shake", 0.05)
