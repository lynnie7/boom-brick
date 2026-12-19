class_name SpaceSystem
extends RefCounted
## Space, on the round clock. Every phone moves the satellites, shoves and teleports the monkeys it drives,
## and lands the meteors the host announced; only the host picks meteor cells and kills.

const PAD_REACH := 0.25 * ArenaGrid.CELL_SIZE
const SWEEP_AHEAD := 0.8

var _match: Match
var _state: MatchState
var _view := SpaceView.new()
## Monkeys that came out of a pad and have not stepped off it yet.
var _on_exit: Dictionary[int, bool] = {}


func _init(match_node: Match, state: MatchState) -> void:
	_match = match_node
	_state = state


func add_view(world: Node2D, above: Node) -> Node:
	_view.name = "Space"
	_view.setup(_state)
	world.add_child(_view)
	world.move_child(_view, above.get_index() + 1)
	return _view


func reset_round() -> void:
	_on_exit.clear()
	_view.reset(_state.has_space)


func stop() -> void:
	_view.stop()


func advance(delta: float) -> void:
	if not _state.has_space:
		return
	var flying := Space.satellite_flies(_state.round_time, _state.sudden_death_at)
	var layout := _state.arena.grid.layout
	_state.satellite_cells.assign(Space.satellite_cells(layout, _state.round_time) if flying else [])
	if _state.phase == MatchState.Phase.PLAYING:
		if flying:
			_shove(delta)
		_teleport()
		if Net.is_host():
			_host_plan_meteors()
		_land_meteors()
	_view.advance(_state.round_time, _state.sudden_death_at)


## Bots: pads are not for them, and they keep out of the satellites' way.
func no_go_cells() -> Array[Vector2i]:
	var layout := _state.arena.grid.layout
	var result := Space.pads(layout)
	if Space.satellite_flies(_state.round_time, _state.sudden_death_at):
		result.append_array(Space.satellite_sweep(layout, _state.round_time, SWEEP_AHEAD))
	return result


func apply_meteor(index: int, cell: Vector2i) -> void:
	if not _state.has_space or index < 0 or not MapGen.inner_cells().has(cell) or _state.meteors.has(index):
		return
	_state.meteors[index] = cell
	_view.show_meteor(index, cell)
	if Net.is_host():
		print("[Match] meteor %d at %s" % [index, cell])
	Audio.play("meteor_fall", 0.05, _state.pan_at(ArenaGrid.cell_to_world(cell)))


func _shove(delta: float) -> void:
	var is_solid := Movement.solid_check(_state.arena.grid, _state.bombs)
	for lane: Space.Lane in Space.lanes(_state.arena.grid.layout):
		var satellite := lane.position(_state.round_time)
		var heading := lane.heading(_state.round_time)
		for peer_id: int in _state.pilots:
			var player: Player = _state.players.get(peer_id)
			if player == null or not player.alive:
				continue
			var pilot := _state.pilots[peer_id]
			var pushed := Space.push(player.position, satellite, heading, delta, is_solid, pilot.ignored)
			if pushed != player.position:
				pilot.ignored = Movement.still_overlapping(pushed, pilot.ignored)
				player.set_local_state(pushed, player.facing)


func _teleport() -> void:
	for peer_id: int in _state.pilots:
		var player: Player = _state.players.get(peer_id)
		if player == null or not player.alive:
			continue
		var cell := ArenaGrid.world_to_cell(player.position)
		if _state.arena.grid.pad_exit(cell) == ArenaGrid.NO_PAD:
			_on_exit.erase(peer_id)
			continue
		if _on_exit.has(peer_id) or player.position.distance_to(ArenaGrid.cell_to_world(cell)) > PAD_REACH:
			continue
		var exit := Space.teleport_exit(_state.arena.grid, _state.bombs, cell)
		if exit == Space.NO_CELL:
			continue
		var pilot := _state.pilots[peer_id]
		pilot.slide = Vector2i.ZERO
		pilot.ignored.clear()
		player.set_local_state(ArenaGrid.cell_to_world(exit), player.facing)
		player.reset_physics_interpolation()
		_on_exit[peer_id] = true


func _host_plan_meteors() -> void:
	var warned := Space.warned_by(_state.round_time)
	while _state.meteors_planned < warned:
		var index := _state.meteors_planned
		_state.meteors_planned += 1
		if _state.round_time - Space.warn_time(index) > Tuning.METEOR_WARNING \
				or Space.meteor_time(index) >= _state.sudden_death_at:
			continue
		var players: Array[Vector2i] = []
		for peer_id: int in _state.alive_ids():
			players.append(ArenaGrid.world_to_cell(_state.players[peer_id].latest_position))
		var spared: Array[Vector2i] = _state.closing_order.slice(SuddenDeath.final_area_index())
		spared.append_array(_state.meteors.values())
		var cell := Space.pick_meteor_cell(_state.arena.grid, players, spared, _state.rng)
		if cell != Space.NO_CELL:
			_match._rpc_meteor.rpc(_state.round_number, index, cell)


func _land_meteors() -> void:
	for index: int in _state.meteors.keys():
		if _state.round_time >= Space.meteor_time(index):
			var cell := _state.meteors[index]
			_state.meteors.erase(index)
			_land(cell)


func _land(cell: Vector2i) -> void:
	var victims: Array[int] = []
	if Net.is_host():
		for peer_id: int in _state.players:
			var player := _state.players[peer_id]
			if player.alive and SuddenDeath.hit(player.latest_position, cell) == SuddenDeath.Hit.KILL:
				victims.append(peer_id)
	if _state.arena.grid.get_cell(cell) == ArenaGrid.Cell.FLOOR:
		_state.arena.make_crater(cell)
	_view.meteor_landed(cell)
	Audio.play("meteor_hit", 0.06, _state.pan_at(ArenaGrid.cell_to_world(cell)))
	_match.pilot_controller.push_out(cell, victims)
	if Net.is_host():
		_match.hazard_system.host_clear_cell(cell, victims, MatchRecord.Cause.METEOR)
