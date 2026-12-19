class_name Space
extends RefCounted
## Space: two pairs of teleport pads that send monkeys and flames to their twin, one or two satellites that
## glide back and forth along their lanes, block flames and shove monkeys, and meteors that leave craters.
## Each map draws a layout: where the pads are and where the satellites fly. The satellites and the meteors
## stop when the walls start closing in.

const NO_CELL := Vector2i(-1, -1)
## Each set: pad i's twin is pad i ^ 1, pair 0 then pair 1.
const PAD_SETS: Array[Array] = [
	[Vector2i(3, 3), Vector2i(9, 7), Vector2i(9, 3), Vector2i(3, 7)],
	[Vector2i(6, 2), Vector2i(6, 8), Vector2i(2, 5), Vector2i(10, 5)],
	[Vector2i(4, 2), Vector2i(8, 8), Vector2i(8, 2), Vector2i(4, 8)],
	[Vector2i(2, 4), Vector2i(10, 6), Vector2i(10, 4), Vector2i(2, 6)],
	[Vector2i(5, 4), Vector2i(7, 6), Vector2i(7, 4), Vector2i(5, 6)],
]
## Each set: one satellite per lane, from its first cell to its last and back.
const LANE_SETS: Array[Array] = [
	[[Vector2i(6, 1), Vector2i(6, 9)]],
	[[Vector2i(1, 5), Vector2i(11, 5)]],
	[[Vector2i(4, 2), Vector2i(4, 6)], [Vector2i(8, 8), Vector2i(8, 4)]],
	[[Vector2i(2, 3), Vector2i(6, 3)], [Vector2i(10, 7), Vector2i(6, 7)]],
	[[Vector2i(6, 1), Vector2i(6, 4)], [Vector2i(6, 9), Vector2i(6, 6)]],
	[[Vector2i(1, 5), Vector2i(4, 5)], [Vector2i(11, 5), Vector2i(8, 5)]],
]
## Half the satellite's width, in cells.
const HALF_SIZE := 0.45
const REACH := (HALF_SIZE + Tuning.PLAYER_RADIUS) * ArenaGrid.CELL_SIZE

## Every pad set with every lane set that runs over none of its pads: (pad set, lane set).
static var _layouts: Array[Vector2i] = _find_layouts()


class Lane:
	extends RefCounted
	var from: Vector2i
	var to: Vector2i

	func _init(start: Vector2i, end: Vector2i) -> void:
		from = start
		to = end

	func length() -> int:
		return absi(to.x - from.x) + absi(to.y - from.y)

	func direction() -> Vector2i:
		return (to - from).sign()

	func cells() -> Array[Vector2i]:
		var result: Array[Vector2i] = []
		for step: int in length() + 1:
			result.append(from + direction() * step)
		return result

	## Cells travelled from the first cell: out, then back, all round long.
	func offset(time: float) -> float:
		var phase := fmod(maxf(time, 0.0) * Tuning.SATELLITE_SPEED, 2.0 * length())
		return phase if phase <= length() else 2.0 * length() - phase

	func heading(time: float) -> Vector2i:
		var outward := fmod(maxf(time, 0.0) * Tuning.SATELLITE_SPEED, 2.0 * length()) < length()
		return direction() if outward else -direction()

	func position(time: float) -> Vector2:
		return ArenaGrid.cell_to_world(from) + Vector2(direction()) * offset(time) * ArenaGrid.CELL_SIZE

	## The lane cells the satellite's body overlaps at time.
	func covered(time: float) -> Array[Vector2i]:
		var result: Array[Vector2i] = []
		var at := offset(time)
		var lane := cells()
		for step: int in lane.size():
			if absf(step - at) < HALF_SIZE + 0.5:
				result.append(lane[step])
		return result


static func layout_count() -> int:
	return _layouts.size()


static func max_satellites() -> int:
	return LANE_SETS.map(func(lane_set: Array) -> int: return lane_set.size()).max()


static func pads(layout: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	result.assign(PAD_SETS[_layouts[layout].x])
	return result


static func lanes(layout: int) -> Array[Lane]:
	var result: Array[Lane] = []
	for ends: Array in LANE_SETS[_layouts[layout].y]:
		result.append(Lane.new(ends[0], ends[1]))
	return result


static func add_pads(grid: ArenaGrid) -> void:
	var cells := pads(grid.layout)
	for index: int in range(0, cells.size(), 2):
		grid.set_pads(cells[index], cells[index + 1])


static func pair_of(layout: int, cell: Vector2i) -> int:
	return pads(layout).find(cell) / 2


## Where a monkey stepping on cell comes out, or NO_CELL: both pads must be bare floor, the exit free of bombs.
static func teleport_exit(grid: ArenaGrid, bombs: Dictionary, cell: Vector2i) -> Vector2i:
	var exit := grid.pad_exit(cell)
	if exit == ArenaGrid.NO_PAD or grid.get_cell(cell) != ArenaGrid.Cell.FLOOR \
			or grid.get_cell(exit) != ArenaGrid.Cell.FLOOR or bombs.has(exit):
		return NO_CELL
	return exit


static func lane_cells(layout: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for lane: Lane in lanes(layout):
		result.append_array(lane.cells())
	return result


static func satellite_flies(time: float, sudden_death_at: float) -> bool:
	return time < sudden_death_at


## The cells the satellites' bodies overlap at time.
static func satellite_cells(layout: int, time: float) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for lane: Lane in lanes(layout):
		result.append_array(lane.covered(time))
	return result


## The cells the satellites overlap from now until `ahead` seconds later.
static func satellite_sweep(layout: int, time: float, ahead: float) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var steps := ceili(ahead * Tuning.SATELLITE_SPEED * 4.0) + 1
	for step: int in steps + 1:
		for cell: Vector2i in satellite_cells(layout, time + ahead * step / steps):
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
	var axis := Vector2(heading.abs())
	var across := Vector2.ONE - axis
	var gap_along := gap.dot(axis)
	var step := Tuning.SATELLITE_PUSH_SPEED * ArenaGrid.CELL_SIZE * delta
	var along := Vector2i(axis * signf(gap_along)) if absf(gap_along) > Movement.EPSILON else heading
	var pushed := Movement.move(position, along, minf(REACH - absf(gap_along), step), is_solid, ignored)
	if pushed.distance_squared_to(position) > Movement.EPSILON:
		return pushed
	var side := Vector2i(across * (1.0 if gap.dot(across) >= 0.0 else -1.0))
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
			and grid.pad_exit(cell) == ArenaGrid.NO_PAD and not lane_cells(grid.layout).has(cell)


## A floor cell near a monkey if there is one, never a pad, a lane, a cell in `spared` or a cell whose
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


static func _find_layouts() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for pad_set: int in PAD_SETS.size():
		for lane_set: int in LANE_SETS.size():
			var lane_cells_of_set: Array[Vector2i] = []
			for ends: Array in LANE_SETS[lane_set]:
				lane_cells_of_set.append_array(Lane.new(ends[0], ends[1]).cells())
			if not PAD_SETS[pad_set].any(func(pad: Vector2i) -> bool: return lane_cells_of_set.has(pad)):
				result.append(Vector2i(pad_set, lane_set))
	return result
