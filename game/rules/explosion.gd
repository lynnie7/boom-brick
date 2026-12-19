class_name Explosion
extends RefCounted

enum Piece { CROSS, ARM, END, TEE, CORNER, SOLO }

const LINK_UP := 1
const LINK_DOWN := 2
const LINK_LEFT := 4
const LINK_RIGHT := 8

const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]


const _PIECE_LINKS: Dictionary[Piece, int] = {
	Piece.CROSS: LINK_UP | LINK_DOWN | LINK_LEFT | LINK_RIGHT,
	Piece.ARM: LINK_LEFT | LINK_RIGHT,
	Piece.END: LINK_LEFT,
	Piece.TEE: LINK_LEFT | LINK_RIGHT | LINK_DOWN,
	Piece.CORNER: LINK_LEFT | LINK_DOWN,
	Piece.SOLO: 0,
}


class Flame:
	extends RefCounted
	var links := 0


class Result:
	extends RefCounted
	var flames: Dictionary[Vector2i, Explosion.Flame] = {}
	var links: Dictionary[Vector2i, int] = {}
	var exploded_bombs: Array[Vector2i] = []
	var destroyed_bricks: Array[Vector2i] = []
	var hit_trees: Array[Vector2i] = []
	var destroyed_power_ups: Array[Vector2i] = []
	## With flames only: for each burning cell and destroyed brick, the cell of the bomb whose flame
	## reached it first (kill and brick credit): the earliest wave, then the closest bomb, then the
	## bomb that went off first.
	var sources: Dictionary[Vector2i, Vector2i] = {}
	## For each bomb set off by another, the cell of the bomb whose flame reached it.
	var set_off_by: Dictionary[Vector2i, Vector2i] = {}

	## The bombs from the one that started the chain to origin, origin last.
	func chain(origin: Vector2i) -> Array[Vector2i]:
		var cells: Array[Vector2i] = [origin]
		while set_off_by.has(cells[0]):
			cells.push_front(set_off_by[cells[0]])
		return cells

	func has_flame(cell: Vector2i) -> bool:
		return links.has(cell)


static func compute(
		grid: ArenaGrid,
		bombs: Dictionary[Vector2i, int],
		triggered: Array[Vector2i],
		power_ups: Array[Vector2i] = [],
		with_flames := true
) -> Result:
	var result := Result.new()
	var links := result.links
	var exploded: Dictionary[Vector2i, bool] = {}
	var blocks_hit: Dictionary[Vector2i, bool] = {}
	var reached: Dictionary[Vector2i, Vector2i] = {}
	var wave_index := 0

	# The chain goes in waves, so that the result does not depend on the order of the
	# bombs: an arm stops at a bomb that has not gone off yet (it joins the next wave)
	# and runs on over bombs that already did, this wave included.
	var wave: Array[Vector2i] = []
	for origin: Vector2i in triggered:
		if bombs.has(origin) and not exploded.has(origin):
			exploded[origin] = true
			wave.append(origin)
	while not wave.is_empty():
		var next_wave: Array[Vector2i] = []
		var queued: Dictionary[Vector2i, bool] = {}
		for origin: Vector2i in wave:
			result.exploded_bombs.append(origin)
			if not links.has(origin):
				links[origin] = 0
			if with_flames:
				_credit(result.sources, reached, origin, origin, Vector2i(wave_index, 0))
			var reach: int = bombs[origin]
			# Only a Pirate cannon blasts from inside the outer wall: its shot flies over rocks.
			var over_rocks := grid.get_cell(origin) == ArenaGrid.Cell.WALL
			# Space: a bomb on a teleport pad blasts from its twin too.
			var centres: Array[Vector2i] = [origin]
			var twin := _twin_pad(grid, origin)
			if twin != ArenaGrid.NO_PAD:
				centres.append(twin)
				_enter(result, links, reached, twin, origin, Vector2i(wave_index, 0), bombs, exploded, queued, next_wave,
						with_flames)
			for centre: Vector2i in centres:
				for direction: Vector2i in DIRECTIONS:
					var previous := centre
					for step: int in range(1, reach + 1):
						var cell := previous + direction
						var kind := grid.get_cell(cell)
						# The rock stays; the flame burns on behind it (the arena draws the rock on top).
						var flown_over := over_rocks and kind == ArenaGrid.Cell.ROCK
						if not flown_over and not ArenaGrid.lets_flame_through(kind):
							if with_flames and kind == ArenaGrid.Cell.BRICK:
								_credit(result.sources, reached, cell, origin, Vector2i(wave_index, step))
							if not blocks_hit.has(cell):
								blocks_hit[cell] = true
								if kind == ArenaGrid.Cell.BRICK:
									result.destroyed_bricks.append(cell)
								elif kind == ArenaGrid.Cell.TREE:
									result.hit_trees.append(cell)
							break
						_add_link(links, previous, direction)
						_add_link(links, cell, -direction)
						if with_flames:
							_credit(result.sources, reached, cell, origin, Vector2i(wave_index, step))
						previous = cell
						if bombs.has(cell) and not exploded.has(cell):
							if not queued.has(cell):
								queued[cell] = true
								next_wave.append(cell)
								result.set_off_by[cell] = origin
							break
						# Space: a flame entering a teleport pad comes out of its twin and runs on the same way.
						var exit := _twin_pad(grid, cell)
						if exit == ArenaGrid.NO_PAD:
							continue
						previous = exit
						if _enter(result, links, reached, exit, origin, Vector2i(wave_index, step), bombs, exploded, queued,
								next_wave, with_flames):
							break
		for cell: Vector2i in next_wave:
			exploded[cell] = true
		wave = next_wave
		wave_index += 1

	if with_flames:
		for cell: Vector2i in links:
			if grid.get_cell(cell) == ArenaGrid.Cell.WALL:
				continue
			var flame := Flame.new()
			flame.links = links[cell]
			result.flames[cell] = flame
	for cell: Vector2i in power_ups:
		if links.has(cell) and not result.destroyed_power_ups.has(cell):
			result.destroyed_power_ups.append(cell)
	return result


