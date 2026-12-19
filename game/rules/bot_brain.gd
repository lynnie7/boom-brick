class_name BotBrain
extends RefCounted

const BRICK_REACH := 20
const BRICK_VALUE := 3.0
const PUSH_REACH := 8
const HUNT_GOAL_TIME := 1.5
const PENDING_BOMB_TIME := 0.5
const STUCK_TIME := 0.5
const STILL_TIME := 1.0
const BLOCK_TIME := 2.0
const BAD_SPOT_TIME := 3.0
const ARRIVE := 0.5
const WATER_SLACK := 0.3 * ArenaGrid.CELL_SIZE
const DRIFT_HORIZON := 8
const MIN_UPSTREAM_SPEED := 0.25
const MIN_PLAN_SPEED := 0.1
const MINE_ZONE_PENALTY := 1.0
const CLOSING_HORIZON := BotDanger.CLOSING_HORIZON
const SHELTER_SLACK := 1.5
const BAD_ESCAPE_SLACK := 1.0
const CUT_OFF_TIME := 3.0
const CLOSING_SOON := 6.0
const MAX_WAIT := 1.5
const KEEP_EPSILON := 0.004
const NO_CELL := Vector2i(-9999, -9999)
const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]

enum Goal { NONE, ESCAPE, POWER_UP, BRICK, HUNT, WANDER, ITEM, DODGE, AIR }
enum Level { EASY, NORMAL, HARD }


class BombInfo:
	extends RefCounted
	var id := 0
	var cell := Vector2i.ZERO
	var flame_range := 1
	var time_left := 0.0
	var owner_id := 0
	var drift_left := -1.0
	var chains := true


class Misread:
	extends RefCounted
	var fuse_error := 0.0
	var range_up := 0
	var range_down := 0
	var seen := BombInfo.new()


class MineInfo:
	extends RefCounted
	var cell := Vector2i.ZERO
	var flame_range := 1
	var armed := false


class EnemyInfo:
	extends RefCounted
	var id := 0
	var position := Vector2.ZERO
	var facing := Vector2i.DOWN
	var item := PowerUp.Kind.NONE


class Snapshot:
	extends RefCounted
	var grid: ArenaGrid
	var bombs: Array[BotBrain.BombInfo] = []
	var flames: Dictionary[Vector2i, float] = {}
	var power_ups: Dictionary[Vector2i, int] = {}
	var me_id := 0
	var position := Vector2.ZERO
	var speed := Tuning.BASE_SPEED
	var bombs_left := 1
	var flame_range := Tuning.BASE_FLAME_RANGE
	var can_push := false
	var enemies: Array[Vector2] = []
	var enemy_details: Array[BotBrain.EnemyInfo] = []
	var item := PowerUp.Kind.NONE
	var item_uses := 0
	var mines: Array[BotBrain.MineInfo] = []
	var pineapples: Array[BotBrain.BombInfo] = []
	var keeper_post := Keeper.NO_POST
	var keeper_time_left := 0.0
	var confused := false
	var frozen_left := 0.0
	var sliding := false
	var closing: Dictionary[Vector2i, float] = {}
	var hurry := false
	## Reef: INF when it lasts until sudden death (BotAir.planned_air).
	var air := INF
	var vents: Array[BotAir.Vent] = []
	## Cells the bot never walks into: Space pads and the satellite's way.
	var no_go: Array[Vector2i] = []

	func add_enemy(enemy_id: int, enemy_position: Vector2, enemy_facing: Vector2i,
			enemy_item := PowerUp.Kind.NONE) -> void:
		var enemy := BotBrain.EnemyInfo.new()
		enemy.id = enemy_id
		enemy.position = enemy_position
		enemy.facing = enemy_facing
		enemy.item = enemy_item
		enemy_details.append(enemy)
		enemies.append(enemy_position)

	func add_mine(cell: Vector2i, mine_range: int, armed: bool) -> void:
		var mine := BotBrain.MineInfo.new()
		mine.cell = cell
		mine.flame_range = mine_range
		mine.armed = armed
		mines.append(mine)

	## id 0 (a cannon shot, a test): seen at once, like the bot's own throws.
	func add_pineapple(cell: Vector2i, pineapple_range: int, time_left: float, pineapple_id := 0,
			owner := 0) -> void:
		var info := BotDanger.pineapple_info(cell, pineapple_range, time_left)
		info.id = pineapple_id
		info.owner_id = owner
		pineapples.append(info)

	func add_vent(cell: Vector2i, opens_in: float, closes_in: float) -> void:
		var vent := BotAir.Vent.new()
		vent.cell = cell
		vent.opens_in = opens_in
		vent.closes_in = closes_in
		vents.append(vent)

	func add_bomb(bomb_id: int, cell: Vector2i, bomb_range: int, time_left: float, owner: int,
			drift_left := -1.0) -> void:
		var bomb := BotBrain.BombInfo.new()
		bomb.id = bomb_id
		bomb.cell = cell
		bomb.flame_range = bomb_range
		bomb.time_left = time_left
		bomb.owner_id = owner
		bomb.drift_left = drift_left
		bombs.append(bomb)


class Intent:
	extends RefCounted
	var direction := Vector2i.ZERO
	var max_distance := 0.0
	var drop_bomb := false
	var push_direction := Vector2i.ZERO
	var use_item := false
	var face := Vector2i.ZERO


class Reach:
	extends RefCounted
	var parents: Dictionary[Vector2i, Vector2i] = {}
	var depths: Dictionary[Vector2i, int] = {}
	var enters: Dictionary[Vector2i, float] = {}


var _keeper_coming := Keeper.NO_POST
var _keeper_seen := Keeper.NO_POST
var _keeper_notice := 0.0
var _keeper_darts: Dictionary[Vector2i, float] = {}
var reaction_min := BotProfile.REACTION_MIN
var reaction_max := BotProfile.REACTION_MAX
var level := Level.NORMAL
var mistakes := true

var _profile: BotProfile
var _rng := RandomNumberGenerator.new()
var _goal := Goal.NONE
var _goal_cell := NO_CELL
var _goal_age := 0.0
var _age := 0.0
var _path: Array[Vector2i] = []
var _think_left := 0.0
var _stuck_time := 0.0
var _heading := NO_CELL
var _progress_cell := NO_CELL
var _progress_best := INF
var _noticed: Dictionary[int, float] = {}
var _misread: Dictionary[int, Misread] = {}
var _pineapple_noticed: Dictionary[int, float] = {}
var _seen_pineapples: Array[BombInfo] = []
var _pending_cell := NO_CELL
var _pending_time := 0.0
var _pending_range := 0
var _bad_spots: Dictionary[Vector2i, float] = {}
var _blocked_cells: Dictionary[Vector2i, float] = {}
var _push_rolled: Dictionary[Vector2i, bool] = {}
var _still_time := 0.0
var _last_position := Vector2.INF
var _correcting := Vector2i.ZERO
var _item_wait := 0.0
var _item_held := 0.0
var _held_kind := PowerUp.Kind.NONE
var _dodge_wait := 0.0
var _escape_margin := 0.0
var _escape_hopeless := false
var _escape_hold := 0.0
var _windup_face := Vector2i.ZERO
var _windup_left := 0.0
var _goal_follows_enemy := false
var _holding := false
var _drop_cell := NO_CELL
var _drop_danger: Dictionary[Vector2i, PackedVector2Array] = {}
var _no_windows := PackedVector2Array()

