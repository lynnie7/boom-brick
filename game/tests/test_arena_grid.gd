extends "res://tests/test_case.gd"

const ArenaHelper := preload("res://tests/arena_helper.gd")


func _make(seed_value: int) -> ArenaGrid:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return ArenaHelper.generate(rng)


func test_border_is_wall() -> void:
	var grid := _make(1)
	for x: int in ArenaGrid.WIDTH:
		check(grid.get_cell(Vector2i(x, 0)) == ArenaGrid.Cell.WALL, "top border at x=%d" % x)
		check(grid.get_cell(Vector2i(x, ArenaGrid.HEIGHT - 1)) == ArenaGrid.Cell.WALL, "bottom border at x=%d" % x)
	for y: int in ArenaGrid.HEIGHT:
		check(grid.get_cell(Vector2i(0, y)) == ArenaGrid.Cell.WALL, "left border at y=%d" % y)
		check(grid.get_cell(Vector2i(ArenaGrid.WIDTH - 1, y)) == ArenaGrid.Cell.WALL, "right border at y=%d" % y)


func test_pillars_on_even_cells() -> void:
	var grid := _make(2)
	for y: int in range(1, ArenaGrid.HEIGHT - 1):
		for x: int in range(1, ArenaGrid.WIDTH - 1):
			var is_wall := grid.get_cell(Vector2i(x, y)) == ArenaGrid.Cell.WALL
			check_eq(is_wall, x % 2 == 0 and y % 2 == 0, "pillar rule at (%d, %d)" % [x, y])


func test_spawn_corners_free() -> void:
	for seed_value: int in 20:
		var grid := _make(seed_value)
		for cell: Vector2i in ArenaGrid.spawn_safe_cells():
			check(grid.get_cell(cell) == ArenaGrid.Cell.FLOOR, "seed %d: %s not free" % [seed_value, cell])
	check_eq(ArenaGrid.spawn_safe_cells().size(), 16, "16 safe cells")
	check(ArenaGrid.spawn_safe_cells().has(Vector2i(9, 9)), "bottom-right, two steps along the row")
	check(ArenaGrid.spawn_safe_cells().has(Vector2i(10, 9)), "bottom-right neighbour")
	check(ArenaGrid.spawn_safe_cells().has(Vector2i(11, 8)), "bottom-right neighbour")


func test_spawn_order() -> void:
	var expected: Array[Vector2i] = [Vector2i(1, 1), Vector2i(11, 9), Vector2i(11, 1), Vector2i(1, 9)]
	check_eq(ArenaGrid.spawn_cells(), expected, "top-left, bottom-right, top-right, bottom-left")


func test_brick_ratio() -> void:
	# 11 x 9 inner cells - 20 pillars - 16 safe cells = 63 candidates; 70 % -> 44.
	for seed_value: int in 10:
		check_eq(_make(seed_value).count(ArenaGrid.Cell.BRICK), 44, "brick count, seed %d" % seed_value)
	var rng := RandomNumberGenerator.new()
	check_eq(ArenaHelper.generate(rng, 0.0).count(ArenaGrid.Cell.BRICK), 0, "ratio 0")
	check_eq(ArenaHelper.generate(rng, 1.0).count(ArenaGrid.Cell.BRICK), 63, "ratio 1")


func test_same_seed_same_grid() -> void:
	check_eq(_make(42).to_array(), _make(42).to_array(), "same seed")
	check(_make(42).to_array() != _make(43).to_array(), "different seeds differ")


