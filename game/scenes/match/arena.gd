class_name Arena
extends Node2D

enum Tile {
	FLOOR, FLOOR_ALT, WALL, BRICK, ROCK, TREE, TREE_EMPTY, BRICK_B, BRICK_C, BRICK_D, ROCK_B, STONE,
	BORDER_TOP, BORDER_BOTTOM, BORDER_LEFT, BORDER_RIGHT,
	BORDER_TOP_LEFT, BORDER_TOP_RIGHT, BORDER_BOTTOM_LEFT, BORDER_BOTTOM_RIGHT, ICE, ICE_ALT, CRATER,
}

const TEXTURES: Dictionary[Tile, Texture2D] = {
	Tile.FLOOR: preload("res://assets/sprites/floor.png"),
	Tile.FLOOR_ALT: preload("res://assets/sprites/floor_alt.png"),
	Tile.BORDER_TOP: preload("res://assets/sprites/border_top.png"),
	Tile.BORDER_BOTTOM: preload("res://assets/sprites/border_bottom.png"),
	Tile.BORDER_LEFT: preload("res://assets/sprites/border_left.png"),
	Tile.BORDER_RIGHT: preload("res://assets/sprites/border_right.png"),
	Tile.BORDER_TOP_LEFT: preload("res://assets/sprites/border_top_left.png"),
	Tile.BORDER_TOP_RIGHT: preload("res://assets/sprites/border_top_right.png"),
	Tile.BORDER_BOTTOM_LEFT: preload("res://assets/sprites/border_bottom_left.png"),
	Tile.BORDER_BOTTOM_RIGHT: preload("res://assets/sprites/border_bottom_right.png"),
	Tile.WALL: preload("res://assets/sprites/wall.png"),
	Tile.BRICK: preload("res://assets/sprites/brick.png"),
	Tile.STONE: preload("res://assets/sprites/stone_block.png"),
}
const OPTIONAL_PATHS: Dictionary[Tile, String] = {
	Tile.ROCK: "res://assets/sprites/rock.png",
	Tile.TREE: "res://assets/sprites/banana_tree_base.png",
	Tile.TREE_EMPTY: "res://assets/sprites/banana_tree_base.png",
}
const FALLBACK_TINTS: Dictionary[Tile, Color] = {
	Tile.ROCK: Color(0.75, 0.75, 0.8),
	Tile.TREE: Color(0.5, 1.0, 0.4),
	Tile.TREE_EMPTY: Color(0.35, 0.55, 0.3),
}
const TWO_LOOK_BRICKS: Array[Tile] = [Tile.BRICK, Tile.BRICK_B]
const TWO_LOOK_ROCKS: Array[Tile] = [Tile.ROCK, Tile.ROCK_B]
const SEA_TEXTURE := preload("res://assets/sprites/pirate_sea.png")
const BRIDGE_TEXTURE := preload("res://assets/sprites/pirate_bridge.png")
const XMAS_BRICKS: Array[Tile] = [Tile.BRICK, Tile.BRICK_B, Tile.BRICK_C, Tile.BRICK_D]
const XMAS_ROCKS: Array[Tile] = [Tile.ROCK, Tile.ROCK_B]
const CELL_TILES: Dictionary[ArenaGrid.Cell, Tile] = {
	ArenaGrid.Cell.BRICK: Tile.BRICK,
	ArenaGrid.Cell.ROCK: Tile.ROCK,
	ArenaGrid.Cell.TREE: Tile.TREE,
	ArenaGrid.Cell.TREE_EMPTY: Tile.TREE_EMPTY,
	ArenaGrid.Cell.STONE: Tile.STONE,
}
const WATER_PATHS: Array[String] = [
	"res://assets/sprites/water_h.png",
	"res://assets/sprites/water_v.png",
	"res://assets/sprites/water_corner.png",
]
const WATER_FRAMES := 4
const WATER_FPS := 6.0
const WATER_FALLBACK_COLOR := Color(0.25, 0.6, 0.9, 0.8)
const FRUIT_FRAMES := 6
const FRUIT_BUD := 0
const FRUIT_RIPE := 4
const FRUIT_SHINE := 5
const FRUIT_CROWN := Vector2(0.0, -10.0)
const SWAY_ANGLE := 0.05
const SWAY_SPEED := 2.4
const SHINE_PERIOD := 1.6
const SHINE_TIME := 0.25
const PIXEL_SIZE := Vector2(ArenaGrid.WIDTH, ArenaGrid.HEIGHT) * ArenaGrid.CELL_SIZE
# Soft shadow the rim casts on the floor; light comes from the top, so none from the bottom wall.
const RIM_SHADOW_TOP := 22.0
const RIM_SHADOW_SIDE := 10.0
const RIM_SHADOW_COLOR := Color(0.1, 0.12, 0.2, 0.42)
# Blocks sort a bit higher than their centre: what stands on or beside one (fruit, cannon,
# a player in the same row) draws in front, and only a player above it goes behind.
const BLOCK_SORT_LIFT := 16