var _snap: Snapshot
var _delta := 0.0
var _bombs: Dictionary[Vector2i, BombInfo] = {}
var _solid_bombs: Dictionary[Vector2i, bool] = {}
var _danger: Dictionary[Vector2i, PackedVector2Array] = {}
# The danger map is kept between updates while its inputs only age: its windows are seconds
# from `_built_age`, and `_shift` is how long ago that was (0 for a fresh map).
var _shift := 0.0
var _built_age := 0.0
var _valid_for := 0.0
var _kept_danger: Dictionary[Vector2i, PackedVector2Array] = {}
var _kept_grid: ArenaGrid = null
var _kept_revision := -1
var _kept_cells: Array[Vector2i] = []
var _kept_ranges := PackedInt32Array()
var _kept_times := PackedFloat64Array()
var _kept_drifts := PackedFloat64Array()
var _kept_dry := PackedByteArray()
var _kept_flames: Dictionary[Vector2i, float] = {}
var _kept_closing: Dictionary[Vector2i, float] = {}
var _kept_mines: Dictionary[Vector2i, int] = {}
var _kept_darts: Dictionary[Vector2i, float] = {}
# The danger map with each enemy blast cut to its sure part, built at `_sure_age`, and the
# cells only the full map burns, with the extra cost of standing there (rolled once per map).
var _sure_danger: Dictionary[Vector2i, PackedVector2Array] = {}
var _sure_age := -INF
var _doubt: Dictionary[Vector2i, float] = {}
var _doubt_plan := false
var _sure_in_use := false
var _cell := Vector2i.ZERO
var _has_ice := false
var _speed_px := 1.0
var _margin := BotProfile.SAFETY_MARGIN
var _mine_cells: Dictionary[Vector2i, bool] = {}
var _mine_zone: Dictionary[Vector2i, bool] = {}
var _mine_ranges: Dictionary[Vector2i, int] = {}
var _enemy_items: Dictionary[int, PowerUp.Kind] = {}
var _enemy_mines: Dictionary[Vector2i, float] = {}
var _items := BotItems.new()
var _air := BotAir.new()


func _init(bot_level := Level.NORMAL) -> void:
	level = bot_level
	_profile = BotProfile.for_level(bot_level)
	reaction_min = _profile.reaction_min
	reaction_max = _profile.reaction_max
	_rng.randomize()
	_roll_think()


func set_seed(value: int) -> void:
	_rng.seed = value
	_roll_think()


func _roll_think() -> void:
	_think_left = _rng.randf_range(_profile.think_min, _profile.think_max)


func goal() -> Goal:
	return _goal


func update(snapshot: Snapshot, delta: float) -> Intent:
	# The helpers hold the brain only during the update (no reference cycle).
	_items.brain = self
	_air.brain = self
	var intent := _update(snapshot, delta)
	_items.brain = null
	_air.brain = null
	return intent


func _update(snapshot: Snapshot, delta: float) -> Intent:
	_snap = snapshot
	_delta = delta
	_drop_cell = NO_CELL
	_margin = _profile.safety_margin
	_cell = ArenaGrid.world_to_cell(snapshot.position)
	_has_ice = snapshot.grid.has_ice()
	_speed_px = maxf(snapshot.speed, MIN_PLAN_SPEED) * ArenaGrid.CELL_SIZE
	_goal_age += delta
	_age += delta
	_think_left -= delta
	_age_timers(delta)
	_item_held = _item_held + delta if snapshot.item == _held_kind and _held_kind != PowerUp.Kind.NONE else 0.0
	_held_kind = snapshot.item
	_perceive(delta)
	_read_mines()
	_items.begin_update()
	_mine_ranges.clear()
	for mine: MineInfo in snapshot.mines:
		_mine_ranges[mine.cell] = mine.flame_range
	_refresh_danger()

	var intent := Intent.new()
	if snapshot.frozen_left > 0.0 or snapshot.sliding or snapshot.confused:
		_windup_face = Vector2i.ZERO
	if snapshot.frozen_left > 0.0:
		_stuck_time = 0.0
		return intent
	if snapshot.sliding:
		# Steering is ignored on a slide: only drop the path cells it carries the bot past.
		_stuck_time = 0.0
		_follow_path(intent)
		return Intent.new()
	_track_progress(delta)
	if _stuck_time > STUCK_TIME or (_still_time > STILL_TIME and not _path.is_empty()):
		if _heading != _cell and _solid_bombs.has(_heading) and not _bombs.has(_heading):
			_blocked_cells[_heading] = BLOCK_TIME
		_drop_goal()
		_think_left = 0.0

	var threatened := _threatened()
	if threatened:
		_windup_face = Vector2i.ZERO
		if _snap.can_push and _try_push(intent):
			return intent
		if not _keeps_escape():
			_plan_escape()
	elif _windup_face != Vector2i.ZERO:
		_items.continue_windup(intent)
		return intent
	elif not _path.is_empty() and not _path_is_safe(_path, _goal == Goal.ESCAPE):
		_drop_goal()
	elif _goal == Goal.POWER_UP and not _snap.power_ups.has(_goal_cell):
		_drop_goal()
	elif (_goal == Goal.HUNT or _goal_follows_enemy) and _goal_age > HUNT_GOAL_TIME:
		_drop_goal()
	elif _goal == Goal.ITEM and _snap.item == PowerUp.Kind.NONE:
		_drop_goal()
	elif _goal != Goal.DODGE and _dodge_wait <= 0.0 and _profile.dodge_items \
			and _items.item_threats().has(_cell):
		if not (_snap.item == PowerUp.Kind.BLOWGUN and _items.try_blowgun(intent)):
			_items.plan_dodge()
	elif _profile.quick_items and _snap.item == PowerUp.Kind.BLOWGUN and _items.line_shot(_cell):
		_items.try_blowgun(intent)
	if intent.use_item:
		return intent
	if not threatened and _goal != Goal.ESCAPE and _goal != Goal.DODGE:
		_air.update(delta)

	_follow_path(intent)
	_hold_for_flames(intent)
	if _path.is_empty() and intent.direction == Vector2i.ZERO:
		_on_goal_reached(intent)
	if not threatened and _path.is_empty() and _goal == Goal.NONE and _think_left <= 0.0 \
			and not intent.drop_bomb and not intent.use_item:
		_think(intent)
		_follow_path(intent)
		_hold_for_flames(intent)
	return intent


func _track_progress(delta: float) -> void:
	if _snap.position.distance_to(_last_position) < 0.5:
		_still_time = 0.0 if _holding else _still_time + delta
	else:
		_still_time = 0.0
		_last_position = _snap.position
	if _path.is_empty() or _heading == NO_CELL:
		_progress_cell = NO_CELL
		_stuck_time = 0.0
		return
	var gap := _snap.position.distance_to(ArenaGrid.cell_to_world(_heading))
	if _heading != _progress_cell or gap < _progress_best - 0.5:
		_progress_cell = _heading
		_progress_best = gap
		_stuck_time = 0.0
	else:
		_stuck_time += delta


