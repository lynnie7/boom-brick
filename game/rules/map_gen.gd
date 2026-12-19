class_name MapGen
extends RefCounted
## Fills a random ground with rocks until only corridors are left, then with bricks. Luck decides the rest:
## corners are not equal. Only maps with nothing to play are refused: cut in two, too open, or rivals who
## meet at once.
## Christmas ice is random, under rocks and bricks too.

enum Kind { JUNGLE, RIVER, CHRISTMAS, PIRATE, ZOO, REEF, SPACE }

const NAMES: Array[String] = ["Jungle", "River", "Christmas", "Pirate", "Zoo", "Reef", "Space"]
const RIVER_RECT := Rect2i(4, 3, 5, 5)
const SEA_ROW := ArenaGrid.HEIGHT / 2
const BRIDGE_COLUMNS: Array[int] = [3, 6, 9]
const SPAWN_ZONE := 2

const _DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]


static func generate(kind: Kind, rng: RandomNumberGenerator, attempts := Tuning.MAP_ATTEMPTS) -> ArenaGrid:
	var ground := _ground(kind, rng)
	for attempt: int in attempts:
		var grid := ground.duplicate()
		_add_walls(grid, kind, rng)
		if not is_narrow(grid, kind) or not has_final_area(grid):
			continue
		var thawed := _thaw_rocks(grid, rng) if kind == Kind.CHRISTMAS else ([] as Array[Vector2i])
		_add_bricks(grid, kind, rng, thawed)
		if keeps_rivals_apart(grid) and (kind != Kind.REEF or gives_first_breath(grid)):
			return grid
	push_warning("[MapGen] no %s map found" % NAMES[kind])
	_add_bricks(ground, kind, rng)
	return ground


static func is_narrow(grid: ArenaGrid, kind: Kind) -> bool:
	return MapQuality.open_squares(MapQuality.cells_of(grid)) <= Tuning.MAP_MAX_OPEN_SQUARES[kind]


## Sudden death needs a place to end with room to move.
static func has_final_area(grid: ArenaGrid) -> bool:
	return SuddenDeath.valid_areas().any(func(area: Rect2i) -> bool:
		return SuddenDeath.open_cells(grid, area) >= Tuning.FINAL_AREA_MIN_OPEN)


## With the bricks gone: every cell in reach, two ways out of every start, no single cell that cuts the map in
## two, and only a few short nooks to trap rivals in.
static func has_loops(grid: ArenaGrid) -> bool:
	if not MapQuality.is_all_connected(grid):
		return false
	var cells := MapQuality.cells_of(grid)
	var loops := MapQuality.without_nooks(cells)
	return cells.count(ArenaGrid.Cell.FLOOR) - loops.count(ArenaGrid.Cell.FLOOR) <= Tuning.MAP_MAX_NOOK_CELLS \
			and Array(MapQuality.spawn_indexes()).all(func(spawn: int) -> bool: return MapQuality.is_passable(loops[spawn])) \
			and MapQuality.chokes(loops) == 0


static func keeps_rivals_apart(grid: ArenaGrid) -> bool:
	return Array(MapQuality.contact_seconds(MapQuality.cells_of(grid))).min() >= Tuning.MAP_MIN_CONTACT


## Reef: from every start, a vent of the first pair is near enough to breathe, bricks broken on the way.
static func gives_first_breath(grid: ArenaGrid) -> bool:
	var cells := MapQuality.cells_of(grid)
	return Array(MapQuality.spawn_indexes()).all(func(spawn: int) -> bool:
		var seconds := MapQuality.travel_seconds(cells, spawn)
		return range(Oxygen.CELLS.size()).any(func(vent: int) -> bool:
			var cell := Oxygen.CELLS[vent]
			return Oxygen.pair_of(vent) == 0 \
					and seconds[cell.y * ArenaGrid.WIDTH + cell.x] <= Tuning.REEF_FIRST_BREATH))