var grid := ArenaGrid.new()

var _floor := TileMapLayer.new()
var _rim_shadow := Node2D.new()
var _water := Node2D.new()
var _blocks := TileMapLayer.new()
var _effects := Node2D.new()
var _trees := Node2D.new()
var _tree_fruit: Dictionary[Vector2i, Sprite2D] = {}
var _tree_emptied: Dictionary[Vector2i, float] = {}
var _water_cells: Dictionary[Vector2i, Node2D] = {}
var _water_sprites: Array[Sprite2D] = []
var _water_frame := -1
var _water_time := 0.0
var _christmas := false
var _kind := MapGen.Kind.JUNGLE
var _sea_cells: Dictionary[Vector2i, Array] = {}


func _ready() -> void:
	_floor.name = "Floor"
	_blocks.name = "Blocks"
	_blocks.y_sort_enabled = true
	_blocks.y_sort_origin = -BLOCK_SORT_LIFT
	_apply_theme(MapGen.Kind.JUNGLE)
	_effects.name = "Effects"
	_effects.z_index = 1
	_trees.name = "Trees"
	_trees.y_sort_enabled = true
	_water.name = "Water"
	add_child(_floor)
	_rim_shadow.name = "RimShadow"
	_rim_shadow.draw.connect(_draw_rim_shadow)
	add_child(_rim_shadow)
	add_child(_water)
	add_child(_blocks)
	add_child(_trees)
	add_child(_effects)


func _process(delta: float) -> void:
	_water_time += delta
	var frame := int(_water_time * WATER_FPS) % WATER_FRAMES
	if frame != _water_frame:
		_water_frame = frame
		for sprite: Sprite2D in _water_sprites:
			sprite.frame = frame
	_animate_trees()


func build(new_grid: ArenaGrid, map_kind: MapGen.Kind = MapGen.Kind.JUNGLE) -> void:
	grid = new_grid
	if map_kind != _kind:
		_apply_theme(map_kind)
	_floor.clear()
	_blocks.clear()
	_tree_fruit.clear()
	_tree_emptied.clear()
	_water_cells.clear()
	_sea_cells.clear()
	_water_sprites.clear()
	_water_frame = -1
	for layer: Node2D in [_effects, _water, _trees]:
		for child: Node in layer.get_children():
			child.queue_free()
	for y: int in ArenaGrid.HEIGHT:
		for x: int in ArenaGrid.WIDTH:
			var cell := Vector2i(x, y)
			var even := (x + y) % 2 == 0
			if grid.is_ice(cell):
				_floor.set_cell(cell, Tile.ICE if even else Tile.ICE_ALT, Vector2i.ZERO)
			else:
				_floor.set_cell(cell, Tile.FLOOR if even else Tile.FLOOR_ALT, Vector2i.ZERO)
			var kind := grid.get_cell(cell)
			if kind == ArenaGrid.Cell.WALL:
				_blocks.set_cell(cell, _wall_tile(cell), Vector2i.ZERO)
			elif CELL_TILES.has(kind):
				_blocks.set_cell(cell, _tile_for(kind, cell), Vector2i.ZERO)
				if kind == ArenaGrid.Cell.TREE or kind == ArenaGrid.Cell.TREE_EMPTY:
					_add_fruit(cell, kind == ArenaGrid.Cell.TREE)
			if _kind == MapGen.Kind.PIRATE and y == MapGen.SEA_ROW and x > 0 and x < ArenaGrid.WIDTH - 1:
				_add_sea(cell, kind != ArenaGrid.Cell.SEA)
			if grid.is_water(cell):
				_water_cells[cell] = _make_water(cell)
				_water.add_child(_water_cells[cell])
				if _water_cells[cell] is Sprite2D:
					_water_sprites.append(_water_cells[cell] as Sprite2D)