func _age_timers(delta: float) -> void:
	for timers: Dictionary[Vector2i, float] in [_bad_spots, _blocked_cells]:
		for cell: Vector2i in timers.keys():
			timers[cell] -= delta
			if timers[cell] <= 0.0:
				timers.erase(cell)
	_pending_time -= delta
	if _pending_time <= 0.0:
		_pending_cell = NO_CELL
	_item_wait -= delta
	_dodge_wait -= delta
	_escape_hold -= delta


func _perceive(delta: float) -> void:
	_bombs.clear()
	_solid_bombs.clear()
	var alive_ids: Dictionary[int, bool] = {}
	for bomb: BombInfo in _snap.bombs:
		alive_ids[bomb.id] = true
		_solid_bombs[bomb.cell] = true
		if not _noticed.has(bomb.id):
			var delay := 0.0
			if bomb.owner_id != _snap.me_id:
				delay = _rng.randf_range(reaction_min, reaction_max)
				var late_chance := minf(_profile.late_chance + _profile.late_growth * _age,
						_profile.late_max_chance)
				if mistakes and _rng.randf() < late_chance:
					delay = _rng.randf_range(_profile.late_min, _profile.late_max)
			else:
				_pending_cell = NO_CELL
			_noticed[bomb.id] = delay
			if mistakes:
				_roll_misread(bomb)
		else:
			_noticed[bomb.id] -= delta
		if _noticed[bomb.id] <= 0.0:
			_bombs[bomb.cell] = _as_seen(bomb)
		if bomb.cell == _pending_cell:
			_pending_cell = NO_CELL
	for id: int in _noticed.keys():
		if not alive_ids.has(id):
			_noticed.erase(id)
			_misread.erase(id)
	if _pending_cell != NO_CELL and not _bombs.has(_pending_cell):
		var pending := BombInfo.new()
		pending.cell = _pending_cell
		pending.flame_range = _pending_range
		pending.time_left = Tuning.BOMB_FUSE - (PENDING_BOMB_TIME - _pending_time)
		pending.owner_id = _snap.me_id
		_bombs[_pending_cell] = pending
		_solid_bombs[_pending_cell] = true
	_perceive_keeper(delta)
	_perceive_enemy_mines(delta)
	_perceive_pineapples(delta)


func _perceive_pineapples(delta: float) -> void:
	_seen_pineapples.clear()
	var alive_ids: Dictionary[int, bool] = {}
	for pineapple: BombInfo in _snap.pineapples:
		if pineapple.id == 0 or pineapple.owner_id == _snap.me_id:
			_seen_pineapples.append(pineapple)
			continue
		alive_ids[pineapple.id] = true
		if _pineapple_noticed.has(pineapple.id):
			_pineapple_noticed[pineapple.id] -= delta
		else:
			_pineapple_noticed[pineapple.id] = _profile.pineapple_reaction
		if _pineapple_noticed[pineapple.id] <= 0.0:
			_seen_pineapples.append(pineapple)
	for id: int in _pineapple_noticed.keys():
		if not alive_ids.has(id):
			_pineapple_noticed.erase(id)


func _perceive_enemy_mines(delta: float) -> void:
	for cell: Vector2i in _enemy_mines.keys():
		_enemy_mines[cell] -= delta
		if _enemy_mines[cell] <= 0.0 or _snap.flames.has(cell):
			_enemy_mines.erase(cell)
	for enemy: EnemyInfo in _snap.enemy_details:
		var held: PowerUp.Kind = _enemy_items.get(enemy.id, PowerUp.Kind.NONE)
		_enemy_items[enemy.id] = enemy.item
		# The one use empties the hand; a mine swapped for a picked-up item was not buried.
		if held != PowerUp.Kind.MINE or enemy.item != PowerUp.Kind.NONE:
			continue
		var cells := _snap.position.distance_to(enemy.position) / ArenaGrid.CELL_SIZE
		var fade := clampf((_profile.mine_notice_far - cells) / (_profile.mine_notice_far - _profile.mine_notice_near), 0.0, 1.0)
		if _rng.randf() < _profile.mine_notice_chance * fade:
			_enemy_mines[ArenaGrid.world_to_cell(enemy.position)] = \
					_rng.randf_range(_profile.mine_memory_min, _profile.mine_memory_max)


func _perceive_keeper(delta: float) -> void:
	if _snap.keeper_post != _keeper_coming:
		_keeper_coming = _snap.keeper_post
		_keeper_notice = _rng.randf_range(_profile.keeper_reaction_min, _profile.keeper_reaction_max)
	else:
		_keeper_notice -= delta
	if _keeper_coming == Keeper.NO_POST or _keeper_notice <= 0.0:
		_keeper_seen = _keeper_coming
	_keeper_darts.clear()
	if _keeper_seen == Keeper.NO_POST:
		return
	for cell: Vector2i in Keeper.lane(_snap.grid, _keeper_seen, _solid_bombs):
		var arrival := _snap.keeper_time_left + Keeper.dart_arrival(_keeper_seen, cell)
		if arrival >= 0.0:
			_keeper_darts[cell] = arrival


func _roll_misread(bomb: BombInfo) -> void:
	var misread := Misread.new()
	var mine := bomb.owner_id == _snap.me_id
	if mine:
		misread.fuse_error = _rng.randf_range(0.0, _profile.own_fuse_error_max)
	else:
		misread.fuse_error = _rng.randf_range(_profile.fuse_error_min, _profile.fuse_error_max)
		if bomb.flame_range > 1:
			misread.range_up = _profile.doubt_above
			misread.range_down = mini(_profile.doubt_below, bomb.flame_range - 1)
	misread.seen.chains = _rng.randf() >= _profile.chain_blind_chance
	if misread.fuse_error != 0.0 or misread.range_up + misread.range_down > 0 or not misread.seen.chains:
		_misread[bomb.id] = misread


func _as_seen(bomb: BombInfo) -> BombInfo:
	var misread: Misread = _misread.get(bomb.id)
	if misread == null:
		return bomb
	var seen := misread.seen
	seen.id = bomb.id
	seen.cell = bomb.cell
	seen.flame_range = bomb.flame_range + misread.range_up
	seen.time_left = maxf(bomb.time_left + misread.fuse_error, 0.0)
	seen.owner_id = bomb.owner_id
	seen.drift_left = bomb.drift_left
	return seen


## `_bombs` with each enemy blast cut to the part the bot is sure of.
func _sure_bombs() -> Dictionary[Vector2i, BombInfo]:
	var sure := _bombs
	for cell: Vector2i in _bombs:
		var bomb := _bombs[cell]
		var misread: Misread = _misread.get(bomb.id)
		if misread == null or misread.range_up + misread.range_down == 0:
			continue
		if sure == _bombs:
			sure = _bombs.duplicate()
		var narrow := BombInfo.new()
		narrow.id = bomb.id
		narrow.cell = bomb.cell
		narrow.flame_range = bomb.flame_range - misread.range_up - misread.range_down
		narrow.time_left = bomb.time_left
		narrow.owner_id = bomb.owner_id
		narrow.drift_left = bomb.drift_left
		narrow.chains = bomb.chains
		sure[cell] = narrow
	return sure