## Never the map just played, unless it is the only one; among the others, one of the least played.
static func pick_kind(rng: RandomNumberGenerator, played: Array[int], allowed: Array[int] = []) -> Kind:
	var kinds: Array[int] = (allowed if not allowed.is_empty() else all_kinds()).duplicate()
	if kinds.size() > 1 and not played.is_empty():
		kinds.erase(played.back())
	var fewest: int = kinds.map(func(kind: int) -> int: return played.count(kind)).min()
	kinds = kinds.filter(func(kind: int) -> bool: return played.count(kind) == fewest)
	return kinds[rng.randi_range(0, kinds.size() - 1)] as Kind


static func all_kinds() -> Array[int]:
	var result: Array[int] = []
	result.assign(Kind.values())
	return result


static func toggle_kind(allowed: Array[int], kind: int) -> Array[int]:
	var result: Array[int] = allowed.duplicate()
	if not Kind.values().has(kind):
		return result
	if result.has(kind):
		if result.size() > 1:
			result.erase(kind)
	else:
		result.append(kind)
		result.sort()
	return result


static func river_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var left := RIVER_RECT.position.x
	var top := RIVER_RECT.position.y
	var right := RIVER_RECT.end.x - 1
	var bottom := RIVER_RECT.end.y - 1
	for x: int in range(left, right):
		result.append(Vector2i(x, top))
	for y: int in range(top, bottom):
		result.append(Vector2i(right, y))
	for x: int in range(right, left, -1):
		result.append(Vector2i(x, bottom))
	for y: int in range(bottom, top, -1):
		result.append(Vector2i(left, y))
	return result


## Pirate: never a rock or tree on a bridge or right in front of a cannon, so bridges stay open
## and every shot reaches a few cells.
static func pirate_open_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for x: int in BRIDGE_COLUMNS:
		result.append(Vector2i(x, SEA_ROW))
	for shot: int in Cannons.CELLS.size():
		for step: int in range(1, Cannons.CLEAR_CELLS + 1):
			result.append(Cannons.cell(shot) + Cannons.direction(shot) * step)
	return result


## Reef: bare sand around each vent and in a cross that links every vent through the centre, so air is always a
## walk away once out of the start corner.
static func reef_open_cells() -> Array[Vector2i]:
	var centre := Vector2i(ArenaGrid.WIDTH / 2, ArenaGrid.HEIGHT / 2)
	var result: Array[Vector2i] = [centre]
	for vent: Vector2i in Oxygen.CELLS:
		for direction: Vector2i in _DIRECTIONS:
			result.append(vent + direction)
		var cell := vent
		while cell != centre:
			result.append(cell)
			cell += (centre - cell).sign()
	return result


## Space: the satellites' lanes and the pads stay bare, bricks included.
static func space_open_cells(layout: int) -> Array[Vector2i]:
	return Space.lane_cells(layout) + Space.pads(layout)


static func rock_free_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for cell: Vector2i in inner_cells():
		for spawn: Vector2i in ArenaGrid.spawn_cells():
			var offset := (cell - spawn).abs()
			if offset.x + offset.y <= SPAWN_ZONE:
				result.append(cell)
	return result


static func inner_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for y: int in range(1, ArenaGrid.HEIGHT - 1):
		for x: int in range(1, ArenaGrid.WIDTH - 1):
			result.append(Vector2i(x, y))
	return result


## The map without rocks and bricks.
static func _ground(kind: Kind, rng: RandomNumberGenerator) -> ArenaGrid:
	var grid := ArenaGrid.new()
	for y: int in ArenaGrid.HEIGHT:
		for x: int in ArenaGrid.WIDTH:
			if not _is_inner(Vector2i(x, y)):
				grid.set_cell(Vector2i(x, y), ArenaGrid.Cell.WALL)
	match kind:
		Kind.RIVER:
			_add_river(grid)
		Kind.CHRISTMAS:
			_add_ice(grid, rng)
		Kind.PIRATE:
			for x: int in range(1, ArenaGrid.WIDTH - 1):
				if not BRIDGE_COLUMNS.has(x):
					grid.set_cell(Vector2i(x, SEA_ROW), ArenaGrid.Cell.SEA)
		Kind.SPACE:
			grid.layout = rng.randi_range(0, Space.layout_count() - 1)
			Space.add_pads(grid)
	_add_trees(grid, kind, rng)
	return grid