func _apply_theme(map_kind: MapGen.Kind) -> void:
	_kind = map_kind
	_christmas = map_kind == MapGen.Kind.CHRISTMAS
	var tile_set := _make_tile_set(map_kind)
	_floor.tile_set = tile_set
	_blocks.tile_set = tile_set


func _tile_for(kind: ArenaGrid.Cell, cell: Vector2i) -> Tile:
	var tile := CELL_TILES[kind]
	var pick := absi((cell.x * 73856093) ^ (cell.y * 19349663))
	if _christmas and tile == Tile.BRICK:
		return XMAS_BRICKS[pick % XMAS_BRICKS.size()]
	if _christmas and tile == Tile.ROCK:
		return XMAS_ROCKS[pick % XMAS_ROCKS.size()]
	var two_looks := _kind == MapGen.Kind.PIRATE or _kind == MapGen.Kind.ZOO or _kind == MapGen.Kind.REEF \
			or _kind == MapGen.Kind.SPACE
	if two_looks and tile == Tile.BRICK:
		return TWO_LOOK_BRICKS[pick % TWO_LOOK_BRICKS.size()]
	if two_looks and tile == Tile.ROCK:
		return TWO_LOOK_ROCKS[pick % TWO_LOOK_ROCKS.size()]
	return tile


func set_tree(cell: Vector2i, has_bananas: bool) -> void:
	var kind := ArenaGrid.Cell.TREE if has_bananas else ArenaGrid.Cell.TREE_EMPTY
	if grid.get_cell(cell) != ArenaGrid.Cell.TREE and grid.get_cell(cell) != ArenaGrid.Cell.TREE_EMPTY:
		return
	grid.set_cell(cell, kind)
	_blocks.set_cell(cell, CELL_TILES[kind], Vector2i.ZERO)
	if not has_bananas:
		_burst(cell, ArenaTheme.fruit_color(_kind), 6)
	_tree_emptied.erase(cell)
	if not has_bananas:
		_tree_emptied[cell] = _water_time
	_animate_trees()


func _add_fruit(cell: Vector2i, ripe: bool) -> void:
	var fruit := Sprite2D.new()
	fruit.texture = ArenaTheme.fruit_texture(_kind)
	fruit.hframes = FRUIT_FRAMES
	fruit.offset = -FRUIT_CROWN
	fruit.position = ArenaGrid.cell_to_world(cell) + FRUIT_CROWN
	_trees.add_child(fruit)
	_tree_fruit[cell] = fruit
	if not ripe:
		_tree_emptied[cell] = _water_time


func _animate_trees() -> void:
	var now := _water_time
	for cell: Vector2i in _tree_fruit:
		var fruit := _tree_fruit[cell]
		if not _tree_emptied.has(cell):
			var sway := SWAY_ANGLE if ArenaTheme.sways(_kind) else 0.0
			fruit.rotation = sin(now * SWAY_SPEED + cell.x * 1.7 + cell.y) * sway
			var shining := fmod(now + cell.x * 0.37 + cell.y * 0.21, SHINE_PERIOD) < SHINE_TIME
			fruit.frame = FRUIT_SHINE if shining else FRUIT_RIPE
			continue
		fruit.rotation = 0.0
		var progress := clampf((now - _tree_emptied[cell]) / Tuning.TREE_REGROW_TIME, 0.0, 1.0)
		fruit.frame = FRUIT_BUD + mini(int(progress * (FRUIT_RIPE - FRUIT_BUD)), FRUIT_RIPE - FRUIT_BUD - 1)


func destroy_brick(cell: Vector2i) -> void:
	if grid.get_cell(cell) != ArenaGrid.Cell.BRICK:
		return
	grid.set_cell(cell, ArenaGrid.Cell.FLOOR)
	var tile := _blocks.get_cell_source_id(cell) as Tile
	_blocks.erase_cell(cell)
	var centre := ArenaGrid.cell_to_world(cell)

	var shard := Sprite2D.new()
	shard.texture = _theme_textures()[tile]
	shard.position = centre
	_effects.add_child(shard)
	var tween := shard.create_tween().set_parallel()
	tween.tween_property(shard, "scale", Vector2.ONE * 0.3, 0.3).set_ease(Tween.EASE_IN)
	tween.tween_property(shard, "rotation", randf_range(-0.6, 0.6), 0.3)
	tween.tween_property(shard, "modulate:a", 0.0, 0.3)
	tween.chain().tween_callback(shard.queue_free)
	_burst(cell, ArenaTheme.brick_debris_color(_kind), 10)


