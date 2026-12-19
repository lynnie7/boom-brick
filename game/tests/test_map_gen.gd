extends "res://tests/test_case.gd"

const ArenaHelper := preload("res://tests/arena_helper.gd")
const MapMetrics := preload("res://tests/map_metrics.gd")
const SEEDS := 4
const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
const MIN_BRICKS := 25
const WALL := ArenaGrid.Cell.ROCK
const BRICK := ArenaGrid.Cell.BRICK

## Read-only maps shared by the seed loops: each test runs on a new instance, so the cache is static.
static var _shared: Dictionary[Vector2i, ArenaGrid] = {}


func _make(kind: MapGen.Kind, seed_value: int, attempts := Tuning.MAP_ATTEMPTS) -> ArenaGrid:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return MapGen.generate(kind, rng, attempts)


## The maps of one kind by label, generated once. Never change the returned grids.
func _maps(kind: MapGen.Kind) -> Dictionary[String, ArenaGrid]:
	var result: Dictionary[String, ArenaGrid] = {}
	for seed_value: int in SEEDS:
		var key := Vector2i(kind, seed_value)
		if not _shared.has(key):
			_shared[key] = _make(kind, seed_value)
		result["%s seed %d" % [MapGen.NAMES[kind], seed_value]] = _shared[key]
	return result


func _all_maps() -> Dictionary[String, ArenaGrid]:
	var result: Dictionary[String, ArenaGrid] = {}
	for kind: MapGen.Kind in MapGen.Kind.values():
		result.merge(_maps(kind))
	return result


func _with(cells: Array[Vector2i], value := WALL) -> ArenaGrid:
	var grid := ArenaHelper.open_arena()
	for cell: Vector2i in cells:
		grid.set_cell(cell, value)
	return grid


func _column(x: int) -> Array[Vector2i]:
	return MapGen.inner_cells().filter(func(cell: Vector2i) -> bool: return cell.x == x)


## The rules that a map breaks, measured apart from the generator.
func _faults(grid: ArenaGrid, kind: MapGen.Kind) -> Array[String]:
	var cells := MapQuality.cells_of(grid)
	var loops := MapQuality.without_nooks(cells)
	var rules: Dictionary[String, bool] = {
		"connected": MapQuality.is_all_connected(grid),
		"nooks": MapMetrics.nook_cells(cells) <= Tuning.MAP_MAX_NOOK_CELLS,
		"start in a nook": Array(MapQuality.spawn_indexes()).all(func(spawn: int) -> bool:
			return MapQuality.is_passable(loops[spawn])),
		"cut cell": MapQuality.chokes(loops) == 0,
		"too open": MapQuality.open_squares(cells) <= Tuning.MAP_MAX_OPEN_SQUARES[kind] + _thawed_squares(kind),
		"final area": MapMetrics.final_open(grid) >= Tuning.FINAL_AREA_MIN_OPEN,
		"meeting too soon": Array(MapQuality.contact_seconds(cells)).min() >= Tuning.MAP_MIN_CONTACT,
		"first bomb": MapMetrics.deadly_starts(cells) == 0,
	}
	return rules.keys().filter(func(rule: String) -> bool: return not rules[rule])


func test_every_map_keeps_every_rule() -> void:
	for kind: MapGen.Kind in MapGen.Kind.values():
		var maps := _maps(kind)
		for label: String in maps:
			check_eq(_faults(maps[label], kind), [] as Array[String], label)


func test_layout_rules_refuse_alone() -> void:
	check(MapGen.has_loops(ArenaHelper.open_arena()), "an open arena has loops")
	# Dead ends of two cells, one per side of the arena.
	var nooks: Array[Vector2i] = [Vector2i(4, 1), Vector2i(5, 2), Vector2i(6, 2), Vector2i(4, 9), Vector2i(5, 8), Vector2i(6, 8),
			Vector2i(1, 3), Vector2i(2, 4), Vector2i(2, 5)]
	check(MapGen.has_loops(_with(nooks)), "a few nooks are welcome")
	var bad: Dictionary[String, ArenaGrid] = {
		"connected": _with(_column(6)),
		"nooks": _with(nooks + ([Vector2i(11, 3), Vector2i(10, 4), Vector2i(10, 5)] as Array[Vector2i])),
		"start in a nook": _with([Vector2i(1, 2), Vector2i(2, 2)]),
		"cut cell": _with(_column(6).slice(1)),
	}
	for rule: String in bad:
		var faults := _faults(bad[rule], MapGen.Kind.JUNGLE).filter(func(fault: String) -> bool:
			return fault != "too open" and fault != "meeting too soon")
		check_eq(faults, [rule] as Array[String], "breaks only '%s'" % rule)
		check(not MapGen.has_loops(bad[rule]), "'%s' refused" % rule)