## Swaps in the sure danger map; false (and no swap) when no blast is in doubt.
func _use_sure_danger() -> bool:
	if _sure_age < _built_age:
		var sure := _sure_bombs()
		if sure == _bombs:
			return false
		_sure_age = _age
		_sure_danger = danger_map(_snap.grid, _with_pineapples(sure), _snap.flames, _mine_ranges,
				_snap.closing, _keeper_darts)
		_doubt.clear()
		for cell: Vector2i in _kept_danger:
			if not _sure_danger.has(cell):
				_doubt[cell] = _profile.doubt_cost * _rng.randf_range(0.0, 2.0)
	if _doubt.is_empty():
		return false
	_danger = _sure_danger
	_shift = _age - _sure_age
	_sure_in_use = true
	return true


func _use_full_danger() -> void:
	_danger = _kept_danger
	_shift = _age - _built_age
	_sure_in_use = false


func _with_pineapples(bombs: Dictionary[Vector2i, BombInfo],
		extra: BombInfo = null) -> Dictionary[Vector2i, BombInfo]:
	if _seen_pineapples.is_empty() and extra == null:
		return bombs
	var result := bombs.duplicate()
	var flying: Array[BombInfo] = _seen_pineapples.duplicate()
	if extra != null:
		flying.append(extra)
	for pineapple: BombInfo in flying:
		var old: BombInfo = result.get(pineapple.cell)
		var merged := BotDanger.pineapple_info(pineapple.cell, pineapple.flame_range, pineapple.time_left)
		if old == null:
			result[pineapple.cell] = merged
		elif pineapple.time_left < old.time_left:
			merged.flame_range = maxi(merged.flame_range, old.flame_range)
			result[pineapple.cell] = merged
		elif pineapple.flame_range > old.flame_range:
			# Never write to the shared BombInfo.
			var wider := BombInfo.new()
			wider.id = old.id
			wider.cell = old.cell
			wider.flame_range = pineapple.flame_range
			wider.time_left = old.time_left
			wider.owner_id = old.owner_id
			wider.drift_left = old.drift_left
			wider.chains = old.chains
			result[pineapple.cell] = wider
	return result


func _refresh_danger() -> void:
	var bombs := _with_pineapples(_bombs)
	_shift = _age - _built_age
	if _shift < _valid_for and _kept_matches(bombs):
		_danger = _kept_danger
		return
	_shift = 0.0
	_built_age = _age
	_sure_age = -INF
	_kept_danger = danger_map(_snap.grid, bombs, _snap.flames, _mine_ranges, _snap.closing, _keeper_darts)
	_escape_hold = 0.0
	_danger = _kept_danger
	_keep_inputs(bombs)


func _keep_inputs(bombs: Dictionary[Vector2i, BombInfo]) -> void:
	_kept_grid = _snap.grid
	_kept_revision = _snap.grid.revision
	_kept_cells.clear()
	_kept_ranges.clear()
	_kept_times.clear()
	_kept_drifts.clear()
	_kept_dry.clear()
	for cell: Vector2i in bombs:
		var bomb := bombs[cell]
		_kept_cells.append(cell)
		_kept_ranges.append(bomb.flame_range)
		_kept_times.append(bomb.time_left)
		_kept_drifts.append(bomb.drift_left)
		_kept_dry.append(0 if _snap.grid.is_water(cell) else 1)
	_kept_flames = _snap.flames.duplicate()
	_kept_closing = _snap.closing.duplicate()
	_kept_mines = _mine_ranges.duplicate()
	_kept_darts = _keeper_darts.duplicate()
	# A closing cell comes into view at some time: rebuild by then. (A bomb or flame that
	# ends is gone from the snapshot, which the comparison notices.)
	_valid_for = INF
	for cell: Vector2i in _kept_closing:
		if _kept_closing[cell] > BotDanger.CLOSING_HORIZON:
			_valid_for = minf(_valid_for, _kept_closing[cell] - BotDanger.CLOSING_HORIZON)


func _kept_matches(bombs: Dictionary[Vector2i, BombInfo]) -> bool:
	if bombs.size() != _kept_cells.size() or _snap.flames.size() != _kept_flames.size() \
			or _snap.closing.size() != _kept_closing.size() or _mine_ranges != _kept_mines \
			or _keeper_darts.size() != _kept_darts.size() \
			or _snap.grid != _kept_grid or _snap.grid.revision != _kept_revision:
		return false
	var index := 0
	for cell: Vector2i in bombs:
		var bomb := bombs[cell]
		if cell != _kept_cells[index] or bomb.flame_range != _kept_ranges[index] \
				or absf(bomb.time_left - (_kept_times[index] - _shift)) > KEEP_EPSILON:
			return false
		var drift := _kept_drifts[index]
		var resting := drift <= 0.0 and bomb.drift_left <= 0.0 and _kept_dry[index] == 1
		if not resting and absf(bomb.drift_left - (drift - _shift)) > KEEP_EPSILON:
			return false
		index += 1
	for cell: Vector2i in _kept_flames:
		if absf(_snap.flames.get(cell, -INF) - (_kept_flames[cell] - _shift)) > KEEP_EPSILON:
			return false
	for cell: Vector2i in _kept_closing:
		if absf(_snap.closing.get(cell, -INF) - (_kept_closing[cell] - _shift)) > KEEP_EPSILON:
			return false
	for cell: Vector2i in _kept_darts:
		if absf(_keeper_darts.get(cell, -INF) - (_kept_darts[cell] - _shift)) > KEEP_EPSILON:
			return false
	return true


static func danger_map(grid: ArenaGrid, bombs: Dictionary[Vector2i, BombInfo],
		flames: Dictionary[Vector2i, float],
		mines: Dictionary[Vector2i, int] = {},
		closing: Dictionary[Vector2i, float] = {},
		darts: Dictionary[Vector2i, float] = {}) -> Dictionary[Vector2i, PackedVector2Array]:
	return BotDanger.danger_map(grid, bombs, flames, mines, closing, darts)

func _burn_start(cell: Vector2i) -> float:
	var first := INF
	for window: Vector2 in _danger.get(cell, _no_windows):
		first = minf(first, maxf(window.x - _shift, 0.0))
	return first


func _burning_now(cell: Vector2i) -> bool:
	for window: Vector2 in _danger.get(cell, _no_windows):
		if window.x - _shift <= 0.0 and window.y - _shift > 0.0:
			return true
	return false


## How long to wait before entering `cell` so that no flame burns it while the bot crosses it.
func _entry_wait(cell: Vector2i, enter: float, cross: float) -> float:
	var windows: PackedVector2Array = _danger.get(cell, _no_windows)
	var time := enter
	var moved := true
	while moved:
		moved = false
		for window: Vector2 in windows:
			var start := window.x - _shift
			var end := window.y - _shift
			if time + cross > start - _margin and time < end + _margin:
				if end == INF:
					return INF
				time = end + _margin
				moved = true
	if time - enter > MAX_WAIT:
		return INF
	return time - enter


func _in_danger(cell: Vector2i) -> bool:
	return _danger.has(cell)


func _threatened() -> bool:
	return _in_danger(_cell) or not _can_stay(_cell, 0.0)