## The twin of a bare teleport pad on cell whose twin is bare too, or NO_PAD.
static func _twin_pad(grid: ArenaGrid, cell: Vector2i) -> Vector2i:
	var twin := grid.pad_exit(cell)
	if twin == ArenaGrid.NO_PAD or grid.get_cell(cell) != ArenaGrid.Cell.FLOOR \
			or grid.get_cell(twin) != ArenaGrid.Cell.FLOOR:
		return ArenaGrid.NO_PAD
	return twin


## A flame bursting out of a teleport pad: it burns there and sets off a bomb waiting on it (true then).
static func _enter(result: Result, links: Dictionary[Vector2i, int], reached: Dictionary[Vector2i, Vector2i],
		cell: Vector2i, origin: Vector2i, arrival: Vector2i, bombs: Dictionary[Vector2i, int],
		exploded: Dictionary[Vector2i, bool], queued: Dictionary[Vector2i, bool], next_wave: Array[Vector2i],
		with_flames: bool) -> bool:
	if not links.has(cell):
		links[cell] = 0
	if with_flames:
		_credit(result.sources, reached, cell, origin, arrival)
	if not bombs.has(cell) or exploded.has(cell):
		return false
	if not queued.has(cell):
		queued[cell] = true
		next_wave.append(cell)
		result.set_off_by[cell] = origin
	return true


## arrival: (wave, distance), compared wave first.
static func _credit(sources: Dictionary[Vector2i, Vector2i], reached: Dictionary[Vector2i, Vector2i],
		cell: Vector2i, origin: Vector2i, arrival: Vector2i) -> void:
	if not reached.has(cell) or arrival < reached[cell]:
		reached[cell] = arrival
		sources[cell] = origin


static func link_bit(direction: Vector2i) -> int:
	match direction:
		Vector2i.UP:
			return LINK_UP
		Vector2i.DOWN:
			return LINK_DOWN
		Vector2i.LEFT:
			return LINK_LEFT
		Vector2i.RIGHT:
			return LINK_RIGHT
	return 0


static func _add_link(links: Dictionary[Vector2i, int], cell: Vector2i, direction: Vector2i) -> void:
	var mask: int = links.get(cell, 0)
	links[cell] = mask | link_bit(direction)


static func sprite_of(links: int) -> Vector2i:
	for piece: Piece in _PIECE_LINKS:
		var mask := _PIECE_LINKS[piece]
		for turns: int in 4:
			if mask == links:
				return Vector2i(piece, turns)
			mask = rotate_links(mask)
	return Vector2i(Piece.CROSS, 0)


static func rotate_links(links: int) -> int:
	var result := 0
	if links & LINK_UP:
		result |= LINK_RIGHT
	if links & LINK_RIGHT:
		result |= LINK_DOWN
	if links & LINK_DOWN:
		result |= LINK_LEFT
	if links & LINK_LEFT:
		result |= LINK_UP
	return result
