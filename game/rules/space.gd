class_name Space
extends RefCounted
## Space: two pairs of teleport pads that send monkeys and flames to their twin, a satellite that glides up
## and down the middle column, blocks flames and shoves monkeys, and meteors that leave craters. The
## satellite and the meteors stop when the walls start closing in.

const NO_CELL := Vector2i(-1, -1)
## Pad i's twin is pad i ^ 1. Pair 0 then pair 1.
const PADS: Array[Vector2i] = [Vector2i(3, 3), Vector2i(9, 7), Vector2i(9, 3), Vector2i(3, 7)]
const LANE_X := ArenaGrid.WIDTH / 2
const LANE_TOP := 1
const LANE_BOTTOM := ArenaGrid.HEIGHT - 2
## Half the satellite's width, in cells.
const HALF_SIZE := 0.45
const REACH := (HALF_SIZE + Tuning.PLAYER_RADIUS) * ArenaGrid.CELL_SIZE
const _DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]


static func add_pads(grid: ArenaGrid) -> void:
	for index: int in range(0, PADS.size(), 2):
		grid.set_pads(PADS[index], PADS[index + 1])


static func pair_of(cell: Vector2i) -> int:
	return PADS.find(cell) / 2


## Where a monkey stepping on cell comes out, or NO_CELL: both pads must be bare floor, the exit free of bombs.
static func teleport_exit(grid: ArenaGrid, bombs: Dictionary, cell: Vector2i) -> Vector2i:
	var exit := grid.pad_exit(cell)
	if exit == ArenaGrid.NO_PAD or grid.get_cell(cell) != ArenaGrid.Cell.FLOOR \
			or grid.get_cell(exit) != ArenaGrid.Cell.FLOOR or bombs.has(exit):
		return NO_CELL
	return exit


static func lane_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y: int in range(LANE_TOP, LANE_BOTTOM + 1):
		result.append(Vector2i(LANE_X, y))
	return result


static func satellite_flies(time: float, sudden_death_at: float) -> bool:
	return time < sudden_death_at


## Cells travelled down from the top of the lane: down, then back up, all round long.
static func satellite_offset(time: float) -> float:
	var length := float(LANE_BOTTOM - LANE_TOP)
	var phase := fmod(maxf(time, 0.0) * Tuning.SATELLITE_SPEED, 2.0 * length)
	return phase if phase <= length else 2.0 * length - phase


static func satellite_heading(time: float) -> Vector2i:
	var length := float(LANE_BOTTOM - LANE_TOP)
	return Vector2i.DOWN if fmod(maxf(time, 0.0) * Tuning.SATELLITE_SPEED, 2.0 * length) < length else Vector2i.UP


static func satellite_position(time: float) -> Vector2:
	return ArenaGrid.cell_to_world(Vector2i(LANE_X, LANE_TOP)) + Vector2(0.0, satellite_offset(time) * ArenaGrid.CELL_SIZE)


## The lane cells the satellite's body overlaps at time.
static func satellite_cells(time: float) -> Array[Vector2i]:
	var centre := LANE_TOP + satellite_offset(time)
	var result: Array[Vector2i] = []
	for cell: Vector2i in lane_cells():
		if absf(cell.y - centre) < HALF_SIZE + 0.5:
			result.append(cell)
	return result


## The lane cells the satellite overlaps from now until `ahead` seconds later.
static func satellite_sweep(time: float, ahead: float) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var steps := ceili(ahead * Tuning.SATELLITE_SPEED * 4.0) + 1
	for step: int in steps + 1:
		for cell: Vector2i in satellite_cells(time + ahead * step / steps):
			if not result.has(cell):
				result.append(cell)
	return result


static func is_under_satellite(position: Vector2, satellite: Vector2) -> bool:
	var gap := position - satellite
	return absf(gap.x) < REACH - Movement.TOLERANCE and absf(gap.y) < REACH - Movement.TOLERANCE


## A monkey the satellite runs into is shoved ahead of it. Pinned against a block, it slips out sideways,
## or the satellite floats over it.
static func push(position: Vector2, satellite: Vector2, heading: Vector2i, delta: float, is_solid: Callable,
		ignored: Array[Vector2i]) -> Vector2:
	if not is_under_satellite(position, satellite):
		return position
	var gap := position - satellite
	var step := Tuning.SATELLITE_PUSH_SPEED * ArenaGrid.CELL_SIZE * delta
	var along := Vector2i(0, int(signf(gap.y))) if absf(gap.y) > Movement.EPSILON else heading
	var pushed := Movement.move(position, along, minf(REACH - absf(gap.y), step), is_solid, ignored)
	if pushed.distance_squared_to(position) > Movement.EPSILON:
		return pushed
	var side := Vector2i(1 if gap.x >= 0.0 else -1, 0)
	for direction: Vector2i in [side, -side]:
		pushed = Movement.move(position, direction, step, is_solid, ignored, false)
		if pushed.distance_squared_to(position) > Movement.EPSILON:
			return pushed
	return position


static func meteor_time(index: int) -> float:
	return Tuning.METEOR_FIRST + index * Tuning.METEOR_INTERVAL


static func warn_time(index: int) -> float:
	return meteor_time(index) - Tuning.METEOR_WARNING


## How many meteors are announced by time.
static func warned_by(time: float) -> int:
	if time < warn_time(0):
		return 0
	return floori((time - warn_time(0)) / Tuning.METEOR_INTERVAL + 0.000001) + 1


static func can_crater(grid: ArenaGrid, cell: Vector2i) -> bool:
	return grid.get_cell(cell) == ArenaGrid.Cell.FLOOR and not grid.is_water(cell) \
			and grid.pad_exit(cell) == ArenaGrid.NO_PAD and cell.x != LANE_X


## A floor cell near a monkey if there is one, never a pad, the lane, a cell in `spared` or a cell whose
## crater would cut the map in two. NO_CELL when none is left.
static func pick_meteor_cell(grid: ArenaGrid, players: Array[Vector2i], spared: Array[Vector2i],
		rng: RandomNumberGenerator) -> Vector2i:
	var near: Array[Vector2i] = []
	var far: Array[Vector2i] = []
	for cell: Vector2i in MapGen.inner_cells():
		if not can_crater(grid, cell) or spared.has(cell):
			continue
		var close := players.any(func(player: Vector2i) -> bool:
			var offset := (cell - player).abs()
			return offset.x + offset.y <= Tuning.METEOR_NEAR)
		(near if close else far).append(cell)
	MapGen.shuffle(near, rng)
	MapGen.shuffle(far, rng)
	for cell: Vector2i in near + far:
		var cratered := grid.duplicate()
		cratered.set_cell(cell, ArenaGrid.Cell.CRATER)
		if MapQuality.is_all_connected(cratered):
			return cell
	return NO_CELL
