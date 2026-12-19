class_name SpaceView
extends Node2D
## Space: the glowing teleport pads (one colour per pair), the satellites' dotted lanes and the satellites,
## meteor warnings (a pulsing target, then the falling rock) and the flashes of teleports and impacts.

const PAD_TEXTURES: Array[Texture2D] = [
	preload("res://assets/sprites/space_pad_0.png"),
	preload("res://assets/sprites/space_pad_1.png"),
]
const SATELLITE_TEXTURE := preload("res://assets/sprites/space_satellite.png")
const METEOR_TEXTURE := preload("res://assets/sprites/space_meteor.png")
const PAD_COLORS: Array[Color] = [Color(1.0, 0.35, 0.85), Color(0.3, 0.95, 1.0)]
const PAD_GLOW_RADIUS := 30.0
const PAD_GLOW_HZ := 1.2
const PAD_GLOW_MIN := 0.15
const PAD_GLOW_MAX := 0.4
const LANE_DOT_COLOR := Color(1.0, 0.85, 0.3, 0.7)
const LANE_DOT_RADIUS := 4.0
const LANE_DOTS_PER_CELL := 2
const SATELLITE_BOB := 3.0
const SATELLITE_BOB_HZ := 0.8
const SATELLITE_LIFT := Vector2(0.0, -10.0)
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.3)
const SHADOW_SIZE := Vector2(44.0, 14.0)
const FLY_OFF_TIME := 1.2
const FLY_OFF_HEIGHT := 4.0 * ArenaGrid.CELL_SIZE
const TARGET_COLOR := Color(1.0, 0.3, 0.15)
const TARGET_RADIUS := 26.0
const TARGET_WIDTH := 6.0
const TARGET_BLINK_HZ := 4.0
const FALL_TIME := 0.6
const FALL_FROM := Vector2(3.0, -6.0) * ArenaGrid.CELL_SIZE
const TRAIL_COLOR := Color(1.0, 0.7, 0.25, 0.7)
const TRAIL_LENGTH := 1.6 * ArenaGrid.CELL_SIZE
const TRAIL_WIDTH := 14.0
const FLASH_TIME := 0.35
const FLASH_RADIUS := 40.0
const JUMP_MIN := 2.5 * ArenaGrid.CELL_SIZE
const ARC_POINTS := 32

var _state: MatchState
var _time := 0.0
var _sudden_death_at := INF
var _anim := 0.0
var _running := false
var _satellites: Array[Sprite2D] = []
var _sky := Node2D.new()
var _flashes: Array[Flash] = []
var _last_positions: Dictionary[int, Vector2] = {}


class Flash:
	extends RefCounted
	var at := Vector2.ZERO
	var color := Color.WHITE
	var left := FLASH_TIME


func _ready() -> void:
	for _index: int in Space.max_satellites():
		var satellite := Sprite2D.new()
		satellite.texture = SATELLITE_TEXTURE
		satellite.z_index = 1
		add_child(satellite)
		_satellites.append(satellite)
	_sky.z_index = 1
	_sky.draw.connect(_draw_sky)
	add_child(_sky)
	reset(false)


func setup(state: MatchState) -> void:
	_state = state


func reset(on: bool) -> void:
	visible = on
	_running = on
	_time = 0.0
	_sudden_death_at = INF
	_flashes.clear()
	_last_positions.clear()
	_place_satellite()
	queue_redraw()
	_sky.queue_redraw()


func stop() -> void:
	_running = false


func advance(time: float, sudden_death_at: float) -> void:
	_time = time
	_sudden_death_at = sudden_death_at
	_place_satellite()


func show_meteor(_index: int, _cell: Vector2i) -> void:
	_sky.queue_redraw()


func meteor_landed(cell: Vector2i) -> void:
	_flash(ArenaGrid.cell_to_world(cell), TARGET_COLOR)
	_burst(ArenaGrid.cell_to_world(cell))


func _process(delta: float) -> void:
	if not visible:
		return
	_anim += delta
	for flash: Flash in _flashes.duplicate():
		flash.left -= delta
		if flash.left <= 0.0:
			_flashes.erase(flash)
	if _running:
		_spot_teleports()
	_place_satellite()
	queue_redraw()
	_sky.queue_redraw()


## A monkey that jumped from one pad to its twin, as drawn on this phone: flash both pads.
func _spot_teleports() -> void:
	for peer_id: int in _state.players:
		var player := _state.players[peer_id]
		if not player.alive:
			_last_positions.erase(peer_id)
			continue
		var before: Vector2 = _last_positions.get(peer_id, player.position)
		_last_positions[peer_id] = player.position
		if before.distance_to(player.position) < JUMP_MIN:
			continue
		var from := ArenaGrid.world_to_cell(before)
		var to := ArenaGrid.world_to_cell(player.position)
		if _state.arena.grid.pad_exit(from) == to:
			var color := PAD_COLORS[Space.pair_of(_state.arena.grid.layout, from)]
			_flash(ArenaGrid.cell_to_world(from), color)
			_flash(ArenaGrid.cell_to_world(to), color)
			Audio.play("teleport", 0.05, _state.pan_at(player.position))


func _place_satellite() -> void:
	var lanes: Array[Space.Lane] = []
	if _state != null and _state.arena != null:
		lanes = Space.lanes(_state.arena.grid.layout)
	var gone := _time - _sudden_death_at
	var lift := 0.0
	if gone > 0.0:
		lift = FLY_OFF_HEIGHT * pow(gone / FLY_OFF_TIME, 2.0)
	for index: int in _satellites.size():
		var satellite := _satellites[index]
		satellite.visible = visible and gone < FLY_OFF_TIME and index < lanes.size()
		if not satellite.visible:
			continue
		var bob := sin(_anim * TAU * SATELLITE_BOB_HZ + index * PI) * SATELLITE_BOB
		satellite.position = lanes[index].position(minf(_time, _sudden_death_at)) + SATELLITE_LIFT \
				+ Vector2(0.0, bob - lift)
		satellite.modulate.a = clampf(1.0 - gone / FLY_OFF_TIME, 0.0, 1.0)


