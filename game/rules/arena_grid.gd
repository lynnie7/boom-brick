class_name ArenaGrid
extends RefCounted

enum Cell { FLOOR, WALL, BRICK, ROCK, TREE, TREE_EMPTY, STONE, SEA, CRATER }

const FLOWS: Array[Vector2i] = [Vector2i.ZERO, Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]

const WIDTH := 13
const HEIGHT := 11
const CELL_SIZE := 64.0
const NO_PAD := Vector2i(-1, -1)

var _cells := PackedByteArray()
var _flows := PackedByteArray()
var _ice := PackedByteArray()
## Space: for each teleport pad, its twin's index plus one; 0 elsewhere.
var _pads := PackedByteArray()
## Space: where the pads are and where the satellites fly (Space.lanes).
var layout := 0
var revision := 0


func _init() -> void:
	_cells.resize(WIDTH * HEIGHT)
	_cells.fill(Cell.FLOOR)
	_flows.resize(WIDTH * HEIGHT)
	_flows.fill(0)
	_ice.resize(WIDTH * HEIGHT)
	_ice.fill(0)
	_pads.resize(WIDTH * HEIGHT)
	_pads.fill(0)


func duplicate() -> ArenaGrid:
	var copy := ArenaGrid.new()
	copy._cells = _cells.duplicate()
	copy._flows = _flows.duplicate()
	copy._ice = _ice.duplicate()
	copy._pads = _pads.duplicate()
	copy.layout = layout
	return copy


static func from_array(data: PackedByteArray) -> ArenaGrid:
	var size := WIDTH * HEIGHT
	if data.size() != 4 * size + 1 or data[4 * size] >= Space.layout_count():
		return null
	var grid := ArenaGrid.new()
	grid._cells = data.slice(0, size)
	grid._flows = data.slice(size, 2 * size)
	grid._ice = data.slice(2 * size, 3 * size)
	grid._pads = data.slice(3 * size, 4 * size)
	grid.layout = data[4 * size]
	for value: int in grid._cells:
		if value >= Cell.size():
			return null
	for value: int in grid._flows:
		if value >= FLOWS.size():
			return null
	for value: int in grid._ice:
		if value > 1:
			return null
	for index: int in size:
		var twin := grid._pads[index] - 1
		if twin >= size or (twin >= 0 and grid._pads[twin] != index + 1):
			return null
	return grid


static func spawn_cells() -> Array[Vector2i]:
	return [
		Vector2i(1, 1),
		Vector2i(WIDTH - 2, HEIGHT - 2),
		Vector2i(WIDTH - 2, 1),
		Vector2i(1, HEIGHT - 2),
	]


static func spawn_safe_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for spawn: Vector2i in spawn_cells():
		var step_x := 1 if spawn.x < WIDTH / 2.0 else -1
		var step_y := 1 if spawn.y < HEIGHT / 2.0 else -1
		result.append(spawn)
		result.append(spawn + Vector2i(step_x, 0))
		result.append(spawn + Vector2i(2 * step_x, 0))
		result.append(spawn + Vector2i(0, step_y))
	return result


static func cell_to_world(cell: Vector2i) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * CELL_SIZE


static func world_to_cell(position: Vector2) -> Vector2i:
	return Vector2i(floori(position.x / CELL_SIZE), floori(position.y / CELL_SIZE))


static func is_inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < WIDTH and cell.y < HEIGHT


func get_cell(cell: Vector2i) -> Cell:
	if not is_inside(cell):
		return Cell.WALL
	return _cells[cell.y * WIDTH + cell.x] as Cell


func set_cell(cell: Vector2i, value: Cell) -> void:
	if is_inside(cell):
		_cells[cell.y * WIDTH + cell.x] = value
		revision += 1


func is_solid(cell: Vector2i) -> bool:
	return get_cell(cell) != Cell.FLOOR


func is_indestructible(cell: Vector2i) -> bool:
	var kind := get_cell(cell)
	return kind != Cell.FLOOR and kind != Cell.BRICK


static func lets_flame_through(kind: Cell) -> bool:
	return kind == Cell.FLOOR or kind == Cell.SEA or kind == Cell.CRATER


func flow(cell: Vector2i) -> Vector2i:
	if not is_inside(cell):
		return Vector2i.ZERO
	return FLOWS[_flows[cell.y * WIDTH + cell.x]]


func set_flow(cell: Vector2i, direction: Vector2i) -> void:
	if is_inside(cell) and FLOWS.has(direction):
		_flows[cell.y * WIDTH + cell.x] = FLOWS.find(direction)
		revision += 1


func is_water(cell: Vector2i) -> bool:
	return flow(cell) != Vector2i.ZERO


func is_ice(cell: Vector2i) -> bool:
	return is_inside(cell) and _ice[cell.y * WIDTH + cell.x] == 1


func set_ice(cell: Vector2i, on: bool) -> void:
	if is_inside(cell):
		_ice[cell.y * WIDTH + cell.x] = 1 if on else 0
		revision += 1


func has_ice() -> bool:
	return _ice.has(1)


func set_pads(first: Vector2i, second: Vector2i) -> void:
	if is_inside(first) and is_inside(second) and first != second:
		_pads[first.y * WIDTH + first.x] = second.y * WIDTH + second.x + 1
		_pads[second.y * WIDTH + second.x] = first.y * WIDTH + first.x + 1
		revision += 1


## The twin of the teleport pad on cell, or NO_PAD.
func pad_exit(cell: Vector2i) -> Vector2i:
	if not is_inside(cell) or _pads[cell.y * WIDTH + cell.x] == 0:
		return NO_PAD
	var twin := _pads[cell.y * WIDTH + cell.x] - 1
	return Vector2i(twin % WIDTH, twin / WIDTH)


func has_pads() -> bool:
	return _pads.count(0) != _pads.size()


func count(kind: Cell) -> int:
	return _cells.count(kind)


func to_array() -> PackedByteArray:
	return _cells + _flows + _ice + _pads + PackedByteArray([layout])