func _cross_time(cell: Vector2i, direction: Vector2i) -> float:
	var speed := maxf(_snap.speed, MIN_PLAN_SPEED)
	var flow := _snap.grid.flow(cell)
	var upstream := maxf(speed - Conveyor.SPEED, MIN_UPSTREAM_SPEED)
	if _has_ice and _snap.grid.is_ice(cell):
		return 1.0 / Ice.SPEED
	if flow == Vector2i.ZERO:
		return 1.0 / speed
	if flow == direction:
		return 1.0 / (speed + Conveyor.SPEED)
	if flow == -direction:
		return 1.0 / upstream
	# Across: the current pushes the bot off its lane; it walks back upstream.
	return 1.0 / (speed - Conveyor.side_push(speed))


func _step_time(cell: Vector2i, direction: Vector2i) -> float:
	return 0.5 * (_cross_time(cell, direction) + _cross_time(cell + direction, direction))


func _start_time(cell: Vector2i) -> float:
	var offset := ArenaGrid.cell_to_world(cell) - _snap.position
	var cells := (absf(offset.x) + absf(offset.y)) / ArenaGrid.CELL_SIZE
	if cell == _cell:
		return cells / maxf(_snap.speed, MIN_PLAN_SPEED)
	return cells * _step_time(_cell, cell - _cell)


func _path_is_safe(path: Array[Vector2i], escaping: bool) -> bool:
	if path.is_empty():
		return _can_stay(_cell, 0.0)
	var cells: Array[Vector2i] = path.duplicate()
	if cells[0] != _cell:
		cells.push_front(_cell)
	var enter := 0.0
	var arrive := 0.0
	for index: int in cells.size():
		var cell := cells[index]
		var sliding := false
		if index > 0:
			var came := cell - cells[index - 1]
			if _is_blocked(cell):
				return false
			sliding = not _stops_on(cell, came)
			if sliding and (index == cells.size() - 1 or cells[index + 1] - cell != came):
				return false
		if index == cells.size() - 1:
			return _can_stay(cell, enter)
		var direction := cells[index + 1] - cell
		if absi(direction.x) + absi(direction.y) != 1:
			return false
		var step := _step_time(cell, direction)
		var next_arrive := _start_time(cells[1]) if index == 0 else arrive + step
		var leave := maxf(next_arrive - 0.5 * step, 0.0)
		var wait := _entry_wait(cells[index + 1], leave, _cross_time(cells[index + 1], direction))
		if wait == INF or (wait > 0.0 and (sliding or not _can_hold(cell))):
			return false
		leave += wait
		next_arrive += wait
		if not _cell_ok(cell, enter, leave, escaping):
			return false
		enter = leave
		arrive = next_arrive
	return true


func _lead_time(cell: Vector2i) -> float:
	var offset := ArenaGrid.cell_to_world(cell) - _snap.position
	return (absf(offset.x) + absf(offset.y)) / _speed_px


func _cell_ok(cell: Vector2i, enter: float, leave: float, escaping: bool) -> bool:
	var windows: PackedVector2Array = _danger.get(cell, _no_windows)
	for window: Vector2 in windows:
		var start := maxf(window.x - _shift, 0.0)
		if enter >= window.y - _shift + _margin:
			continue
		var crossable := escaping or start >= _closing_time(cell) - 0.001
		if not crossable or leave == INF or leave > start - _margin:
			return false
	return true


# A confused bot is slower than the river: it cannot stay in place on water.
func _can_hold(cell: Vector2i) -> bool:
	return _snap.speed >= Conveyor.SPEED or _snap.grid.flow(cell) == Vector2i.ZERO


func _can_stay(cell: Vector2i, enter: float) -> bool:
	var current := cell
	var time := enter
	for drift: int in DRIFT_HORIZON:
		var flow := _snap.grid.flow(current)
		if flow == Vector2i.ZERO or _is_blocked(current + flow):
			return _cell_ok(current, time, INF, false)
		var leave := time + 1.0 / Conveyor.SPEED
		if not _cell_ok(current, time, leave, true):
			return false
		current += flow
		time = leave
	return true


func _is_blocked(cell: Vector2i) -> bool:
	return _snap.grid.is_solid(cell) or _bombs.has(cell) or _mine_cells.has(cell) \
			or _blocked_cells.has(cell) or _snap.no_go.has(cell)


## Christmas: a step onto or off the ice slides on until a wall, a bomb or the ice's end.
## A mine does not stop the slide: the bot slides onto it.
func _stops_on(cell: Vector2i, direction: Vector2i) -> bool:
	if not _has_ice or not _snap.grid.is_ice(cell):
		return true
	var ahead := cell + direction
	return _snap.grid.is_solid(ahead) or _bombs.has(ahead) or _blocked_cells.has(ahead)


func _search(escaping: bool) -> Reach:
	var reach := Reach.new()
	reach.parents[_cell] = _cell
	reach.depths[_cell] = 0
	reach.enters[_cell] = 0.0
	var arrive: Dictionary[Vector2i, float] = {_cell: _start_time(_cell)}
	var done: Dictionary[Vector2i, bool] = {}
	var open: Array[Vector2i] = [_cell]
	while not open.is_empty():
		var pick := 0
		for index: int in open.size():
			if arrive[open[index]] < arrive[open[pick]]:
				pick = index
		var current := open[pick]
		open.remove_at(pick)
		if done.has(current):
			continue
		done[current] = true
		for direction: Vector2i in DIRECTIONS:
			# A step, or a whole slide: the bot cannot stop or wait mid-slide.
			var from := current
			var next := current + direction
			if done.has(next) and _stops_on(next, direction):
				continue
			var enter := reach.enters[current]
			var time := arrive[current]
			var cells := 0
			var ok := true
			while true:
				if _is_blocked(next):
					ok = false
					break
				var step := _step_time(from, direction)
				time = _start_time(next) if cells == 0 and current == _cell else time + step
				var leave := maxf(time - 0.5 * step, 0.0)
				var wait := _entry_wait(next, leave, _cross_time(next, direction))
				if wait == INF or (wait > 0.0 and (from != current or not _can_hold(from))) \
						or not _cell_ok(from, enter, leave + wait, escaping):
					ok = false
					break
				time += wait
				enter = leave + wait
				cells += 1
				if _stops_on(next, direction):
					break
				from = next
				next += direction
			if not ok or done.has(next) or (arrive.has(next) and arrive[next] <= time):
				continue
			arrive[next] = time
			reach.parents[next] = current
			reach.depths[next] = reach.depths[current] + cells
			reach.enters[next] = enter
			open.append(next)
	return reach


static func _path_to(parents: Dictionary[Vector2i, Vector2i], target: Vector2i) -> Array[Vector2i]:
	var path: Array[Vector2i] = [target]
	while parents[path[0]] != path[0]:
		var parent := parents[path[0]]
		var step := (path[0] - parent).sign()
		while path[0] - step != parent:
			path.push_front(path[0] - step)
		path.push_front(parent)
	return path


func _drop_goal() -> void:
	_doubt_plan = false
	_goal = Goal.NONE
	_goal_cell = NO_CELL
	_goal_follows_enemy = false
	_path.clear()
	_stuck_time = 0.0
	_still_time = 0.0
	_progress_cell = NO_CELL
	_correcting = Vector2i.ZERO