func clear_block(cell: Vector2i) -> void:
	var kind := grid.get_cell(cell)
	if kind != ArenaGrid.Cell.ROCK:
		return
	grid.set_cell(cell, ArenaGrid.Cell.FLOOR)
	_blocks.erase_cell(cell)
	_burst(cell, ArenaTheme.rock_debris_color(_kind), 12)


func close_cell(cell: Vector2i) -> void:
	grid.set_cell(cell, ArenaGrid.Cell.STONE)
	grid.set_flow(cell, Vector2i.ZERO)
	_blocks.erase_cell(cell)
	if _tree_fruit.has(cell):
		_tree_fruit[cell].queue_free()
		_tree_fruit.erase(cell)
		_tree_emptied.erase(cell)
	if _sea_cells.has(cell):
		for sprite: Sprite2D in _sea_cells[cell]:
			_water_sprites.erase(sprite)
			sprite.queue_free()
		_sea_cells.erase(cell)
	if _water_cells.has(cell):
		_water_sprites.erase(_water_cells[cell])
		_water_cells[cell].queue_free()
		_water_cells.erase(cell)


## Space: a meteor's hole, for the rest of the round.
func make_crater(cell: Vector2i) -> void:
	grid.set_cell(cell, ArenaGrid.Cell.CRATER)
	_floor.set_cell(cell, Tile.CRATER, Vector2i.ZERO)
	_burst(cell, ArenaTheme.rock_debris_color(_kind), 12)


func show_stone(cell: Vector2i) -> void:
	if grid.get_cell(cell) == ArenaGrid.Cell.STONE:
		_blocks.set_cell(cell, Tile.STONE, Vector2i.ZERO)


func stone_texture() -> Texture2D:
	return _theme_textures()[Tile.STONE]


func has_water() -> bool:
	return not _water_cells.is_empty()


func is_christmas() -> bool:
	return _christmas


func _theme_textures() -> Dictionary[Tile, Texture2D]:
	var themed := ArenaTheme.textures(_kind)
	return themed if not themed.is_empty() else TEXTURES


func _add_sea(cell: Vector2i, bridge: bool) -> void:
	var sprites: Array[Sprite2D] = []
	var sea := Sprite2D.new()
	sea.texture = SEA_TEXTURE
	sea.hframes = WATER_FRAMES
	sea.position = ArenaGrid.cell_to_world(cell)
	_water.add_child(sea)
	_water_sprites.append(sea)
	sprites.append(sea)
	if bridge:
		var planks := Sprite2D.new()
		planks.texture = BRIDGE_TEXTURE
		planks.position = sea.position
		_water.add_child(planks)
		sprites.append(planks)
	_sea_cells[cell] = sprites


func _burst(cell: Vector2i, color: Color, amount: int) -> void:
	var debris := CPUParticles2D.new()
	debris.position = ArenaGrid.cell_to_world(cell)
	debris.one_shot = true
	debris.explosiveness = 1.0
	debris.amount = amount
	debris.lifetime = 0.5
	debris.spread = 180.0
	debris.direction = Vector2.UP
	debris.initial_velocity_min = 90.0
	debris.initial_velocity_max = 220.0
	debris.gravity = Vector2(0.0, 500.0)
	debris.scale_amount_min = 4.0
	debris.scale_amount_max = 8.0
	debris.color = color
	debris.emitting = true
	debris.finished.connect(debris.queue_free)
	_effects.add_child(debris)