func test_array_round_trip() -> void:
	var grid := _make(7)
	grid.set_flow(Vector2i(3, 3), Vector2i.LEFT)
	grid.set_ice(Vector2i(5, 3), true)
	var data := grid.to_array()
	check_eq(data.size(), 4 * ArenaGrid.WIDTH * ArenaGrid.HEIGHT + 1, "array size: cells, flows, ice, pads, then layout")
	var copy := ArenaGrid.from_array(data)
	check(copy != null, "valid data accepted")
	if copy != null:
		check_eq(copy.to_array(), data, "round trip")
		check_eq(copy.flow(Vector2i(3, 3)), Vector2i.LEFT, "flow kept")
		check(copy.is_ice(Vector2i(5, 3)) and not copy.is_ice(Vector2i(3, 3)), "ice kept")
		copy.set_cell(Vector2i(1, 1), ArenaGrid.Cell.BRICK)
		check(grid.get_cell(Vector2i(1, 1)) == ArenaGrid.Cell.FLOOR, "copy is independent")
	check(ArenaGrid.from_array(PackedByteArray([0, 1])) == null, "wrong size rejected")
	data[5] = 9
	check(ArenaGrid.from_array(data) == null, "bad cell rejected")
	data = grid.to_array()
	data[2 * ArenaGrid.WIDTH * ArenaGrid.HEIGHT - 1] = 9
	check(ArenaGrid.from_array(data) == null, "bad flow rejected")
	data = grid.to_array()
	data[data.size() - 2] = 9
	check(ArenaGrid.from_array(data) == null, "pad without a twin rejected")
	data = grid.to_array()
	data[data.size() - 1] = Space.layout_count()
	check(ArenaGrid.from_array(data) == null, "unknown layout rejected")


func test_pads_round_trip() -> void:
	var grid := ArenaGrid.new()
	grid.layout = 3
	grid.set_pads(Vector2i(3, 3), Vector2i(9, 7))
	check_eq(grid.pad_exit(Vector2i(3, 3)), Vector2i(9, 7), "first pad leads to its twin")
	check_eq(grid.pad_exit(Vector2i(9, 7)), Vector2i(3, 3), "and back")
	check_eq(grid.pad_exit(Vector2i(4, 3)), ArenaGrid.NO_PAD, "no pad elsewhere")
	var copy := ArenaGrid.from_array(grid.to_array())
	check(copy != null and copy.pad_exit(Vector2i(9, 7)) == Vector2i(3, 3), "pads kept")
	check(copy != null and copy.layout == 3, "layout kept")


func test_cell_access() -> void:
	var grid := ArenaGrid.new()
	check(grid.get_cell(Vector2i(3, 3)) == ArenaGrid.Cell.FLOOR, "new grid is floor")
	grid.set_cell(Vector2i(3, 3), ArenaGrid.Cell.BRICK)
	check(grid.get_cell(Vector2i(3, 3)) == ArenaGrid.Cell.BRICK, "set then get")
	check(grid.is_solid(Vector2i(3, 3)), "brick is solid")
	check(grid.get_cell(Vector2i(-1, 0)) == ArenaGrid.Cell.WALL, "outside is wall")
	check(not ArenaGrid.is_inside(Vector2i(13, 0)), "x=13 outside")
	check(ArenaGrid.is_inside(Vector2i(12, 10)), "last cell inside")


func test_world_conversion() -> void:
	check_eq(ArenaGrid.cell_to_world(Vector2i(0, 0)), Vector2(32, 32), "cell centre")
	check_eq(ArenaGrid.cell_to_world(Vector2i(2, 1)), Vector2(160, 96), "cell centre")
	check_eq(ArenaGrid.world_to_cell(Vector2(127.9, 64.0)), Vector2i(1, 1), "world to cell")
	check_eq(ArenaGrid.world_to_cell(Vector2(-1, 5)), Vector2i(-1, 0), "negative floors")
	check_eq(ArenaGrid.world_to_cell(ArenaGrid.cell_to_world(Vector2i(7, 4))), Vector2i(7, 4), "round trip")


func test_flow_and_solidity() -> void:
	var grid := ArenaGrid.new()
	check_eq(grid.flow(Vector2i(2, 2)), Vector2i.ZERO, "no water by default")
	grid.set_flow(Vector2i(2, 2), Vector2i.DOWN)
	check(grid.is_water(Vector2i(2, 2)) and not grid.is_solid(Vector2i(2, 2)), "water is walkable floor")
	check_eq(grid.flow(Vector2i(-1, 2)), Vector2i.ZERO, "outside: no water")
	for kind: ArenaGrid.Cell in [ArenaGrid.Cell.ROCK, ArenaGrid.Cell.TREE, ArenaGrid.Cell.TREE_EMPTY]:
		grid.set_cell(Vector2i(4, 4), kind)
		check(grid.is_solid(Vector2i(4, 4)) and grid.is_indestructible(Vector2i(4, 4)), "kind %d solid" % kind)
	grid.set_cell(Vector2i(4, 4), ArenaGrid.Cell.BRICK)
	check(grid.is_solid(Vector2i(4, 4)) and not grid.is_indestructible(Vector2i(4, 4)), "brick breakable")