static func _add_river(grid: ArenaGrid) -> void:
	var cells := river_cells()
	for index: int in cells.size():
		grid.set_flow(cells[index], cells[(index + 1) % cells.size()] - cells[index])


## Patches of random shapes, grown cell by cell, away from the starts.
static func _add_ice(grid: ArenaGrid, rng: RandomNumberGenerator) -> void:
	var allowed := inner_cells().filter(func(cell: Vector2i) -> bool: return not rock_free_cells().has(cell))
	var left := rng.randi_range(Tuning.ICE_CELLS.x, Tuning.ICE_CELLS.y)
	var patches := rng.randi_range(Tuning.ICE_PATCHES.x, Tuning.ICE_PATCHES.y)
	for patch: int in patches:
		var size := left / (patches - patch)
		left -= size
		var dry := allowed.filter(func(cell: Vector2i) -> bool: return not grid.is_ice(cell))
		var edge: Array[Vector2i] = [dry[rng.randi_range(0, dry.size() - 1)]]
		while size > 0 and not edge.is_empty():
			var cell: Vector2i = edge.pop_at(rng.randi_range(0, edge.size() - 1))
			if grid.is_ice(cell) or not allowed.has(cell):
				continue
			grid.set_ice(cell, true)
			size -= 1
			for direction: Vector2i in _DIRECTIONS:
				edge.append(cell + direction)


static func _add_trees(grid: ArenaGrid, kind: Kind, rng: RandomNumberGenerator) -> void:
	var kept := _kept_open(grid, kind)
	var spots := inner_cells().filter(func(cell: Vector2i) -> bool:
		return is_dry_floor(grid, cell) and (RIVER_RECT.has_point(cell) if kind == Kind.RIVER else not _is_near_start(cell)) \
				and not kept.has(cell))
	shuffle(spots, rng)
	var luck := rng.randf()
	var trees := 0 if luck < Tuning.NO_TREE_CHANCE else 2 if luck < Tuning.NO_TREE_CHANCE + Tuning.TWO_TREES_CHANCE else 1
	for spot: Vector2i in spots:
		if trees == 0:
			return
		grid.set_cell(spot, ArenaGrid.Cell.TREE)
		if has_loops(grid):
			trees -= 1
		else:
			grid.set_cell(spot, ArenaGrid.Cell.FLOOR)


static func _kept_open(grid: ArenaGrid, kind: Kind) -> Array[Vector2i]:
	match kind:
		Kind.PIRATE:
			return pirate_open_cells()
		Kind.REEF:
			return reef_open_cells()
		Kind.SPACE:
			return space_open_cells(grid.layout)
	return []


static func _is_near_start(cell: Vector2i) -> bool:
	return ArenaGrid.spawn_cells().any(func(spawn: Vector2i) -> bool:
		var offset := (cell - spawn).abs()
		return offset.x + offset.y < Tuning.TREE_MIN_STEPS)


## Rocks go where the map is still open, until only corridors are left.
static func _add_walls(grid: ArenaGrid, kind: Kind, rng: RandomNumberGenerator) -> void:
	var banned := rock_free_cells() + _kept_open(grid, kind)
	var candidates := inner_cells()
	shuffle(candidates, rng)
	for cell: Vector2i in candidates:
		if not _is_in_open_square(grid, cell) or not _can_build(grid, cell) or banned.has(cell):
			continue
		grid.set_cell(cell, ArenaGrid.Cell.ROCK)
		if not _leaves_room(grid, cell) or not has_loops(grid):
			grid.set_cell(cell, ArenaGrid.Cell.FLOOR)


static func _is_in_open_square(grid: ArenaGrid, cell: Vector2i) -> bool:
	return [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i.ZERO].any(func(corner: Vector2i) -> bool:
		return [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE].all(func(step: Vector2i) -> bool:
			return not grid.is_indestructible(cell + corner + step)))


