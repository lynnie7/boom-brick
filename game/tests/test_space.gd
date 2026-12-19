extends "res://tests/test_case.gd"

const ArenaHelper := preload("res://tests/arena_helper.gd")
const IN := Vector2i(3, 3)
const OUT := Vector2i(9, 7)


func _space(seed_value: int) -> ArenaGrid:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return MapGen.generate(MapGen.Kind.SPACE, rng)


func _padded() -> ArenaGrid:
	var grid := ArenaHelper.open_arena()
	Space.add_pads(grid)
	return grid


func test_pads_and_lanes_stay_bare() -> void:
	var layouts: Array[int] = []
	for seed_value: int in 6:
		var grid := _space(seed_value)
		if not layouts.has(grid.layout):
			layouts.append(grid.layout)
		var pads := Space.pads(grid.layout)
		for cell: Vector2i in pads + Space.lane_cells(grid.layout):
			check_eq(grid.get_cell(cell), ArenaGrid.Cell.FLOOR, "seed %d: %s is bare floor" % [seed_value, cell])
		for index: int in pads.size():
			check_eq(grid.pad_exit(pads[index]), pads[index ^ 1], "seed %d: pad %d's twin" % [seed_value, index])
	check(layouts.size() > 1, "maps differ: %s" % [layouts])


func test_layouts_keep_pads_off_lanes() -> void:
	check(Space.layout_count() > 10, "plenty of layouts")
	var two := 0
	for layout: int in Space.layout_count():
		var lanes := Space.lane_cells(layout)
		check(not Space.pads(layout).any(func(pad: Vector2i) -> bool: return lanes.has(pad)), "layout %d" % layout)
		check(lanes.all(func(cell: Vector2i) -> bool: return MapGen.inner_cells().has(cell)), "layout %d inside" % layout)
		if Space.lanes(layout).size() == 2:
			two += 1
	check(two > 0, "some layouts have two satellites")


func test_a_bomb_on_a_pad_blasts_from_its_twin() -> void:
	var bombs: Dictionary[Vector2i, int] = {IN: 2, OUT + Vector2i.LEFT * 2: 1}
	var result := Explosion.compute(_padded(), bombs, [IN] as Array[Vector2i])
	check(result.has_flame(IN + Vector2i.UP * 2), "around the bomb")
	check(result.has_flame(OUT), "on the twin")
	for direction: Vector2i in Explosion.DIRECTIONS:
		check(result.has_flame(OUT + direction * 2), "out of the twin, %s" % direction)
	check(result.exploded_bombs.has(OUT + Vector2i.LEFT * 2), "and sets off a bomb near the twin")


func test_flame_comes_out_of_the_twin_pad() -> void:
	var bombs: Dictionary[Vector2i, int] = {IN + Vector2i.LEFT * 2: 3}
	var result := Explosion.compute(_padded(), bombs, [IN + Vector2i.LEFT * 2] as Array[Vector2i])
	check(result.has_flame(IN), "the pad burns")
	check(result.has_flame(OUT), "its twin burns")
	check(result.has_flame(OUT + Vector2i.RIGHT), "the flame runs on to the right")
	check(not result.has_flame(OUT + Vector2i.RIGHT * 2), "within the bomb's range only")
	check(not result.has_flame(IN + Vector2i.RIGHT), "nothing past the first pad")


func test_flame_sets_off_a_bomb_on_the_twin_pad() -> void:
	var bombs: Dictionary[Vector2i, int] = {IN + Vector2i.LEFT: 1, OUT: 1}
	var result := Explosion.compute(_padded(), bombs, [IN + Vector2i.LEFT] as Array[Vector2i])
	check(result.exploded_bombs.has(OUT), "the bomb on the twin goes off")


func test_a_closed_twin_stops_the_flame() -> void:
	var grid := _padded()
	grid.set_cell(OUT, ArenaGrid.Cell.STONE)
	var bombs: Dictionary[Vector2i, int] = {IN + Vector2i.LEFT: 3}
	var result := Explosion.compute(grid, bombs, [IN + Vector2i.LEFT] as Array[Vector2i])
	check(result.has_flame(IN + Vector2i.RIGHT), "the flame runs on over the dead pad")
	check(not result.has_flame(OUT + Vector2i.RIGHT), "and not out of the stone")


func test_teleport_needs_a_free_twin() -> void:
	var grid := _padded()
	check_eq(Space.teleport_exit(grid, {}, IN), OUT, "pad to twin")
	check_eq(Space.teleport_exit(grid, {OUT: true}, IN), Space.NO_CELL, "a bomb on the twin blocks it")
	check_eq(Space.teleport_exit(grid, {}, IN + Vector2i.RIGHT), Space.NO_CELL, "not a pad")