func _set_goal(kind: Goal, path: Array[Vector2i]) -> void:
	_doubt_plan = false
	_goal = kind
	_goal_cell = path.back()
	_goal_age = 0.0
	_goal_follows_enemy = false
	_path = path


func _plan_escape() -> void:
	_escape_margin = _margin
	var reach := _search(true)
	var best := _best_stay(reach)
	if best == NO_CELL:
		# A plan made with the margin can lose it on the way: keep it without.
		_margin = 0.0
		reach = _search(true)
		best = _best_stay(reach)
		_margin = _profile.safety_margin
		_escape_margin = 0.0
	var doubting := false
	if best == NO_CELL and _use_sure_danger():
		reach = _search(true)
		best = _best_stay(reach)
		doubting = best != NO_CELL
		if not doubting:
			_use_full_danger()
	if best != NO_CELL and mistakes and _rng.randf() < _profile.bad_escape_chance:
		best = _near_stay(reach, best)
	var parents := reach.parents
	_escape_hopeless = best == NO_CELL
	_escape_hold = _rng.randf_range(_profile.think_min, _profile.think_max)
	if best == NO_CELL:
		parents = _search_free(true)
		for cell: Vector2i in parents:
			var start := _burn_start(cell)
			var best_start := _burn_start(best) if best != NO_CELL else -INF
			if best == NO_CELL or start > best_start:
				best = cell
	_set_goal(Goal.ESCAPE, _path_to(parents, best))
	if doubting:
		_use_full_danger()
		_doubt_plan = true


## A safe plan is kept while it stays safe; a hopeless one, or the spot it reached, until the
## next re-plan (sooner when the danger changes).
func _keeps_escape() -> bool:
	if _goal == Goal.ESCAPE and not _escape_hopeless:
		return _escape_still_safe()
	return _escape_hold > 0.0 and (_goal == Goal.ESCAPE or _goal == Goal.NONE)


## A plan is judged with the margin it was made with; one that had to stand in doubtful
## flames, by the sure map.
func _escape_still_safe() -> bool:
	_margin = _escape_margin
	var safe := _path_is_safe(_path, true)
	if not safe and _doubt_plan and _use_sure_danger():
		safe = _path_is_safe(_path, true)
		_use_full_danger()
	_margin = _profile.safety_margin
	return safe


func _best_stay(reach: Reach) -> Vector2i:
	var best := NO_CELL
	var best_cost := INF
	for cell: Vector2i in reach.parents:
		if not _can_stay(cell, reach.enters[cell]):
			continue
		var cost := reach.enters[cell]
		if _snap.grid.is_water(cell):
			cost += _profile.water_penalty
		if _mine_zone.has(cell):
			cost += MINE_ZONE_PENALTY
		cost += maxf(CLOSING_SOON - _closing_time(cell), 0.0)
		if _sure_in_use:
			cost += _doubt.get(cell, 0.0)
		if cost < best_cost:
			best = cell
			best_cost = cost
	return best


func _near_stay(reach: Reach, best: Vector2i) -> Vector2i:
	var latest := reach.enters[best] + BAD_ESCAPE_SLACK
	var cells: Array[Vector2i] = []
	for cell: Vector2i in reach.parents:
		if reach.enters[cell] <= latest and _can_stay(cell, reach.enters[cell]):
			cells.append(cell)
	return cells[_rng.randi_range(0, cells.size() - 1)] if not cells.is_empty() else best


func _search_free(avoid_flames := false) -> Dictionary[Vector2i, Vector2i]:
	var parents: Dictionary[Vector2i, Vector2i] = {_cell: _cell}
	var queue: Array[Vector2i] = [_cell]
	var head := 0
	while head < queue.size():
		var current := queue[head]
		head += 1
		for direction: Vector2i in DIRECTIONS:
			var next := current + direction
			while not _is_blocked(next) and not (avoid_flames and _burning_now(next)):
				if _stops_on(next, direction):
					if not parents.has(next):
						parents[next] = current
						queue.append(next)
					break
				next += direction
	return parents


func _think(intent: Intent) -> void:
	_roll_think()
	if _air.top_up():
		return
	if _snap.can_push and _try_push(intent):
		return
	if _snap.item != PowerUp.Kind.NONE and not _items.item_ready():
		_think_left = _profile.item_delay - _item_held
		return
	if not _snap.confused and _items.use_item_now(intent):
		return
	if _can_bomb() and _enemy_in_line(_cell):
		var chance := maxf(_profile.hunt_bomb_chance, _hunt_chance())
		if _try_drop(intent, true) or (_rng.randf() < chance and _try_drop(intent)):
			return
	var reach := _search(false)
	var depths := reach.depths
	var reachable: Array[Vector2i] = []
	for cell: Vector2i in reach.parents:
		if _can_stay(cell, reach.enters[cell]):
			reachable.append(cell)
	if _snap.hurry and _take_shelter(intent, reachable, reach):
		return

	var power_up_reach := 1 if _snap.confused else _profile.power_up_reach
	var best := NO_CELL
	for cell: Vector2i in reachable:
		if _snap.power_ups.has(cell) and depths[cell] <= power_up_reach:
			if best == NO_CELL or depths[cell] < depths[best]:
				best = cell
	if best != NO_CELL:
		_set_goal(Goal.POWER_UP, _path_to(reach.parents, best))
		return
	if _snap.confused:
		return
	if _mine_zone.has(_cell) and _items.leave_mine_zone(reachable, reach):
		return
	if _snap.item != PowerUp.Kind.NONE:
		_items.think_item(intent, reachable, reach)
		return
	if not _can_bomb():
		_wander(reachable, reach)
		return

	var hunt := _hunt_spot(reachable, depths)
	if hunt != NO_CELL and depths[hunt] <= _profile.hunt_reach and _rng.randf() < _hunt_chance():
		_set_goal(Goal.HUNT, _path_to(reach.parents, hunt))
		return

	# A spot where a bomb breaks bricks or shakes a banana tree (not on water: the
	# bomb would drift away).
	var best_score := -INF
	for cell: Vector2i in reachable:
		if depths[cell] > BRICK_REACH or _bad_spots.has(cell) or _bombs.has(cell) \
				or _snap.grid.is_water(cell) or _air.is_vent(cell):
			continue
		var value := _spot_value(cell)
		if value <= 0.0:
			continue
		var score := value - depths[cell] * 0.7 + _rng.randf_range(0.0, 1.5) + _air.dig_bias(cell)
		if _mine_zone.has(cell):
			score -= BRICK_VALUE
		if score > best_score:
			best_score = score
			best = cell
	if best != NO_CELL:
		_set_goal(Goal.BRICK, _path_to(reach.parents, best))
		return

	if hunt != NO_CELL:
		_set_goal(Goal.HUNT, _path_to(reach.parents, hunt))
		return
	_wander(reachable, reach)


