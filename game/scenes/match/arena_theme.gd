class_name ArenaTheme
extends RefCounted
## The look of each map: tile textures, tree fruit and debris colours. Jungle and River use Arena's own.

const XMAS_TEXTURES: Dictionary[Arena.Tile, Texture2D] = {
	Arena.Tile.FLOOR: preload("res://assets/sprites/xmas_floor.png"),
	Arena.Tile.FLOOR_ALT: preload("res://assets/sprites/xmas_floor_alt.png"),
	Arena.Tile.BORDER_TOP: preload("res://assets/sprites/xmas_border_top.png"),
	Arena.Tile.BORDER_BOTTOM: preload("res://assets/sprites/xmas_border_bottom.png"),
	Arena.Tile.BORDER_LEFT: preload("res://assets/sprites/xmas_border_left.png"),
	Arena.Tile.BORDER_RIGHT: preload("res://assets/sprites/xmas_border_right.png"),
	Arena.Tile.BORDER_TOP_LEFT: preload("res://assets/sprites/xmas_border_top_left.png"),
	Arena.Tile.BORDER_TOP_RIGHT: preload("res://assets/sprites/xmas_border_top_right.png"),
	Arena.Tile.BORDER_BOTTOM_LEFT: preload("res://assets/sprites/xmas_border_bottom_left.png"),
	Arena.Tile.BORDER_BOTTOM_RIGHT: preload("res://assets/sprites/xmas_border_bottom_right.png"),
	Arena.Tile.WALL: preload("res://assets/sprites/xmas_border.png"),
	Arena.Tile.BRICK: preload("res://assets/sprites/xmas_brick_0.png"),
	Arena.Tile.BRICK_B: preload("res://assets/sprites/xmas_brick_1.png"),
	Arena.Tile.BRICK_C: preload("res://assets/sprites/xmas_brick_2.png"),
	Arena.Tile.BRICK_D: preload("res://assets/sprites/xmas_brick_3.png"),
	Arena.Tile.ROCK: preload("res://assets/sprites/xmas_rock_0.png"),
	Arena.Tile.ROCK_B: preload("res://assets/sprites/xmas_rock_1.png"),
	Arena.Tile.TREE: preload("res://assets/sprites/xmas_tree_base.png"),
	Arena.Tile.TREE_EMPTY: preload("res://assets/sprites/xmas_tree_base.png"),
	Arena.Tile.STONE: preload("res://assets/sprites/xmas_ice_block.png"),
	Arena.Tile.ICE: preload("res://assets/sprites/xmas_ice.png"),
	Arena.Tile.ICE_ALT: preload("res://assets/sprites/xmas_ice_alt.png"),
}
const PIRATE_TEXTURES: Dictionary[Arena.Tile, Texture2D] = {
	Arena.Tile.FLOOR: preload("res://assets/sprites/pirate_floor.png"),
	Arena.Tile.FLOOR_ALT: preload("res://assets/sprites/pirate_floor_alt.png"),
	Arena.Tile.BORDER_TOP: preload("res://assets/sprites/pirate_border_top.png"),
	Arena.Tile.BORDER_BOTTOM: preload("res://assets/sprites/pirate_border_bottom.png"),
	Arena.Tile.BORDER_LEFT: preload("res://assets/sprites/pirate_border_left.png"),
	Arena.Tile.BORDER_RIGHT: preload("res://assets/sprites/pirate_border_right.png"),
	Arena.Tile.BORDER_TOP_LEFT: preload("res://assets/sprites/pirate_border_top_left.png"),
	Arena.Tile.BORDER_TOP_RIGHT: preload("res://assets/sprites/pirate_border_top_right.png"),
	Arena.Tile.BORDER_BOTTOM_LEFT: preload("res://assets/sprites/pirate_border_bottom_left.png"),
	Arena.Tile.BORDER_BOTTOM_RIGHT: preload("res://assets/sprites/pirate_border_bottom_right.png"),
	Arena.Tile.WALL: preload("res://assets/sprites/wall.png"),
	Arena.Tile.BRICK: preload("res://assets/sprites/pirate_brick_0.png"),
	Arena.Tile.BRICK_B: preload("res://assets/sprites/pirate_brick_1.png"),
	Arena.Tile.ROCK: preload("res://assets/sprites/pirate_rock_0.png"),
	Arena.Tile.ROCK_B: preload("res://assets/sprites/pirate_rock_1.png"),
	Arena.Tile.TREE: preload("res://assets/sprites/pirate_chest_base.png"),
	Arena.Tile.TREE_EMPTY: preload("res://assets/sprites/pirate_chest_base.png"),
	Arena.Tile.STONE: preload("res://assets/sprites/stone_block.png"),
}
const ZOO_TEXTURES: Dictionary[Arena.Tile, Texture2D] = {
	Arena.Tile.FLOOR: preload("res://assets/sprites/zoo_floor.png"),
	Arena.Tile.FLOOR_ALT: preload("res://assets/sprites/zoo_floor_alt.png"),
	Arena.Tile.BORDER_TOP: preload("res://assets/sprites/zoo_border_top.png"),
	Arena.Tile.BORDER_BOTTOM: preload("res://assets/sprites/zoo_border_bottom.png"),
	Arena.Tile.BORDER_LEFT: preload("res://assets/sprites/zoo_border_left.png"),
	Arena.Tile.BORDER_RIGHT: preload("res://assets/sprites/zoo_border_right.png"),
	Arena.Tile.BORDER_TOP_LEFT: preload("res://assets/sprites/zoo_border_top_left.png"),
	Arena.Tile.BORDER_TOP_RIGHT: preload("res://assets/sprites/zoo_border_top_right.png"),
	Arena.Tile.BORDER_BOTTOM_LEFT: preload("res://assets/sprites/zoo_border_bottom_left.png"),
	Arena.Tile.BORDER_BOTTOM_RIGHT: preload("res://assets/sprites/zoo_border_bottom_right.png"),
	Arena.Tile.WALL: preload("res://assets/sprites/wall.png"),
	Arena.Tile.BRICK: preload("res://assets/sprites/zoo_brick_0.png"),
	Arena.Tile.BRICK_B: preload("res://assets/sprites/zoo_brick_1.png"),
	Arena.Tile.ROCK: preload("res://assets/sprites/zoo_rock_0.png"),
	Arena.Tile.ROCK_B: preload("res://assets/sprites/rock.png"),
	Arena.Tile.TREE: preload("res://assets/sprites/banana_tree_base.png"),
	Arena.Tile.TREE_EMPTY: preload("res://assets/sprites/banana_tree_base.png"),
	Arena.Tile.STONE: preload("res://assets/sprites/stone_block.png"),
}
const REEF_TEXTURES: Dictionary[Arena.Tile, Texture2D] = {
	Arena.Tile.FLOOR: preload("res://assets/sprites/reef_floor.png"),
	Arena.Tile.FLOOR_ALT: preload("res://assets/sprites/reef_floor_alt.png"),
	Arena.Tile.BORDER_TOP: preload("res://assets/sprites/reef_border_top.png"),
	Arena.Tile.BORDER_BOTTOM: preload("res://assets/sprites/reef_border_bottom.png"),
	Arena.Tile.BORDER_LEFT: preload("res://assets/sprites/reef_border_left.png"),
	Arena.Tile.BORDER_RIGHT: preload("res://assets/sprites/reef_border_right.png"),
	Arena.Tile.BORDER_TOP_LEFT: preload("res://assets/sprites/reef_border_top_left.png"),
	Arena.Tile.BORDER_TOP_RIGHT: preload("res://assets/sprites/reef_border_top_right.png"),
	Arena.Tile.BORDER_BOTTOM_LEFT: preload("res://assets/sprites/reef_border_bottom_left.png"),
	Arena.Tile.BORDER_BOTTOM_RIGHT: preload("res://assets/sprites/reef_border_bottom_right.png"),
	Arena.Tile.WALL: preload("res://assets/sprites/wall.png"),
	Arena.Tile.BRICK: preload("res://assets/sprites/reef_brick_0.png"),
	Arena.Tile.BRICK_B: preload("res://assets/sprites/reef_brick_1.png"),
	Arena.Tile.ROCK: preload("res://assets/sprites/reef_rock_0.png"),
	Arena.Tile.ROCK_B: preload("res://assets/sprites/reef_rock_1.png"),
	Arena.Tile.TREE: preload("res://assets/sprites/reef_clam.png"),
	Arena.Tile.TREE_EMPTY: preload("res://assets/sprites/reef_clam.png"),
	Arena.Tile.STONE: preload("res://assets/sprites/stone_block.png"),
}
const SPACE_TEXTURES: Dictionary[Arena.Tile, Texture2D] = {
	Arena.Tile.FLOOR: preload("res://assets/sprites/space_floor.png"),
	Arena.Tile.FLOOR_ALT: preload("res://assets/sprites/space_floor_alt.png"),
	Arena.Tile.BORDER_TOP: preload("res://assets/sprites/space_border_top.png"),
	Arena.Tile.BORDER_BOTTOM: preload("res://assets/sprites/space_border_bottom.png"),
	Arena.Tile.BORDER_LEFT: preload("res://assets/sprites/space_border_left.png"),
	Arena.Tile.BORDER_RIGHT: preload("res://assets/sprites/space_border_right.png"),
	Arena.Tile.BORDER_TOP_LEFT: preload("res://assets/sprites/space_border_top_left.png"),
	Arena.Tile.BORDER_TOP_RIGHT: preload("res://assets/sprites/space_border_top_right.png"),
	Arena.Tile.BORDER_BOTTOM_LEFT: preload("res://assets/sprites/space_border_bottom_left.png"),
	Arena.Tile.BORDER_BOTTOM_RIGHT: preload("res://assets/sprites/space_border_bottom_right.png"),
	Arena.Tile.WALL: preload("res://assets/sprites/wall.png"),
	Arena.Tile.BRICK: preload("res://assets/sprites/space_brick_0.png"),
	Arena.Tile.BRICK_B: preload("res://assets/sprites/space_brick_1.png"),
	Arena.Tile.ROCK: preload("res://assets/sprites/space_rock_0.png"),
	Arena.Tile.ROCK_B: preload("res://assets/sprites/space_rock_1.png"),
	Arena.Tile.TREE: preload("res://assets/sprites/space_crystal.png"),
	Arena.Tile.TREE_EMPTY: preload("res://assets/sprites/space_crystal.png"),
	Arena.Tile.STONE: preload("res://assets/sprites/stone_block.png"),
	Arena.Tile.CRATER: preload("res://assets/sprites/space_crater.png"),
}
const FRUIT_TEXTURE := preload("res://assets/sprites/banana_tree_fruit.png")
const XMAS_FRUIT_TEXTURE := preload("res://assets/sprites/xmas_tree_fruit.png")
const PIRATE_FRUIT_TEXTURE := preload("res://assets/sprites/pirate_chest_fruit.png")
const REEF_FRUIT_TEXTURE := preload("res://assets/sprites/reef_pearl.png")
const SPACE_FRUIT_TEXTURE := preload("res://assets/sprites/space_star.png")
const BANANA_COLOR := Color(1.0, 0.87, 0.2)
const XMAS_TREE_COLOR := Color(1.0, 0.8, 0.25)
const PIRATE_GOLD_COLOR := Color(1.0, 0.82, 0.25)
const PEARL_COLOR := Color(1.0, 0.97, 0.95)
const STAR_COLOR := Color(1.0, 0.92, 0.4)
const BRICK_DEBRIS_COLOR := Color(0.78, 0.47, 0.2)
const XMAS_BRICK_DEBRIS_COLOR := Color(0.9, 0.3, 0.3)
const REEF_BRICK_DEBRIS_COLOR := Color(1.0, 0.54, 0.45)
const ROCK_DEBRIS_COLOR := Color(0.6, 0.6, 0.62)
const XMAS_ROCK_DEBRIS_COLOR := Color(0.9, 0.95, 1.0)
const REEF_ROCK_DEBRIS_COLOR := Color(0.43, 0.49, 0.61)
const SPACE_BRICK_DEBRIS_COLOR := Color(0.95, 0.6, 0.25)
const SPACE_ROCK_DEBRIS_COLOR := Color(0.6, 0.5, 0.55)