func _draw_rim_shadow() -> void:
	var cell := ArenaGrid.CELL_SIZE
	var inner := Rect2(Vector2.ONE * cell, PIXEL_SIZE - Vector2.ONE * 2.0 * cell)
	var clear := Color(RIM_SHADOW_COLOR, 0.0)
	var top := Vector2(0.0, RIM_SHADOW_TOP)
	var side := Vector2(RIM_SHADOW_SIDE, 0.0)
	var top_right := Vector2(inner.end.x, inner.position.y)
	var bottom_left := Vector2(inner.position.x, inner.end.y)
	_rim_shadow.draw_polygon([inner.position, top_right, top_right + top, inner.position + top],
			[RIM_SHADOW_COLOR, RIM_SHADOW_COLOR, clear, clear])
	_rim_shadow.draw_polygon([inner.position, inner.position + side, bottom_left + side, bottom_left],
			[RIM_SHADOW_COLOR, clear, clear, RIM_SHADOW_COLOR])
	_rim_shadow.draw_polygon([top_right - side, top_right, inner.end, inner.end - side],
			[clear, RIM_SHADOW_COLOR, RIM_SHADOW_COLOR, clear])


static func _wall_tile(cell: Vector2i) -> Tile:
	var left := cell.x == 0
	var right := cell.x == ArenaGrid.WIDTH - 1
	if cell.y == 0:
		return Tile.BORDER_TOP_LEFT if left else Tile.BORDER_TOP_RIGHT if right else Tile.BORDER_TOP
	if cell.y == ArenaGrid.HEIGHT - 1:
		return Tile.BORDER_BOTTOM_LEFT if left else Tile.BORDER_BOTTOM_RIGHT if right else Tile.BORDER_BOTTOM
	if left:
		return Tile.BORDER_LEFT
	if right:
		return Tile.BORDER_RIGHT
	return Tile.WALL


func _make_water(cell: Vector2i) -> Node2D:
	var flow := grid.flow(cell)
	var incoming := flow
	for direction: Vector2i in ArenaGrid.FLOWS:
		if direction != Vector2i.ZERO and grid.flow(cell - direction) == direction:
			incoming = direction
	var piece := 0 if flow.x != 0 else 1
	if incoming != flow:
		piece = 2
	if not ResourceLoader.exists(WATER_PATHS[piece]):
		var rect := ColorRect.new()
		rect.color = WATER_FALLBACK_COLOR
		rect.size = Vector2.ONE * ArenaGrid.CELL_SIZE
		rect.position = Vector2(cell) * ArenaGrid.CELL_SIZE
		var holder := Node2D.new()
		holder.add_child(rect)
		return holder
	var sprite := Sprite2D.new()
	sprite.texture = load(WATER_PATHS[piece]) as Texture2D
	sprite.hframes = WATER_FRAMES
	sprite.position = ArenaGrid.cell_to_world(cell)
	if piece == 2:
		# Unrotated: in right, out down (a clockwise turn); a counter-clockwise one is mirrored.
		sprite.flip_v = Vector2(incoming).rotated(PI / 2.0).round() != Vector2(flow)
		sprite.rotation = Vector2(incoming).angle()
	else:
		sprite.flip_h = flow == Vector2i.LEFT
		sprite.flip_v = flow == Vector2i.UP
	return sprite


static func _make_tile_set(map_kind: MapGen.Kind) -> TileSet:
	var tile_set := TileSet.new()
	var cell_size := int(ArenaGrid.CELL_SIZE)
	tile_set.tile_size = Vector2i(cell_size, cell_size)
	var textures: Dictionary[Tile, Texture2D] = TEXTURES.duplicate()
	for tile: Tile in OPTIONAL_PATHS:
		var path := OPTIONAL_PATHS[tile]
		textures[tile] = load(path) as Texture2D if ResourceLoader.exists(path) else TEXTURES[Tile.WALL]
	if not ArenaTheme.textures(map_kind).is_empty():
		textures = ArenaTheme.textures(map_kind).duplicate()
	for tile: Tile in textures:
		var source := TileSetAtlasSource.new()
		source.texture = textures[tile]
		source.texture_region_size = Vector2i(cell_size, cell_size)
		source.create_tile(Vector2i.ZERO)
		var plain := map_kind == MapGen.Kind.JUNGLE or map_kind == MapGen.Kind.RIVER
		if plain and FALLBACK_TINTS.has(tile) and not ResourceLoader.exists(OPTIONAL_PATHS[tile]):
			source.get_tile_data(Vector2i.ZERO, 0).modulate = FALLBACK_TINTS[tile]
		tile_set.add_source(source, tile)
	return tile_set