func _take_shelter(intent: Intent, reachable: Array[Vector2i], reach: Reach) -> bool:
	var best := NO_CELL
	for cell: Vector2i in reachable:
		if best == NO_CELL or _closing_time(cell) > _closing_time(best) \
				or (_closing_time(cell) == _closing_time(best) and reach.depths[cell] < reach.depths[best]):
			best = cell
	if best == NO_CELL:
		return false
	var latest := -INF
	for cell: Vector2i in _snap.closing:
		latest = maxf(latest, _snap.closing[cell])
	if _closing_time(best) < latest - CUT_OFF_TIME and not _snap.confused:
		# Cut off: an item in hand keeps the bomb button busy, so use it up first.
		if _snap.item != PowerUp.Kind.NONE and _items.dump_item(intent):
			return true
		var dig := _dig_spot(reachable, reach.depths) if _can_bomb() else NO_CELL
		if dig != NO_CELL:
			_set_goal(Goal.BRICK, _path_to(reach.parents, dig))
			return true
	var floor_time := _closing_time(best) - SHELTER_SLACK
	if _closing_time(_cell) < floor_time:
		_set_goal(Goal.WANDER, _path_to(reach.parents, best))
		return true
	for index: int in range(reachable.size() - 1, -1, -1):
		if _closing_time(reachable[index]) < floor_time:
			reachable.remove_at(index)
	return false


func _dig_spot(reachable: Array[Vector2i], depths: Dictionary[Vector2i, int]) -> Vector2i:
	var best := NO_CELL
	var best_gain := 0.0
	for cell: Vector2i in reachable:
		if _bombs.has(cell) or _bad_spots.has(cell) or _snap.grid.is_water(cell):
			continue
		for direction: Vector2i in DIRECTIONS:
			for step: int in range(1, _snap.flame_range + 1):
				var target := cell + direction * step
				var kind := _snap.grid.get_cell(target)
				if kind == ArenaGrid.Cell.BRICK:
					var gain := _closing_time(target) - _closing_time(cell) - depths[cell] * Tuning.CLOSE_INTERVAL
					if gain > best_gain:
						best = cell
						best_gain = gain
				if not ArenaGrid.lets_flame_through(kind):
					break
	return best


func _closing_time(cell: Vector2i) -> float:
	return _snap.closing.get(cell, INF)


func _can_bomb() -> bool:
	return _snap.bombs_left > 0 and _snap.item == PowerUp.Kind.NONE and not _snap.confused


func _hunt_chance() -> float:
	return minf(_profile.hunt_chance + _profile.hunt_growth * _age, _profile.hunt_max)


func _hunt_spot(reachable: Array[Vector2i], depths: Dictionary[Vector2i, int]) -> Vector2i:
	var best := NO_CELL
	for cell: Vector2i in reachable:
		if cell == _cell or _bad_spots.has(cell) or _snap.grid.is_water(cell) \
				or not _enemy_in_line(cell):
			continue
		if best == NO_CELL or depths[cell] < depths[best]:
			best = cell
	return best


func _wander(reachable: Array[Vector2i], reach: Reach) -> void:
	var options: Array[Vector2i] = []
	var dry: Array[Vector2i] = []
	for cell: Vector2i in reachable:
		if reach.depths[cell] >= 1 and reach.depths[cell] <= 3:
			options.append(cell)
			if not _snap.grid.is_water(cell):
				dry.append(cell)
	if not dry.is_empty():
		options = dry
	var outside: Array[Vector2i] = []
	for cell: Vector2i in options:
		if not _mine_zone.has(cell):
			outside.append(cell)
	if not outside.is_empty():
		options = outside
	if options.is_empty():
		return
	_set_goal(Goal.WANDER, _path_to(reach.parents, options[_rng.randi_range(0, options.size() - 1)]))


func _on_goal_reached(intent: Intent) -> void:
	var kind := _goal
	if kind == Goal.NONE or (kind == Goal.AIR and _air.keeps_breathing()):
		return
	_drop_goal()
	_think_left = _rng.randf_range(_profile.think_min, _profile.think_max)
	if kind == Goal.BRICK and _spot_value(_cell) > 0.0 and _can_bomb():
		if not _try_drop(intent):
			_bad_spots[_cell] = BAD_SPOT_TIME
	elif kind == Goal.HUNT and _can_bomb() and _enemy_in_line(_cell):
		if not _try_drop(intent, true) and not _try_drop(intent):
			_bad_spots[_cell] = BAD_SPOT_TIME
	elif kind == Goal.ITEM and not _items.use_item_at_spot(intent) and _items.item_ready():
		_bad_spots[_cell] = BAD_SPOT_TIME


func _try_drop(intent: Intent, only_trap := false) -> bool:
	if _bombs.has(_cell) or not _can_bomb() or _in_danger(_cell) or _air.is_vent(_cell):
		return false
	var mine := BombInfo.new()
	mine.cell = _cell
	mine.flame_range = _snap.flame_range
	mine.time_left = Tuning.BOMB_FUSE
	mine.owner_id = _snap.me_id
	mine.drift_left = 0.0
	var saved := _danger
	var saved_shift := _shift
	if _drop_cell != _cell:
		var with_mine: Dictionary[Vector2i, BombInfo] = _bombs.duplicate()
		with_mine[_cell] = mine
		_drop_danger = danger_map(_snap.grid, _with_pineapples(with_mine), _snap.flames,
				_mine_ranges, _snap.closing, _keeper_darts)
		_drop_cell = _cell
	_danger = _drop_danger
	_shift = 0.0
	var had_solid := _solid_bombs.has(_cell)
	_solid_bombs[_cell] = true
	var reach := _search(true)
	var best := _best_stay(reach)
	var margin := _margin
	if best == NO_CELL and _rng.randf() < _profile.risky_bomb_chance:
		margin = 0.0
		_margin = margin
		reach = _search(true)
		best = _best_stay(reach)
		_margin = _profile.safety_margin
	var dropped := best != NO_CELL and _air.allows_bomb(reach)
	if dropped and only_trap:
		_bombs[_cell] = mine
		dropped = _traps_enemy()
		_bombs.erase(_cell)
	if not dropped:
		_danger = saved
		_shift = saved_shift
		if not had_solid:
			_solid_bombs.erase(_cell)
		return false
	intent.drop_bomb = true
	_pending_cell = _cell
	_pending_range = _snap.flame_range
	_pending_time = PENDING_BOMB_TIME
	_bombs[_cell] = mine
	_set_goal(Goal.ESCAPE, _path_to(reach.parents, best))
	_escape_margin = margin
	_escape_hopeless = false
	return true


func _traps_enemy() -> bool:
	for position: Vector2 in _snap.enemies:
		if not _has_escape_from(ArenaGrid.world_to_cell(position)):
			return true
	return false


func _has_escape_from(start: Vector2i) -> bool:
	var arrive: Dictionary[Vector2i, float] = {start: 0.0}
	var enters: Dictionary[Vector2i, float] = {start: 0.0}
	var queue: Array[Vector2i] = [start]
	var head := 0
	while head < queue.size():
		var current := queue[head]
		head += 1
		if _can_stay(current, enters[current]):
			return true
		for direction: Vector2i in DIRECTIONS:
			var next := current + direction
			if arrive.has(next) or _is_blocked(next):
				continue
			var step := _step_time(current, direction)
			var leave := arrive[current] + 0.5 * step
			if not _cell_ok(current, enters[current], leave, true):
				continue
			arrive[next] = arrive[current] + step
			enters[next] = leave
			queue.append(next)
	return false