static func _set_cells(grid: ArenaGrid, cells: Array[Vector2i], value: ArenaGrid.Cell) -> void:
	for cell: Vector2i in cells:
		grid.set_cell(cell, value)


## Around a new rock: no endless wall, no 2x2 block, and every free neighbour keeps a way out.
static func _leaves_room(grid: ArenaGrid, cell: Vector2i) -> bool:
	if _run_length(grid, cell, Vector2i.RIGHT) > Tuning.MAP_MAX_WALL or _run_length(grid, cell, Vector2i.DOWN) > Tuning.MAP_MAX_WALL:
		return false
	for offset: Vector2i in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i.ZERO]:
		if _is_solid_square(grid, cell + offset):
			return false
	for direction: Vector2i in _DIRECTIONS:
		var next := cell + direction
		if _is_walkable(grid, next) and _walkable_neighbours(grid, next) < 1:
			return false
	return true


static func _run_length(grid: ArenaGrid, cell: Vector2i, axis: Vector2i) -> int:
	var length := 1
	for step: Vector2i in [axis, -axis]:
		var next := cell + step
		while _is_inner(next) and grid.is_indestructible(next):
			length += 1
			next += step
	return length


static func _is_solid_square(grid: ArenaGrid, top_left: Vector2i) -> bool:
	for offset: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
		if not grid.is_indestructible(top_left + offset):
			return false
	return true


static func _is_walkable(grid: ArenaGrid, cell: Vector2i) -> bool:
	return not grid.is_indestructible(cell)


static func _walkable_neighbours(grid: ArenaGrid, cell: Vector2i) -> int:
	var count := 0
	for direction: Vector2i in _DIRECTIONS:
		if _is_walkable(grid, cell + direction):
			count += 1
	return count


## Christmas: some rocks on the ice go, and their cells stay empty.
static func _thaw_rocks(grid: ArenaGrid, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var rocks := inner_cells().filter(func(cell: Vector2i) -> bool:
		return grid.is_ice(cell) and grid.get_cell(cell) == ArenaGrid.Cell.ROCK)
	shuffle(rocks, rng)
	var thawed: Array[Vector2i] = rocks.slice(0, Tuning.ICE_THAWED_ROCKS)
	_set_cells(grid, thawed, ArenaGrid.Cell.FLOOR)
	return thawed


static func _add_bricks(grid: ArenaGrid, kind: Kind, rng: RandomNumberGenerator, kept_empty: Array[Vector2i] = []) -> void:
	var starts := ArenaGrid.spawn_safe_cells()
	if kind == Kind.REEF or kind == Kind.SPACE:
		starts.append_array(_kept_open(grid, kind))
	var cells := inner_cells().filter(func(cell: Vector2i) -> bool:
		return _can_build(grid, cell) and not starts.has(cell) and not kept_empty.has(cell))
	shuffle(cells, rng)
	var empty := roundi(cells.size() * rng.randf_range(Tuning.MAP_GAPS[kind].x, Tuning.MAP_GAPS[kind].y))
	_set_cells(grid, cells.slice(empty), ArenaGrid.Cell.BRICK)


static func _can_build(grid: ArenaGrid, cell: Vector2i) -> bool:
	return grid.get_cell(cell) == ArenaGrid.Cell.FLOOR and not grid.is_water(cell)


static func is_dry_floor(grid: ArenaGrid, cell: Vector2i) -> bool:
	return grid.get_cell(cell) == ArenaGrid.Cell.FLOOR and not grid.is_water(cell) and not grid.is_ice(cell)


static func _is_inner(cell: Vector2i) -> bool:
	return cell.x > 0 and cell.y > 0 and cell.x < ArenaGrid.WIDTH - 1 and cell.y < ArenaGrid.HEIGHT - 1


static func shuffle(cells: Array[Vector2i], rng: RandomNumberGenerator) -> void:
	for i: int in range(cells.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := cells[i]
		cells[i] = cells[j]
		cells[j] = tmp
