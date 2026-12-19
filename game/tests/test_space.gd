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


func test_pads_and_lane_stay_bare() -> void:
	for seed_value: int in 3:
		var grid := _space(seed_value)
		for cell: Vector2i in Space.PADS + Space.lane_cells():
			check_eq(grid.get_cell(cell), ArenaGrid.Cell.FLOOR, "seed %d: %s is bare floor" % [seed_value, cell])
		for index: int in Space.PADS.size():
			check_eq(grid.pad_exit(Space.PADS[index]), Space.PADS[index ^ 1], "seed %d: pad %d's twin" % [seed_value, index])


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


func test_satellite_goes_down_and_back_up() -> void:
	var length := float(Space.LANE_BOTTOM - Space.LANE_TOP)
	var down_time := length / Tuning.SATELLITE_SPEED
	check_near(Space.satellite_offset(0.0), 0.0, "starts at the top")
	check_near(Space.satellite_offset(down_time), length, "reaches the bottom")
	check_near(Space.satellite_offset(2.0 * down_time), 0.0, "back at the top")
	check_eq(Space.satellite_heading(0.5), Vector2i.DOWN, "going down first")
	check_eq(Space.satellite_heading(down_time + 0.5), Vector2i.UP, "then up")
	check_eq(Space.satellite_cells(0.0), [Vector2i(Space.LANE_X, Space.LANE_TOP)] as Array[Vector2i], "one cell when centred")
	check_eq(Space.satellite_cells(0.5 / Tuning.SATELLITE_SPEED).size(), 2, "two cells between")


func test_satellite_shoves_a_monkey_ahead() -> void:
	var grid := ArenaHelper.open_arena()
	var is_solid := Movement.solid_check(grid, {})
	var satellite := ArenaGrid.cell_to_world(Vector2i(Space.LANE_X, 3))
	var monkey := satellite + Vector2(0.0, 0.5 * ArenaGrid.CELL_SIZE)
	var pushed := Space.push(monkey, satellite, Vector2i.DOWN, 0.1, is_solid, [])
	check(pushed.y > monkey.y, "pushed down")
	check_near(pushed.x, monkey.x, "stays on the lane")
	var far := satellite + Vector2(ArenaGrid.CELL_SIZE, 0.0)
	check_eq(Space.push(far, satellite, Vector2i.DOWN, 0.1, is_solid, []), far, "a monkey beside it is left alone")


func test_a_pinned_monkey_slips_out_sideways() -> void:
	var grid := ArenaHelper.open_arena()
	var is_solid := Movement.solid_check(grid, {})
	var bottom := ArenaGrid.cell_to_world(Vector2i(Space.LANE_X, Space.LANE_BOTTOM))
	var satellite := bottom - Vector2(0.0, 0.3 * ArenaGrid.CELL_SIZE)
	var pushed := Space.push(bottom, satellite, Vector2i.DOWN, 0.1, is_solid, [])
	check(pushed.x != bottom.x, "slips sideways against the wall")


func test_meteors_spare_pads_lane_and_kept_cells() -> void:
	var grid := _padded()
	var rng := RandomNumberGenerator.new()
	var spared: Array[Vector2i] = [Vector2i(2, 2)]
	for attempt: int in 40:
		var cell := Space.pick_meteor_cell(grid, [Vector2i(2, 3)] as Array[Vector2i], spared, rng)
		check(not Space.PADS.has(cell) and cell.x != Space.LANE_X and not spared.has(cell), "allowed cell %s" % cell)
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