func test_satellite_goes_out_and_back() -> void:
	var lane := Space.Lane.new(Vector2i(11, 7), Vector2i(1, 7))
	var length := 10.0
	var out_time := length / Tuning.SATELLITE_SPEED
	check_near(lane.offset(0.0), 0.0, "starts at the first end")
	check_near(lane.offset(out_time), length, "reaches the other end")
	check_near(lane.offset(2.0 * out_time), 0.0, "back")
	check_eq(lane.heading(0.5), Vector2i.LEFT, "going out first")
	check_eq(lane.heading(out_time + 0.5), Vector2i.RIGHT, "then back")
	check_near(lane.position(out_time).x, ArenaGrid.cell_to_world(Vector2i(1, 7)).x, "at the far end")
	check_eq(lane.covered(0.0), [Vector2i(11, 7)] as Array[Vector2i], "one cell when centred")
	check_eq(lane.covered(0.5 / Tuning.SATELLITE_SPEED).size(), 2, "two cells between")


func test_satellite_shoves_a_monkey_ahead() -> void:
	var grid := ArenaHelper.open_arena()
	var is_solid := Movement.solid_check(grid, {})
	var satellite := ArenaGrid.cell_to_world(Vector2i(6, 3))
	var monkey := satellite + Vector2(0.0, 0.5 * ArenaGrid.CELL_SIZE)
	var pushed := Space.push(monkey, satellite, Vector2i.DOWN, 0.1, is_solid, [])
	check(pushed.y > monkey.y, "pushed down")
	check_near(pushed.x, monkey.x, "stays on the lane")
	var far := satellite + Vector2(ArenaGrid.CELL_SIZE, 0.0)
	check_eq(Space.push(far, satellite, Vector2i.DOWN, 0.1, is_solid, []), far, "a monkey beside it is left alone")


func test_a_pinned_monkey_slips_out_sideways() -> void:
	var grid := ArenaHelper.open_arena()
	var is_solid := Movement.solid_check(grid, {})
	var bottom := ArenaGrid.cell_to_world(Vector2i(6, ArenaGrid.HEIGHT - 2))
	var satellite := bottom - Vector2(0.0, 0.3 * ArenaGrid.CELL_SIZE)
	var pushed := Space.push(bottom, satellite, Vector2i.DOWN, 0.1, is_solid, [])
	check(pushed.x != bottom.x, "slips sideways against the wall")
	var right := ArenaGrid.cell_to_world(Vector2i(ArenaGrid.WIDTH - 2, 5))
	pushed = Space.push(right, right - Vector2(0.3 * ArenaGrid.CELL_SIZE, 0.0), Vector2i.RIGHT, 0.1, is_solid, [])
	check(pushed.y != right.y and is_equal_approx(pushed.x, right.x), "up or down on a sideways lane")


func test_meteors_spare_pads_lane_and_kept_cells() -> void:
	var grid := _padded()
	var rng := RandomNumberGenerator.new()
	var spared: Array[Vector2i] = [Vector2i(2, 2)]
	for attempt: int in 40:
		var cell := Space.pick_meteor_cell(grid, [Vector2i(2, 3)] as Array[Vector2i], spared, rng)
		check(not Space.pads(0).has(cell) and not Space.lane_cells(0).has(cell) and not spared.has(cell),
				"allowed cell %s" % cell)
		var offset := (cell - Vector2i(2, 3)).abs()
		check(offset.x + offset.y <= Tuning.METEOR_NEAR, "near the monkey: %s" % cell)


func test_meteors_never_cut_the_map() -> void:
	var grid := ArenaHelper.from_rows([
		"...R.......",
		"...R.......",
		"...R.......",
		"...R.......",
		"...R.......",
		"...R.......",
		"...R.......",
		"...R.......",
		"...........",
	])
	var rng := RandomNumberGenerator.new()
	for attempt: int in 40:
		var cell := Space.pick_meteor_cell(grid, [Vector2i(4, 9)] as Array[Vector2i], [], rng)
		check(cell != Vector2i(4, 9) and cell != Vector2i(3, 9) and cell != Vector2i(5, 9), "not the only way round: %s" % cell)


func test_meteor_schedule() -> void:
	check_eq(Space.warned_by(0.0), 0, "none at the start")
	check_eq(Space.warned_by(Space.warn_time(0)), 1, "first warned")
	check_eq(Space.warned_by(Space.warn_time(2) + 0.1), 3, "third warned")
	check_near(Space.meteor_time(1) - Space.warn_time(1), Tuning.METEOR_WARNING, "warning time")