func test_other_rules_refuse() -> void:
	var open := ArenaHelper.open_arena()
	check(not MapGen.is_narrow(open, MapGen.Kind.JUNGLE), "an open arena is too open")
	check(MapGen.has_final_area(open), "room for a final area")
	check(not MapGen.keeps_rivals_apart(open), "nothing between the players")
	var bricks := _with(_column(3) + _column(4) + _column(8) + _column(9), BRICK)
	check(not MapGen.keeps_rivals_apart(bricks), "two columns apart, but the corners of a side still meet")
	check(MapGen.keeps_rivals_apart(_with(MapGen.inner_cells(), BRICK)), "bricks everywhere")
	for cell: Vector2i in MapGen.inner_cells():
		open.set_ice(cell, true)
	check(MapGen.has_final_area(open), "ice is room too")


func test_no_long_walls() -> void:
	var maps := _all_maps()
	for label: String in maps:
		var blocks := MapGen.inner_cells().filter(maps[label].is_indestructible)
		for cell: Vector2i in blocks:
			check(not (blocks.has(cell + Vector2i.RIGHT) and blocks.has(cell + Vector2i.DOWN)
					and blocks.has(cell + Vector2i.ONE)), "%s: 2x2 wall at %s" % [label, cell])
			if maps[label].get_cell(cell) != WALL:
				continue
			for axis: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
				var length := 1
				while blocks.has(cell + axis * length):
					length += 1
				check(length <= Tuning.MAP_MAX_WALL, "%s: %d in a row from %s" % [label, length, cell])


## Each rock taken off the ice opens at most the four 2x2 squares around it.
func _thawed_squares(kind: MapGen.Kind) -> int:
	return 4 * Tuning.ICE_THAWED_ROCKS if kind == MapGen.Kind.CHRISTMAS else 0


func _is_gap(grid: ArenaGrid, cell: Vector2i) -> bool:
	return grid.get_cell(cell) == ArenaGrid.Cell.FLOOR and not grid.is_water(cell)


func test_gaps() -> void:
	for kind: MapGen.Kind in MapGen.Kind.values():
		var kept: Array[Vector2i] = []
		if kind == MapGen.Kind.REEF:
			kept = MapGen.reef_open_cells()
		_check_gaps(_maps(kind), Tuning.MAP_GAPS[kind], kept)


func _check_gaps(maps: Dictionary[String, ArenaGrid], gaps: Vector2, kept: Array[Vector2i] = []) -> void:
	for label: String in maps:
		var grid := maps[label]
		var dry := MapGen.inner_cells().filter(func(cell: Vector2i) -> bool:
			return _is_gap(grid, cell) and not ArenaGrid.spawn_safe_cells().has(cell) and not kept.has(cell) \
					and not (grid.has_pads() and MapGen.space_open_cells(grid.layout).has(cell)))
		var total := dry.size() + grid.count(BRICK)
		var thawed := Tuning.ICE_THAWED_ROCKS if grid.has_ice() else 0
		check(dry.size() >= floori(gaps.x * total) and dry.size() <= ceili(gaps.y * total) + thawed,
				"%s: %d gaps for %d cells" % [label, dry.size(), total])


func test_room_around_the_starts() -> void:
	var maps := _all_maps()
	for label: String in maps:
		for cell: Vector2i in MapGen.rock_free_cells():
			check(not maps[label].is_indestructible(cell), "%s: no rock or tree at %s" % [label, cell])
		for cell: Vector2i in ArenaGrid.spawn_safe_cells():
			check(not maps[label].is_solid(cell), "%s: %s is free" % [label, cell])


## Grounds only (no rocks, no bricks): quick enough for many draws.
func test_tree_numbers() -> void:
	const DRAWS := 3000
	var counts := PackedInt32Array([0, 0, 0])
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	for draw: int in DRAWS:
		counts[MapGen._ground(MapGen.Kind.JUNGLE, rng).count(ArenaGrid.Cell.TREE)] += 1
	check_near(float(counts[0]) / DRAWS, Tuning.NO_TREE_CHANCE, "no tree: rare", 0.02)
	check_near(float(counts[2]) / DRAWS, Tuning.TWO_TREES_CHANCE, "two trees: very rare", 0.015)
	check(counts[1] > 0.8 * DRAWS, "one tree: nearly always (%d)" % counts[1])