## Empty for the maps that use Arena.TEXTURES.
static func textures(kind: MapGen.Kind) -> Dictionary[Arena.Tile, Texture2D]:
	match kind:
		MapGen.Kind.CHRISTMAS:
			return XMAS_TEXTURES
		MapGen.Kind.PIRATE:
			return PIRATE_TEXTURES
		MapGen.Kind.ZOO:
			return ZOO_TEXTURES
		MapGen.Kind.REEF:
			return REEF_TEXTURES
		MapGen.Kind.SPACE:
			return SPACE_TEXTURES
	return {}


static func fruit_texture(kind: MapGen.Kind) -> Texture2D:
	match kind:
		MapGen.Kind.CHRISTMAS:
			return XMAS_FRUIT_TEXTURE
		MapGen.Kind.PIRATE:
			return PIRATE_FRUIT_TEXTURE
		MapGen.Kind.REEF:
			return REEF_FRUIT_TEXTURE
		MapGen.Kind.SPACE:
			return SPACE_FRUIT_TEXTURE
	return FRUIT_TEXTURE


static func fruit_color(kind: MapGen.Kind) -> Color:
	match kind:
		MapGen.Kind.CHRISTMAS:
			return XMAS_TREE_COLOR
		MapGen.Kind.PIRATE:
			return PIRATE_GOLD_COLOR
		MapGen.Kind.REEF:
			return PEARL_COLOR
		MapGen.Kind.SPACE:
			return STAR_COLOR
	return BANANA_COLOR


static func brick_debris_color(kind: MapGen.Kind) -> Color:
	match kind:
		MapGen.Kind.CHRISTMAS:
			return XMAS_BRICK_DEBRIS_COLOR
		MapGen.Kind.REEF:
			return REEF_BRICK_DEBRIS_COLOR
		MapGen.Kind.SPACE:
			return SPACE_BRICK_DEBRIS_COLOR
	return BRICK_DEBRIS_COLOR


static func rock_debris_color(kind: MapGen.Kind) -> Color:
	match kind:
		MapGen.Kind.CHRISTMAS:
			return XMAS_ROCK_DEBRIS_COLOR
		MapGen.Kind.REEF:
			return REEF_ROCK_DEBRIS_COLOR
		MapGen.Kind.SPACE:
			return SPACE_ROCK_DEBRIS_COLOR
	return ROCK_DEBRIS_COLOR


## Chests, clams and crystals stand still; trees sway.
static func sways(kind: MapGen.Kind) -> bool:
	return kind != MapGen.Kind.PIRATE and kind != MapGen.Kind.REEF and kind != MapGen.Kind.SPACE