func _draw() -> void:
	if _state == null or _state.arena == null:
		return
	var grid := _state.arena.grid
	if Space.satellite_flies(_time, _sudden_death_at):
		for lane: Space.Lane in Space.lanes(grid.layout):
			_draw_lane(lane, grid)
	var pads := Space.pads(grid.layout)
	for index: int in pads.size():
		var cell := pads[index]
		if grid.get_cell(cell) != ArenaGrid.Cell.FLOOR:
			continue
		var centre := ArenaGrid.cell_to_world(cell)
		var color := PAD_COLORS[index / 2]
		var pulse := 0.5 + 0.5 * sin(_anim * TAU * PAD_GLOW_HZ + index)
		draw_circle(centre, PAD_GLOW_RADIUS, Color(color, lerpf(PAD_GLOW_MIN, PAD_GLOW_MAX, pulse)))
		draw_texture(PAD_TEXTURES[index / 2], centre - PAD_TEXTURES[index / 2].get_size() / 2.0)
	for index: int in _state.meteors:
		var centre := ArenaGrid.cell_to_world(_state.meteors[index])
		var blink := 0.5 + 0.5 * sin(_anim * TAU * TARGET_BLINK_HZ)
		var near := clampf(1.0 - (Space.meteor_time(index) - _time) / Tuning.METEOR_WARNING, 0.0, 1.0)
		draw_circle(centre, TARGET_RADIUS * (0.6 + 0.4 * near), Color(TARGET_COLOR, 0.3 + 0.3 * blink))
		draw_arc(centre, TARGET_RADIUS, 0.0, TAU, ARC_POINTS, Color(TARGET_COLOR, 0.6 + 0.4 * blink), TARGET_WIDTH)
		var arm := TARGET_RADIUS * 0.55
		draw_line(centre - Vector2(arm, 0.0), centre + Vector2(arm, 0.0), Color(TARGET_COLOR, 0.8), TARGET_WIDTH)
		draw_line(centre - Vector2(0.0, arm), centre + Vector2(0.0, arm), Color(TARGET_COLOR, 0.8), TARGET_WIDTH)


func _draw_lane(lane: Space.Lane, grid: ArenaGrid) -> void:
	for cell: Vector2i in lane.cells():
		if grid.get_cell(cell) != ArenaGrid.Cell.FLOOR:
			continue
		for dot: int in LANE_DOTS_PER_CELL:
			var at := ArenaGrid.cell_to_world(cell) \
					+ Vector2(lane.direction()) * ((dot + 0.5) / LANE_DOTS_PER_CELL - 0.5) * ArenaGrid.CELL_SIZE
			draw_circle(at, LANE_DOT_RADIUS, LANE_DOT_COLOR)
	var shadow := lane.position(_time) + Vector2(0.0, ArenaGrid.CELL_SIZE * 0.3)
	draw_set_transform(shadow, 0.0, Vector2(1.0, SHADOW_SIZE.y / SHADOW_SIZE.x))
	draw_circle(Vector2.ZERO, SHADOW_SIZE.x / 2.0, SHADOW_COLOR)
	draw_set_transform(Vector2.ZERO)


func _draw_sky() -> void:
	if _state == null:
		return
	for index: int in _state.meteors:
		var left := Space.meteor_time(index) - _time
		if left > FALL_TIME or left < 0.0:
			continue
		var target := ArenaGrid.cell_to_world(_state.meteors[index])
		var at := target + FALL_FROM * (left / FALL_TIME)
		var tail := at + FALL_FROM.normalized() * TRAIL_LENGTH
		_sky.draw_line(tail, at, Color(TRAIL_COLOR, 0.0), TRAIL_WIDTH * 0.4)
		_sky.draw_line(tail.lerp(at, 0.4), at, TRAIL_COLOR, TRAIL_WIDTH)
		_sky.draw_texture(METEOR_TEXTURE, at - METEOR_TEXTURE.get_size() / 2.0)
	for flash: Flash in _flashes:
		var share := flash.left / FLASH_TIME
		_sky.draw_circle(flash.at, FLASH_RADIUS * (1.4 - 0.4 * share), Color(flash.color, 0.55 * share))
		_sky.draw_circle(flash.at, FLASH_RADIUS * 0.5 * share, Color(1.0, 1.0, 1.0, 0.8 * share))


func _flash(at: Vector2, color: Color) -> void:
	var flash := Flash.new()
	flash.at = at
	flash.color = color
	_flashes.append(flash)


func _burst(at: Vector2) -> void:
	var debris := CPUParticles2D.new()
	debris.position = at
	debris.z_index = 1
	debris.one_shot = true
	debris.explosiveness = 1.0
	debris.amount = 16
	debris.lifetime = 0.6
	debris.spread = 180.0
	debris.direction = Vector2.UP
	debris.initial_velocity_min = 100.0
	debris.initial_velocity_max = 260.0
	debris.gravity = Vector2(0.0, 500.0)
	debris.scale_amount_min = 4.0
	debris.scale_amount_max = 9.0
	debris.color = Color(0.85, 0.45, 0.25)
	debris.emitting = true
	debris.finished.connect(debris.queue_free)
	add_child(debris)