func test_tree_places() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2
	for kind: MapGen.Kind in MapGen.Kind.values():
		var places: Dictionary[Vector2i, bool] = {}
		for draw: int in 60:
			var grid := MapGen._ground(kind, rng)
			for cell: Vector2i in MapGen.inner_cells():
				if grid.get_cell(cell) == ArenaGrid.Cell.TREE:
					places[cell] = true
		check(places.size() >= 5, "%s: trees in %d places" % [MapGen.NAMES[kind], places.size()])
		for tree: Vector2i in places:
			for spawn: Vector2i in ArenaGrid.spawn_cells():
				var offset := (tree - spawn).abs()
				check(offset.x + offset.y >= Tuning.TREE_MIN_STEPS, "%s: %s far from the starts" % [MapGen.NAMES[kind], tree])
			if kind == MapGen.Kind.RIVER:
				check(MapGen.RIVER_RECT.grow(-1).has_point(tree), "%s on the island" % tree)
			if kind == MapGen.Kind.PIRATE:
				check(not MapGen.pirate_open_cells().has(tree), "%s not in front of a cannon" % tree)
			if kind == MapGen.Kind.REEF:
				check(not MapGen.reef_open_cells().has(tree), "%s off the open sand" % tree)


func test_river_loop() -> void:
	var loop := MapGen.river_cells()
	check_eq(loop.size(), 16, "5 x 5 ring")
	var maps := _maps(MapGen.Kind.RIVER)
	for label: String in maps:
		var grid := maps[label]
		for index: int in loop.size():
			var cell := loop[index]
			check_eq(grid.get_cell(cell), ArenaGrid.Cell.FLOOR, "%s: water is bare floor %s" % [label, cell])
			check_eq(cell + grid.flow(cell), loop[(index + 1) % loop.size()], "%s: flows to the next cell" % label)
		var water := MapGen.inner_cells().filter(grid.is_water)
		check_eq(water.size(), loop.size(), "%s: only the loop is water" % label)
	check(not MapGen.inner_cells().any(_maps(MapGen.Kind.JUNGLE).values()[0].is_water), "no water in the jungle")


func test_pirate_sea_and_bridges() -> void:
	var maps := _maps(MapGen.Kind.PIRATE)
	for label: String in maps:
		var grid := maps[label]
		for x: int in range(1, ArenaGrid.WIDTH - 1):
			check_eq(grid.get_cell(Vector2i(x, MapGen.SEA_ROW)) == ArenaGrid.Cell.SEA, not MapGen.BRIDGE_COLUMNS.has(x),
					"%s: sea or bridge at column %d" % [label, x])
		check_eq(grid.count(ArenaGrid.Cell.SEA), ArenaGrid.WIDTH - 2 - MapGen.BRIDGE_COLUMNS.size(),
				"%s: sea only in the middle row" % label)
		for cell: Vector2i in MapGen.pirate_open_cells():
			check(not grid.is_indestructible(cell), "%s: %s (bridge or in front of a cannon) open" % [label, cell])
	check_eq(_maps(MapGen.Kind.ZOO).values()[0].count(ArenaGrid.Cell.SEA), 0, "no sea in the zoo")


func test_reef_keeps_the_vents_open() -> void:
	var maps := _maps(MapGen.Kind.REEF)
	for label: String in maps:
		var grid := maps[label]
		for cell: Vector2i in MapGen.reef_open_cells():
			check_eq(grid.get_cell(cell), ArenaGrid.Cell.FLOOR, "%s: %s sand" % [label, cell])
		for cell: Vector2i in MapGen.inner_cells():
			check(not grid.is_water(cell) and not grid.is_ice(cell), "%s: %s no flow, no ice" % [label, cell])
		check(grid.count(BRICK) >= MIN_BRICKS, "%s: %d bricks" % [label, grid.count(BRICK)])
		check(MapGen.gives_first_breath(grid), "%s: a first breath from every start" % label)
	var far := ArenaHelper.open_arena()
	for cell: Vector2i in MapGen.inner_cells():
		if cell.y == 3:
			far.set_cell(cell, BRICK)
			far.set_cell(cell + Vector2i.DOWN, BRICK)
			far.set_cell(cell + Vector2i(0, 2), BRICK)
	check(not MapGen.gives_first_breath(far), "three rows of bricks between the top starts and the vents")
	check_eq(maps.values()[0].count(ArenaGrid.Cell.SEA), 0, "no sea on the reef")


