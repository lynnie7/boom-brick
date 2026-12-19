class_name MatchState
extends RefCounted

enum Phase { WAITING, COUNTDOWN, PLAYING, ENDING, ROUND_OVER }

const POWER_UP_SCENE := preload("res://scenes/match/power_up.tscn")

var phase := Phase.WAITING
var round_number := 0
var round_time := 0.0
var sudden_death_at := INF
var closed := 0
var closing_order := SuddenDeath.closing_order(SuddenDeath.centre_area())
var has_water := false
var has_ice := false
var has_cannons := false
var cannon_shots := 0
var has_keeper := false
var keeper_planned := 0
var keeper_visit := -1
var keeper_mood := Keeper.Mood.FEED
var keeper_post := Keeper.NO_POST
var keeper_cells: Array[Vector2i] = []
var keeper_mad_visit := -1
var keeper_fired := true
var keeper_fed := true
var has_reef := false
## Reef: from the host's air updates, predicted in between.
var air: Dictionary[int, float] = {}
var has_space := false
## Space: the cells the satellite covers this frame, and the announced meteors not landed yet by index.
var satellite_cells: Array[Vector2i] = []
var meteors: Dictionary[int, Vector2i] = {}
var meteors_planned := 0
var round_player_count := 0
var rng := RandomNumberGenerator.new()
var awaiting_handover := false
var is_solid: Callable

var arena: Arena
var hud: Hud
var power_up_layer: Node2D
var mine_layer: Node2D
var bomb_layer: Node2D
var flame_layer: Node2D
var player_layer: Node2D
var dart_layer: Node2D
var pineapple_layer: Node2D

var players: Dictionary[int, Player] = {}
var stats: Dictionary[int, PlayerStats] = {}
var pilots: Dictionary[int, PilotController.Pilot] = {}
var bombs: Dictionary[Vector2i, Bomb] = {}
var bomb_ids: Dictionary[int, Bomb] = {}
var power_ups: Dictionary[Vector2i, PowerUpItem] = {}
var flames: Dictionary[Vector2i, float] = {}
var tree_timers: Dictionary[Vector2i, float] = {}
var mines: Dictionary[Vector2i, Items.Mine] = {}
var mine_markers: Dictionary[int, Sprite2D] = {}
var item_actions: Dictionary[int, ItemSystem.ItemAction] = {}
var darts: Dictionary[int, Dart] = {}
var pineapples: Dictionary[int, Items.Pineapple] = {}
var pineapple_origins: Dictionary[int, Vector2i] = {}
var next_bomb_id := 1
var record := MatchRecord.new()
var flame_credits: Dictionary[Vector2i, FlameCredit] = {}
## victim -> the enemy who last sealed them in, and until when (round time) that counts.
var sealed_by: Dictionary[int, int] = {}
var sealed_until: Dictionary[int, float] = {}
var next_dart_id := 1
var next_pineapple_id := 1


static func pack_cells(cells: Array[Vector2i]) -> PackedInt32Array:
	var data := PackedInt32Array()
	for cell: Vector2i in cells:
		data.append_array([cell.x, cell.y])
	return data


static func unpack_cells(data: PackedInt32Array) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for index: int in range(0, data.size() - 1, 2):
		cells.append(Vector2i(data[index], data[index + 1]))
	return cells


func pan_at(world_position: Vector2) -> float:
	return Audio.pan_for(world_position.x / Arena.PIXEL_SIZE.x)


func is_live() -> bool:
	return phase == Phase.PLAYING or phase == Phase.ENDING


func find_bomb(bomb_id: int) -> Bomb:
	return bomb_ids.get(bomb_id)


func local_player() -> Player:
	return players.get(Net.my_id())


func my_stats() -> PlayerStats:
	return stats_of(Net.my_id())


func stats_of(peer_id: int) -> PlayerStats:
	var found: PlayerStats = stats.get(peer_id)
	return found if found != null else PlayerStats.new()


func alive_ids() -> Array[int]:
	var result: Array[int] = []
	for peer_id: int in players:
		if players[peer_id].alive:
			result.append(peer_id)
	return result


func alive_positions(except_id: int) -> Dictionary[int, Vector2]:
	var result: Dictionary[int, Vector2] = {}
	for peer_id: int in players:
		if peer_id != except_id and players[peer_id].alive:
			result[peer_id] = players[peer_id].latest_position
	return result


## Movement's solid check, with the satellite on Space.
func solid_check(grid: ArenaGrid) -> Callable:
	var base := Movement.solid_check(grid, bombs)
	if not has_space:
		return base
	# The array, not self: a lambda holding the state would keep it alive for ever.
	var satellite := satellite_cells
	return func(cell: Vector2i) -> bool: return base.call(cell) or satellite.has(cell)


## The grid flames see: on Space, the satellite stops them like a rock.
func blast_grid() -> ArenaGrid:
	if satellite_cells.is_empty():
		return arena.grid
	var grid := arena.grid.duplicate()
	for cell: Vector2i in satellite_cells:
		grid.set_cell(cell, ArenaGrid.Cell.ROCK)
	return grid


func air_of(peer_id: int) -> float:
	return air.get(peer_id, Tuning.AIR_MAX)


func count_bombs(peer_id: int) -> int:
	var total := 0
	for cell: Vector2i in bombs:
		if bombs[cell].owner_id == peer_id:
			total += 1
	return total


func spawn_power_up(cell: Vector2i, kind: PowerUp.Kind) -> void:
	if kind == PowerUp.Kind.NONE or power_ups.has(cell):
		return
	var item := POWER_UP_SCENE.instantiate() as PowerUpItem
	power_up_layer.add_child(item)
	item.setup(cell, kind)
	power_ups[cell] = item


func clear_round() -> void:
	players.clear()
	stats.clear()
	bombs.clear()
	bomb_ids.clear()
	power_ups.clear()
	flames.clear()
	flame_credits.clear()
	sealed_by.clear()
	sealed_until.clear()
	tree_timers.clear()
	mines.clear()
	mine_markers.clear()
	darts.clear()
	pineapples.clear()
	pineapple_origins.clear()
	item_actions.clear()
	pilots.clear()
	round_time = 0.0
	cannon_shots = 0
	keeper_planned = 0
	keeper_visit = -1
	keeper_post = Keeper.NO_POST
	keeper_cells.clear()
	keeper_mad_visit = -1
	keeper_fired = true
	keeper_fed = true
	air.clear()
	satellite_cells.clear()
	meteors.clear()
	meteors_planned = 0
	closed = 0


class FlameCredit:
	extends RefCounted
	var owner_id := 0
	var cause := MatchRecord.Cause.BOMB
	## Owners from the bomb that started the chain to this flame's bomb, repeats merged.
	var chain := PackedInt32Array()