func _try_push(intent: Intent) -> bool:
	if _lead_time(_cell) * _speed_px > ARRIVE:
		return false
	var enemy_cells: Array[Vector2i] = []
	for position: Vector2 in _snap.enemies:
		enemy_cells.append(ArenaGrid.world_to_cell(position))
	for cell: Vector2i in _push_rolled.keys():
		if not _bombs.has(cell):
			_push_rolled.erase(cell)
	for direction: Vector2i in DIRECTIONS:
		var bomb_cell := _cell + direction
		if not _bombs.has(bomb_cell):
			continue
		for step: int in range(2, PUSH_REACH + 2):
			var target := _cell + direction * step
			if _is_blocked(target):
				break
			if enemy_cells.has(target):
				if _push_rolled.has(bomb_cell):
					return false
				_push_rolled[bomb_cell] = true
				if _rng.randf() < _profile.push_chance:
					intent.push_direction = direction
					return true
				return false
	return false


func _spot_value(cell: Vector2i) -> float:
	var value := 0.0
	for direction: Vector2i in DIRECTIONS:
		for step: int in range(1, _snap.flame_range + 1):
			var kind := _snap.grid.get_cell(cell + direction * step)
			if kind == ArenaGrid.Cell.BRICK:
				value += BRICK_VALUE
			elif kind == ArenaGrid.Cell.TREE:
				value += _profile.tree_value
			if not ArenaGrid.lets_flame_through(kind):
				break
	return value


func _enemy_in_line(cell: Vector2i) -> bool:
	var enemy_cells: Array[Vector2i] = []
	for position: Vector2 in _snap.enemies:
		enemy_cells.append(ArenaGrid.world_to_cell(position))
	if enemy_cells.has(cell):
		return true
	for direction: Vector2i in DIRECTIONS:
		for step: int in range(1, _snap.flame_range + 1):
			var target := cell + direction * step
			if not ArenaGrid.lets_flame_through(_snap.grid.get_cell(target)):
				break
			if enemy_cells.has(target):
				return true
	return false


func _read_mines() -> void:
	_mine_cells.clear()
	_mine_zone.clear()
	for cell: Vector2i in _enemy_mines:
		_mine_cells[cell] = true
	if _snap.mines.is_empty():
		return
	var ranges: Dictionary[Vector2i, int] = {}
	var cells: Array[Vector2i] = []
	for mine: MineInfo in _snap.mines:
		ranges[mine.cell] = mine.flame_range
		cells.append(mine.cell)
		if mine.cell != _cell or mine.armed:
			_mine_cells[mine.cell] = true
	for cell: Vector2i in Explosion.compute(_snap.grid, ranges, cells, [], false).links:
		_mine_zone[cell] = true


func _follow_path(intent: Intent) -> void:
	intent.direction = Vector2i.ZERO
	intent.max_distance = 0.0
	_heading = NO_CELL
	var flow := _snap.grid.flow(_cell)
	var drift := Vector2(flow) * Conveyor.SPEED_PIXELS * _delta
	var arrive := ARRIVE + 2.0 * drift.length()
	# On water the current pushes the bot off its lane every frame: some offset along
	# the flow is accepted, so it does not turn back and forth.
	var tolerance := Vector2(arrive, arrive)
	if flow != Vector2i.ZERO:
		tolerance[0 if flow.x != 0 else 1] = WATER_SLACK
	else:
		_correcting = Vector2i.ZERO
	while not _path.is_empty():
		var target := ArenaGrid.cell_to_world(_path[0])
		var offset := target - _snap.position
		var passing := _path.size() >= 2 and absf(offset.x) < tolerance.x and absf(offset.y) < tolerance.y
		# A last cell on water is reached on entry: the plan counts on the current
		# carrying the bot on, so walking back to the centre only fights the drift.
		var drifting := _path.size() == 1 and _path[0] == _cell and flow != Vector2i.ZERO
		if drifting:
			passing = true
		if absf(offset.x) + absf(offset.y) < arrive or passing:
			_path.pop_front()
			_correcting = Vector2i.ZERO
			continue
		if _path.size() >= 2 and _between(_snap.position, target, ArenaGrid.cell_to_world(_path[1])):
			_path.pop_front()
			continue
		offset -= drift
		var direction := Vector2i.ZERO
		if _correcting != Vector2i.ZERO:
			var axis := 0 if _correcting.x != 0 else 1
			if offset[axis] * _correcting[axis] > ARRIVE:
				direction = _correcting
			else:
				_correcting = Vector2i.ZERO
		if direction == Vector2i.ZERO:
			var x_move := Vector2i(int(signf(offset.x)), 0)
			var y_move := Vector2i(0, int(signf(offset.y)))
			var need_x := absf(offset.x) >= tolerance.x
			var need_y := absf(offset.y) >= tolerance.y
			if need_x and need_y:
				# Off the lane: centre on the short axis first (always free inside a cell).
				direction = y_move if absf(offset.y) <= absf(offset.x) else x_move
				if flow != Vector2i.ZERO:
					_correcting = direction
			elif need_x:
				direction = x_move
			elif need_y:
				direction = y_move
			else:
				# Close enough on both axes (the sum can still exceed `arrive`):
				# reached, or the bot would stand still here forever.
				_path.pop_front()
				_correcting = Vector2i.ZERO
				continue
		var move_axis := 0 if direction.x != 0 else 1
		intent.direction = direction
		_heading = _path[0]
		intent.max_distance = absf(offset[move_axis])
		return


func _hold_for_flames(intent: Intent) -> void:
	_holding = false
	if intent.direction == Vector2i.ZERO or _heading == NO_CELL or _heading - _cell != intent.direction:
		return
	var axis := 0 if intent.direction.x != 0 else 1
	var edge := ArenaGrid.cell_to_world(_cell)[axis] + intent.direction[axis] * 0.5 * ArenaGrid.CELL_SIZE
	var enter := maxf((edge - _snap.position[axis]) * intent.direction[axis], 0.0) / _speed_px
	var wait := _entry_wait(_heading, enter, _cross_time(_heading, intent.direction))
	# Waiting where the bot stands must be safer than going on.
	if wait > 0.0 and wait < INF and _can_hold(_cell) and _cell_ok(_cell, 0.0, enter + wait, true):
		intent.direction = Vector2i.ZERO
		intent.max_distance = 0.0
		_heading = NO_CELL
		_holding = true
		var flow := _snap.grid.flow(_cell)
		if flow != Vector2i.ZERO:
			# The current carries a still player: walk against it to stay put.
			intent.direction = -flow
			intent.max_distance = Conveyor.SPEED_PIXELS * _delta


static func _between(point: Vector2, from: Vector2, to: Vector2) -> bool:
	if absf(from.x - to.x) < ARRIVE:
		return absf(point.x - from.x) < ARRIVE and (point.y - from.y) * (to.y - point.y) > 0.0
	if absf(from.y - to.y) < ARRIVE:
		return absf(point.y - from.y) < ARRIVE and (point.x - from.x) * (to.x - point.x) > 0.0
	return false