func test_christmas_ice() -> void:
	var built_on := 0
	for grid: ArenaGrid in _maps(MapGen.Kind.CHRISTMAS).values():
		var ice := MapGen.inner_cells().filter(grid.is_ice)
		check(ice.size() >= Tuning.ICE_CELLS.x and ice.size() <= Tuning.ICE_CELLS.y, "%d ice cells" % ice.size())
		check(not ice.any(MapGen.rock_free_cells().has), "starts stay on snow")
		built_on += ice.filter(func(cell: Vector2i) -> bool: return grid.get_cell(cell) != ArenaGrid.Cell.FLOOR).size()
	check(built_on > 0, "rocks and bricks on the ice")
	check(_maps(MapGen.Kind.CHRISTMAS).values().all(func(grid: ArenaGrid) -> bool:
		return MapGen.inner_cells().any(func(cell: Vector2i) -> bool:
			return grid.is_ice(cell) and grid.get_cell(cell) == ArenaGrid.Cell.FLOOR)), "some empty ice to slide on")
	check(not _maps(MapGen.Kind.RIVER).values()[0].has_ice(), "no ice on the river")


func test_same_seed_same_map() -> void:
	for kind: MapGen.Kind in MapGen.Kind.values():
		var maps := _maps(kind).values()
		check_eq(_make(kind, 0).to_array(), maps[0].to_array(), "same seed")
		check(maps[0].to_array() != maps[1].to_array(), "different seeds differ")


func test_fallback_map_is_playable() -> void:
	for kind: MapGen.Kind in MapGen.Kind.values():
		for seed_value: int in 10:
			Engine.print_error_messages = false  # a warning is expected
			var grid := _make(kind, seed_value, 0)
			Engine.print_error_messages = true
			var label := "%s seed %d" % [MapGen.NAMES[kind], seed_value]
			check(MapGen.has_loops(grid), "%s: loops" % label)
			check(MapGen.has_final_area(grid), "%s: final area" % label)
			check(grid.count(BRICK) > MIN_BRICKS, "%s: bricks to break" % label)
			check_eq(MapMetrics.deadly_starts(MapQuality.cells_of(grid)), 0, "%s: safe starts" % label)


func test_pick_kind_plays_all_before_a_repeat() -> void:
	_check_cycles(MapGen.all_kinds(), [])
	var some: Array[int] = [MapGen.Kind.RIVER, MapGen.Kind.PIRATE, MapGen.Kind.ZOO]
	_check_cycles(some, some)


func _check_cycles(expected: Array[int], allowed: Array[int]) -> void:
	var rng := RandomNumberGenerator.new()
	var played: Array[int] = []
	for cycle: int in 6:
		for index: int in expected.size():
			var kind := MapGen.pick_kind(rng, played, allowed)
			check(played.is_empty() or kind != played.back(), "never the map just played")
			played.append(kind)
		var last := played.slice(-expected.size())
		last.sort()
		check_eq(last, expected, "cycle %d plays every allowed map once" % cycle)


func test_pick_kind_least_played_first() -> void:
	var rng := RandomNumberGenerator.new()
	var played: Array[int] = [MapGen.Kind.JUNGLE, MapGen.Kind.RIVER, MapGen.Kind.JUNGLE, MapGen.Kind.RIVER]
	var allowed: Array[int] = [MapGen.Kind.JUNGLE, MapGen.Kind.RIVER, MapGen.Kind.ZOO]
	check_eq(MapGen.pick_kind(rng, played, allowed), MapGen.Kind.ZOO, "a map turned on later catches up")
	played = [MapGen.Kind.ZOO]
	allowed = [MapGen.Kind.JUNGLE, MapGen.Kind.ZOO]
	check_eq(MapGen.pick_kind(rng, played, allowed), MapGen.Kind.JUNGLE, "the other map")


func test_pick_kind_single_map_repeats() -> void:
	var rng := RandomNumberGenerator.new()
	var allowed: Array[int] = [MapGen.Kind.CHRISTMAS]
	check_eq(MapGen.pick_kind(rng, [], allowed), MapGen.Kind.CHRISTMAS, "first round")
	check_eq(MapGen.pick_kind(rng, allowed, allowed), MapGen.Kind.CHRISTMAS, "the only map plays again")


func test_toggle_kind_keeps_one_map() -> void:
	var allowed := MapGen.toggle_kind(MapGen.all_kinds(), MapGen.Kind.JUNGLE)
	check(not allowed.has(MapGen.Kind.JUNGLE), "a tap turns a map off")
	check_eq(MapGen.toggle_kind(allowed, MapGen.Kind.JUNGLE), MapGen.all_kinds(), "a second tap turns it back on")
	var single: Array[int] = [MapGen.Kind.ZOO]
	check_eq(MapGen.toggle_kind(single, MapGen.Kind.ZOO), single, "the last map stays on")
	check_eq(MapGen.toggle_kind(single, 99), single, "an unknown map is ignored")
