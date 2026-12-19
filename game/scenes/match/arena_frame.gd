class_name ArenaFrame
extends Control


enum Layer { BACK, FRONT }

const OUTLINE := 3.0  # world pixels, same as the sprite outlines
# World pixels; tools/art draws the post at this size. It covers one side wall cell across
# and the half row shown down, so it lines up with the rim.
const POST_SIZE := Vector2(68.0, 36.0)
const POST_OUT := 4.0  # how far a post sticks out of the arena edge, world pixels
const SHADOW_SIZE := 10.0
const SHADOW_OFFSET := Vector2(0.0, 6.0)
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.4)
const INK := Color(0.169, 0.114, 0.18)
const POST := preload("res://assets/sprites/border_post.png")
const XMAS_POST := preload("res://assets/sprites/xmas_border_post.png")
const PIRATE_POST := preload("res://assets/sprites/pirate_border_post.png")
const ZOO_POST := preload("res://assets/sprites/zoo_border_post.png")
const REEF_POST := preload("res://assets/sprites/reef_border_post.png")
const SPACE_POST := preload("res://assets/sprites/space_border_post.png")

@export var layer := Layer.FRONT

var _arena_rect := Rect2()
var _zoom := 1.0
var _post: Texture2D = POST


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func place(arena_rect: Rect2, zoom: float) -> void:
	_arena_rect = arena_rect
	_zoom = zoom
	queue_redraw()


func set_map(map_kind: MapGen.Kind) -> void:
	match map_kind:
		MapGen.Kind.CHRISTMAS:
			_post = XMAS_POST
		MapGen.Kind.PIRATE:
			_post = PIRATE_POST
		MapGen.Kind.ZOO:
			_post = ZOO_POST
		MapGen.Kind.REEF:
			_post = REEF_POST
		MapGen.Kind.SPACE:
			_post = SPACE_POST
		_:
			_post = POST
	queue_redraw()


func _draw() -> void:
	if _arena_rect.size == Vector2.ZERO:
		return
	if layer == Layer.BACK:
		_draw_shadow()
	else:
		_draw_front()


func _draw_shadow() -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = INK
	box.shadow_color = SHADOW_COLOR
	box.shadow_size = roundi(SHADOW_SIZE * _zoom)
	box.shadow_offset = SHADOW_OFFSET * _zoom
	draw_style_box(box, _arena_rect.grow(OUTLINE * _zoom))


func _draw_front() -> void:
	var width := OUTLINE * _zoom
	draw_rect(_arena_rect.grow(width / 2.0), INK, false, width)
	var texture := _post
	var size := POST_SIZE * _zoom
	var out := Vector2.ONE * POST_OUT * _zoom
	var near := _arena_rect.position - out
	var far := _arena_rect.end + out - size
	for corner: Vector2 in [near, Vector2(far.x, near.y), Vector2(near.x, far.y), far]:
		draw_texture_rect(texture, Rect2(corner.round(), size.round()), false)
