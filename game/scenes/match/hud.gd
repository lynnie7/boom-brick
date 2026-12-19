class_name Hud
extends Control

signal leave_confirmed()
signal leave_dialog_toggled(open: bool)
signal hold_pressed()
## The system safe-area insets changed (e.g. a 180 degree rotation); the owner must re-run its layout.
signal safe_area_changed()

const COUNTED_STATS: Array[PowerUp.Kind] = [PowerUp.Kind.BOMB, PowerUp.Kind.FLAME, PowerUp.Kind.SPEED]
const GEAR: Array[PowerUp.Kind] = [PowerUp.Kind.GLOVE, PowerUp.Kind.SKATE]
const STAT_ICON_SIZE := 34.0
const GEAR_MISSING := Color(0.45, 0.45, 0.45, 0.35)
const BADGE_SIZE := 44.0
const MAX_PANEL_WIDTH := 240.0
const DEAD_ALPHA := 0.4
const GOLD := Color(1.0, 0.82, 0.25)
const HOLD_FILL := Color(1.0, 0.82, 0.25, 0.45)
const ALERT := Color(1.0, 0.32, 0.25)
const TIMER_FONT_SIZE := 28
const TIMER_PULSE := 0.25
const SAFE_AREA_POLL := 0.5
const SUDDEN_DEATH_TEXT := "SUDDEN DEATH"
const AWAY_TEXT := "  (away)"
const AWAY_COLOR := Color(0.75, 0.75, 0.75)
const TAG_FONT_SIZE := 46
const FEED_LINES := 3
const FEED_TIME := 7.0
## Lines never leave closer together than this, so a busy feed empties one line at a time.
const FEED_GAP := FEED_TIME / 2.0
const FEED_FADE := 0.4
const FEED_FONT_SIZE := 18
const FEED_ICON_SIZE := 24.0
const FEED_BACK := Color(0.05, 0.12, 0.07, 0.75)
const FEED_MINE_BORDER := 2
const DEATH_FONT_SIZE := 20
const CHAIN_MAX_OWNERS := 4
const CAUSE_NAMES: Dictionary[MatchRecord.Cause, String] = {
	MatchRecord.Cause.BOMB: "bomb",
	MatchRecord.Cause.MINE: "mine",
	MatchRecord.Cause.PINEAPPLE: "pineapple",
	MatchRecord.Cause.HAMMER: "hammer",
	MatchRecord.Cause.CANNON: "cannon",
	MatchRecord.Cause.WALL: "walls",
	MatchRecord.Cause.DROWN: "sea",
	MatchRecord.Cause.TRAP: "trap",
	MatchRecord.Cause.METEOR: "meteor",
}
const CAUSE_ICONS: Dictionary[MatchRecord.Cause, Texture2D] = {
	MatchRecord.Cause.BOMB: preload("res://assets/sprites/bomb.png"),
	MatchRecord.Cause.MINE: preload("res://assets/sprites/powerup_mine.png"),
	MatchRecord.Cause.PINEAPPLE: preload("res://assets/sprites/powerup_pineapple.png"),
	MatchRecord.Cause.HAMMER: preload("res://assets/sprites/powerup_hammer.png"),
	MatchRecord.Cause.CANNON: preload("res://assets/sprites/pirate_cannon.png"),
	MatchRecord.Cause.WALL: preload("res://assets/sprites/stone_block.png"),
	MatchRecord.Cause.DROWN: preload("res://assets/sprites/reef_bubble.png"),
	MatchRecord.Cause.METEOR: preload("res://assets/sprites/space_meteor.png"),
}

var _target_score := 3
var _rows: Dictionary[int, Control] = {}
var _row_stars: Dictionary[int, ScorePips] = {}
var _row_crosses: Dictionary[int, CrossMark] = {}
var _stat_labels: Array[Label] = []
var _stat_icons: Dictionary[PowerUp.Kind, TextureRect] = {}
var _item_icon: TextureRect
var _item_label: Label
var _banner_tween: Tween
var _scoreboard_tween: Tween
var _controls_wanted := false
var _timer_panel := PanelContainer.new()
var _timer_label := Label.new()
var _timer_anchor := Vector2.ZERO
var _timer_top := 0.0
var _timer_alert := false
var _timer_beat := 0.0
var _safe_poll := 0.0
var _announced_insets := Vector4.ZERO
var _notice := Label.new()
var _host_away_left := 0.0
var _hold_button := Button.new()
var _hold_label := Label.new()
var _hold_mask := Panel.new()
var _hold_fill := ColorRect.new()
var _hold_text := Label.new()
var _hold_total := 0.0
var _hold_elapsed := 0.0
var _holding := false
var _tag := Label.new()
var _feed := VBoxContainer.new()
var _feed_shown := false
var _feed_margin := 0.0
var _feed_queue: Array[Control] = []
var _feed_clock := 0.0
var _feed_last_out := 0.0
var _death_text := RichTextLabel.new()

@onready var _players_panel: PanelContainer = %PlayersPanel
@onready var _player_list: BoxContainer = %PlayerList
@onready var _stats_panel: PanelContainer = %StatsPanel
@onready var _round_label: Label = %RoundLabel
@onready var _stats_box: BoxContainer = %StatsBox
@onready var _stats_list: BoxContainer = %StatsList
@onready var _overlay: Control = %Overlay
@onready var _big_label: Label = %BigLabel
@onready var _band: ColorRect = %Band
@onready var _scoreboard: Control = %Scoreboard
@onready var _scoreboard_rows: VBoxContainer = %ScoreboardRows
@onready var _leave_dialog: Control = %LeaveDialog
@onready var _stay_button: Button = %StayButton
@onready var _leave_button: Button = %LeaveButton
@onready var _hint: Label = %Hint
@onready var _pause_button: Button = %PauseButton
@onready var _touch_controls: TouchControls = %TouchControls
@onready var _leave_title: Label = $LeaveDialog/Center/Panel/VBox/Title
@onready var _scoreboard_box: VBoxContainer = $Overlay/Scoreboard/Panel/VBox


func _ready() -> void:
	_stay_button.pressed.connect(close_leave_dialog)
	_leave_button.pressed.connect(leave_confirmed.emit)
	_pause_button.pressed.connect(open_leave_dialog)
	_pause_button.visible = _touch_controls.visible
	_hint.visible = not _touch_controls.visible
	if Net.solo:
		_leave_title.text = "Paused"
		_stay_button.text = "Resume"
	else:
		_pause_button.text = "Leave"
		_hint.text = "Esc: leave"
		var note := Label.new()
		note.text = "The match keeps running."
		note.theme_type_variation = &"HintLabel"
		note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_leave_title.add_sibling(note)
	if Net.solo:
		_hint.text = "Esc: pause"
	_make_hold_controls()
	_make_notice()
	for kind: PowerUp.Kind in COUNTED_STATS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_stat_icons[kind] = _make_stat_icon(kind)
		row.add_child(_stat_icons[kind])
		var label := Label.new()
		label.add_theme_font_size_override("font_size", 26)
		row.add_child(label)
		_stats_list.add_child(row)
		_stat_labels.append(label)
	var gear_row := HBoxContainer.new()
	gear_row.add_theme_constant_override("separation", 8)
	for kind: PowerUp.Kind in GEAR:
		var picture := _make_stat_icon(kind)
		picture.modulate = GEAR_MISSING
		gear_row.add_child(picture)
		_stat_icons[kind] = picture
	_stats_list.add_child(gear_row)
	var item_row := HBoxContainer.new()
	item_row.add_theme_constant_override("separation", 8)
	_item_icon = _make_stat_icon(PowerUp.Kind.BLOWGUN)
	item_row.add_child(_item_icon)
	_item_label = Label.new()
	_item_label.add_theme_font_size_override("font_size", 26)
	item_row.add_child(_item_label)
	_stats_list.add_child(item_row)
	_make_timer()
	_make_tag()
	_make_feed()
	_make_death_line()
	_big_label.hide()
	_scoreboard.hide()
	_leave_dialog.hide()
	_update_controls()


func _process(delta: float) -> void:
	_feed_clock += delta
	if _hold_button.visible and not _holding and _hold_total > 0.0:
		_hold_elapsed = minf(_hold_elapsed + delta, _hold_total)
		_place_hold_fill()
	if _notice.visible and _host_away_left > 0.0:
		_host_away_left = maxf(_host_away_left - delta / maxf(Engine.time_scale, 0.01), 0.0)
		_show_host_away_text()
	_safe_poll += delta
	if _safe_poll < SAFE_AREA_POLL:
		return
	_safe_poll = 0.0
	var fresh := ScreenSafe.read_fresh(self)
	if fresh != _announced_insets:
		_announced_insets = fresh
		_touch_controls.refresh_layout()
		safe_area_changed.emit()


func place(arena_rect: Rect2, side_mode: bool, safe: Rect2, margin: float) -> void:
	_player_list.vertical = side_mode
	_stats_box.vertical = side_mode
	_stats_list.vertical = side_mode
	var corner := ScreenSafe.CORNER
	if side_mode:
		var left_gutter := arena_rect.position.x - safe.position.x
		var right_gutter := safe.end.x - arena_rect.end.x
		var left_width := clampf(left_gutter - 2.0 * margin, 0.0, MAX_PANEL_WIDTH)
		var right_width := clampf(right_gutter - 2.0 * margin, 0.0, MAX_PANEL_WIDTH)
		_players_panel.size = Vector2(left_width, 0.0)
		_stats_panel.size = Vector2(right_width, 0.0)
		var left_x := safe.position.x + (left_gutter - _players_panel.size.x) / 2.0
		var right_x := arena_rect.end.x + (right_gutter - _stats_panel.size.x) / 2.0
		_players_panel.position = Vector2(left_x, safe.position.y + corner).round()
		_stats_panel.position = Vector2(right_x, safe.position.y + corner).round()
	else:
		var left := maxf(arena_rect.position.x, safe.position.x + corner)
		var width := minf(arena_rect.end.x, safe.end.x - corner) - left
		_players_panel.size = Vector2(width, 0.0)
		_stats_panel.size = Vector2(width, 0.0)
		_players_panel.position = Vector2(left, safe.position.y + margin).round()
		_stats_panel.position = Vector2(left, safe.end.y - margin - _stats_panel.size.y).round()
	_overlay.position = arena_rect.position
	_overlay.size = arena_rect.size
	_feed_shown = side_mode
	_feed_margin = margin
	_place_feed()
	var strip := arena_rect.size.y / (ArenaGrid.HEIGHT - 1) / 2.0
	_timer_anchor = Vector2(arena_rect.get_center().x, arena_rect.position.y + strip / 2.0)
	_timer_top = safe.position.y + margin / 2.0
	_place_timer()


func set_players(ids: Array[int], local_id: int, target_score: int) -> void:
	_target_score = target_score
	for child: Node in _player_list.get_children():
		child.queue_free()
	_rows.clear()
	_row_stars.clear()
	_row_crosses.clear()
	for peer_id: int in ids:
		var row := _make_player_row(peer_id, peer_id == local_id, _row_stars, _row_crosses)
		_rows[peer_id] = row
		_player_list.add_child(row)


func remove_player(peer_id: int) -> void:
	if _rows.has(peer_id):
		_rows[peer_id].queue_free()
		_rows.erase(peer_id)
		_row_stars.erase(peer_id)
		_row_crosses.erase(peer_id)


func set_alive(peer_id: int, alive: bool) -> void:
	if not _rows.has(peer_id):
		return
	_rows[peer_id].modulate.a = 1.0 if alive else DEAD_ALPHA
	_row_crosses[peer_id].visible = not alive


func set_scores(scores: Dictionary) -> void:
	for peer_id: int in _row_stars:
		_row_stars[peer_id].set_score(int(scores.get(peer_id, 0)), _target_score)


func set_round(round_number: int, map_name: String) -> void:
	_round_label.text = "Round %d\n%s" % [round_number, map_name]


func set_local_stats(stats: PlayerStats) -> void:
	_stat_labels[0].text = "x%d" % stats.bomb_capacity
	_stat_labels[1].text = "x%d" % stats.flame_range
	_stat_labels[2].text = "x%d" % (stats.speed_bonuses + 1)
	_stat_icons[PowerUp.Kind.GLOVE].modulate = Color.WHITE if stats.glove else GEAR_MISSING
	_stat_icons[PowerUp.Kind.SKATE].modulate = Color.WHITE if stats.skate else GEAR_MISSING
	var icon: Texture2D = PowerUpItem.icon(stats.item) if stats.has_item() else null
	# An empty slot keeps its place, so the panel does not jump.
	_item_icon.modulate.a = 1.0 if icon != null else 0.0
	if icon != null:
		_item_icon.texture = icon
	_item_label.text = "x%d" % stats.item_uses if icon != null else ""
	_touch_controls.set_item(icon, stats.item_uses)


func fly_pickup(item: PowerUpItem) -> void:
	var landing: Control = _stat_icons.get(item.kind, _item_icon)
	var to := landing.get_global_rect()
	if PowerUp.is_item(item.kind) and _touch_controls.visible and _touch_controls.draws_bomb:
		landing = null
		var button := _touch_controls.bomb_icon_rect()
		to = Rect2(_touch_controls.get_global_transform() * button.position, button.size)
	to.position = get_global_transform().affine_inverse() * to.position
	PickupFlight.launch(self, PowerUpItem.icon(item.kind), _floor_rect(item), to, landing)


func pop_stat(kind: PowerUp.Kind) -> void:
	var icon: Control = _stat_icons.get(kind)
	if icon == null:
		return
	icon.pivot_offset = icon.size / 2.0
	icon.scale = Vector2.ONE * PickupFlight.LAND_POP
	icon.create_tween().tween_property(icon, "scale", Vector2.ONE, PickupFlight.LAND_TIME)


func _floor_rect(item: PowerUpItem) -> Rect2:
	var on_screen := item.get_global_transform_with_canvas()
	var centre := get_global_transform_with_canvas().affine_inverse() * on_screen.origin
	var side := Vector2.ONE * ArenaGrid.CELL_SIZE * PowerUpItem.SIZE * on_screen.get_scale().x
	return Rect2(centre - side / 2.0, side)


func set_timer(seconds_left: float) -> void:
	_timer_panel.show()
	var text := SUDDEN_DEATH_TEXT
	if seconds_left > 0.0:
		var whole := ceili(seconds_left)
		text = "%d:%02d" % [whole / 60, whole % 60]
	if text != _timer_label.text:
		_timer_label.text = text
		_place_timer()
	var alert := seconds_left <= Tuning.TIMER_ALERT
	if alert != _timer_alert:
		_timer_alert = alert
		_timer_label.add_theme_color_override("font_color", ALERT if alert else GOLD)
	var beat := 0.0
	if alert and seconds_left > 0.0:
		beat = clampf((seconds_left - floorf(seconds_left) - 0.6) / 0.4, 0.0, 1.0)
	if beat != _timer_beat:
		_timer_beat = beat
		_timer_label.pivot_offset = _timer_label.size / 2.0
		_timer_label.scale = Vector2.ONE * (1.0 + TIMER_PULSE * beat * beat)


func show_round_tag(text: String) -> void:
	_tag.text = text
	_tag.visible = not text.is_empty()
	if _tag.visible:
		_tag.pivot_offset = _tag.size / 2.0
		_tag.scale = Vector2.ONE * 1.4
		create_tween().tween_property(_tag, "scale", Vector2.ONE, 0.35) \
				.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func add_kill(killer_id: int, victim_id: int, cause: MatchRecord.Cause) -> void:
	var line := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = FEED_BACK
	style.set_corner_radius_all(8)
	if killer_id == Net.my_id() and victim_id != killer_id:
		style.border_color = Net.get_color(killer_id)
		style.set_border_width_all(FEED_MINE_BORDER)
	style.content_margin_left = 6.0
	style.content_margin_right = 6.0
	line.add_theme_stylebox_override("panel", style)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	line.add_child(row)
	if killer_id != 0:
		row.add_child(_feed_name(killer_id))
	var icon := TextureRect.new()
	icon.texture = CAUSE_ICONS.get(cause, CAUSE_ICONS[MatchRecord.Cause.BOMB])
	icon.custom_minimum_size = Vector2(FEED_ICON_SIZE, FEED_ICON_SIZE)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(icon)
	row.add_child(_feed_name(victim_id))
	if _feed.get_child_count() < FEED_LINES:
		_show_feed_line(line)
	else:
		_feed_queue.append(line)


func _show_feed_line(line: Control) -> void:
	_feed.add_child(line)
	var leave_at := maxf(_feed_clock + FEED_TIME, _feed_last_out + FEED_GAP)
	_feed_last_out = leave_at
	var tween := line.create_tween()
	tween.tween_interval(leave_at - _feed_clock)
	tween.tween_property(line, "modulate:a", 0.0, FEED_FADE)
	tween.tween_callback(_drop_feed_line.bind(line))
	_place_feed.call_deferred()


func _drop_feed_line(line: Control) -> void:
	_feed.remove_child(line)
	line.queue_free()
	if not _feed_queue.is_empty():
		_show_feed_line(_feed_queue.pop_front())


func clear_feed() -> void:
	for line: Node in _feed.get_children():
		_feed.remove_child(line)
		line.queue_free()
	_free_queued_lines()
	_feed_last_out = 0.0


func _exit_tree() -> void:
	_free_queued_lines()


## Queued lines are outside the tree, so nothing else frees them.
func _free_queued_lines() -> void:
	for line: Control in _feed_queue:
		line.free()
	_feed_queue.clear()


## Dead, your stats no longer matter: the line takes their place and size, so the panel does not jump.
func show_death_cause(killer_id: int, victim_id: int, cause: MatchRecord.Cause, chain: PackedInt32Array) -> void:
	var thing: String = CAUSE_NAMES[cause]
	var text := "The %s got you" % thing
	if killer_id == victim_id:
		text = "Your own %s got you" % thing
	elif killer_id != 0 and Net.players.has(killer_id):
		text = "%s's %s got you" % [_death_name(killer_id, victim_id), thing]
		if cause == MatchRecord.Cause.TRAP:
			text = "%s trapped you: no way out" % _death_name(killer_id, victim_id)
	if chain.size() >= 2 and chain[chain.size() - 1] == killer_id:
		text = _chain_story(chain, victim_id, thing)
	_death_text.text = "[center]%s[/center]" % text
	_death_text.custom_minimum_size = _stats_list.size
	_stats_list.hide()
	_death_text.show()


## "Ann set off Bob's bomb, which got you.", one link per line when the panel is a column.
func _chain_story(chain: PackedInt32Array, victim_id: int, thing: String) -> String:
	var last := chain.size() - 1
	var cut := chain.size() > CHAIN_MAX_OWNERS
	var resume := chain.size() - CHAIN_MAX_OWNERS + 2 if cut else 2
	var lines := PackedStringArray()
	for index: int in range(1, chain.size()):
		if index >= 2 and index < resume:
			continue
		var lead := "which"
		if index == 1:
			lead = _death_name(chain[0], victim_id)
		elif cut and index == resume:
			lead = "…which"
		var whose := "your own" if chain[index] == victim_id else _death_name(chain[index], victim_id) + "'s"
		lines.append("%s set off %s %s," % [lead, whose, thing if index == last else "bomb"])
	lines.append("which got you.")
	return ("\n" if _stats_box.vertical else " ").join(lines)


func _death_name(peer_id: int, victim_id: int) -> String:
	if peer_id == victim_id:
		return "You"
	if peer_id == 0:
		return "The cannon"
	if not Net.players.has(peer_id):
		return "Someone"
	return "[color=#%s]%s[/color]" % [Net.get_color(peer_id).to_html(false),
			Net.get_player_name(peer_id).replace("[", "[lb]")]


func clear_death_cause() -> void:
	_death_text.hide()
	_death_text.custom_minimum_size = Vector2.ZERO
	_stats_list.show()


func show_hurry_up() -> void:
	show_big_text("HURRY UP!", 110, 0.6, true)
	_big_label.add_theme_color_override("font_color", ALERT)


func show_big_text(text: String, font_size: int = 120, hold: float = 0.0, banded: bool = false) -> void:
	if _banner_tween != null:
		_banner_tween.kill()
	_band.visible = banded and not text.is_empty()
	if text.is_empty():
		_big_label.hide()
		return
	_big_label.text = text
	_big_label.add_theme_font_size_override("font_size", font_size)
	_big_label.remove_theme_color_override("font_color")
	_big_label.show()
	_big_label.modulate.a = 1.0
	_big_label.pivot_offset = _big_label.size / 2.0
	_big_label.scale = Vector2.ONE * 1.8
	_banner_tween = create_tween()
	_banner_tween.tween_property(_big_label, "scale", Vector2.ONE, 0.35) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if hold > 0.0:
		_banner_tween.tween_interval(hold)
		_banner_tween.tween_property(_big_label, "modulate:a", 0.0, 0.25)
		_banner_tween.tween_callback(_big_label.hide)
		_banner_tween.tween_callback(_band.hide)


func show_scoreboard(ids: Array[int], scores: Dictionary, can_hold: bool = false, holding: bool = false,
		holder_name: String = "", wait: float = 0.0, wait_left: float = -1.0) -> void:
	update_scoreboard(ids, scores)
	_big_label.hide()
	_band.hide()
	_scoreboard.show()
	_hold_total = wait
	_hold_elapsed = wait - wait_left if wait_left >= 0.0 else 0.0
	_hold_button.visible = can_hold
	set_hold(holding, holder_name)
	if can_hold:
		_hold_button.grab_focus(true)
	_scoreboard.pivot_offset = _scoreboard.size / 2.0
	_scoreboard.scale = Vector2.ONE * 0.6
	if _scoreboard_tween != null:
		_scoreboard_tween.kill()
	_scoreboard_tween = create_tween()
	_scoreboard_tween.tween_property(_scoreboard, "scale", Vector2.ONE, 0.3) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func update_scoreboard(ids: Array[int], scores: Dictionary) -> void:
	for child: Node in _scoreboard_rows.get_children():
		child.queue_free()
	var stars: Dictionary[int, ScorePips] = {}
	var crosses: Dictionary[int, CrossMark] = {}
	for peer_id: int in ids:
		_scoreboard_rows.add_child(_make_player_row(peer_id, false, stars, crosses))
	for peer_id: int in stars:
		stars[peer_id].set_score(int(scores.get(peer_id, 0)), _target_score)


func hide_overlays() -> void:
	show_big_text("")
	show_round_tag("")
	clear_feed()
	clear_death_cause()
	_scoreboard.hide()
	_hold_button.hide()
	_hold_label.hide()


func is_leave_dialog_open() -> bool:
	return _leave_dialog.visible


func open_leave_dialog() -> void:
	if _leave_dialog.visible:
		return
	_leave_dialog.show()
	_stay_button.grab_focus(true)
	_update_controls()
	leave_dialog_toggled.emit(true)


func close_leave_dialog() -> void:
	if not _leave_dialog.visible:
		return
	_leave_dialog.hide()
	_update_controls()
	leave_dialog_toggled.emit(false)


func set_away(peer_id: int, away: bool) -> void:
	if not _rows.has(peer_id):
		return
	_show_away(_rows[peer_id].get_meta("name_label") as Label, peer_id, away)
	(_rows[peer_id].get_meta("badge") as PlayerBadge).set_bot_level(Net.get_look_level(peer_id))


func set_hold(holding: bool, holder_name: String) -> void:
	_holding = holding
	_hold_text.text = "Next round  ›" if holding else "Hold"
	_hold_label.text = "%s holds the next round." % holder_name if not holder_name.is_empty() \
			else "The next round is on hold."
	_hold_label.visible = holding
	_hold_fill.visible = not holding
	_place_hold_fill()


func _place_hold_fill() -> void:
	var progress := _hold_elapsed / _hold_total if _hold_total > 0.0 else 0.0
	_hold_fill.position = Vector2.ZERO
	_hold_fill.size = Vector2(_hold_button.size.x * progress, _hold_button.size.y)


func is_scoreboard_visible() -> bool:
	return _scoreboard.visible


func show_host_away(seconds: float) -> void:
	_host_away_left = seconds
	_notice.show()
	_show_host_away_text()


func hide_notice() -> void:
	_notice.hide()


func _show_host_away_text() -> void:
	var whole := ceili(_host_away_left)
	_notice.text = "The host is away.\nBack to the menu in %d:%02d if it does not return." % [whole / 60, whole % 60]


func _show_away(label: Label, peer_id: int, away: bool) -> void:
	label.text = Net.get_player_name(peer_id) + (AWAY_TEXT if away else "")
	if away:
		label.add_theme_color_override("font_color", AWAY_COLOR)
	elif label.has_meta("local"):
		label.add_theme_color_override("font_color", GOLD)
	else:
		label.remove_theme_color_override("font_color")


func _make_hold_controls() -> void:
	_hold_button.theme_type_variation = &"SecondaryButton"
	_hold_button.custom_minimum_size = Vector2(0, 56)
	_hold_button.hide()
	_hold_button.pressed.connect(hold_pressed.emit)
	_hold_button.resized.connect(_place_hold_fill)
	_scoreboard_box.add_child(_hold_button)
	var face := _hold_button.get_theme_stylebox(&"normal") as StyleBoxFlat
	var mask := face.duplicate() as StyleBoxFlat
	mask.border_color = Color.TRANSPARENT
	_hold_mask.add_theme_stylebox_override(&"panel", mask)
	_hold_mask.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	_hold_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hold_mask.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hold_button.add_child(_hold_mask)
	_hold_fill.color = HOLD_FILL
	_hold_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hold_mask.add_child(_hold_fill)
	# A button draws its own text under its children, so this label carries the text above the fill.
	_hold_text.theme_type_variation = &"SecondaryButton"
	_hold_text.add_theme_stylebox_override(&"normal", StyleBoxEmpty.new())
	_hold_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hold_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hold_text.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hold_text.offset_top = face.content_margin_top
	_hold_text.offset_bottom = -face.content_margin_bottom
	_hold_button.add_child(_hold_text)
	_hold_label.theme_type_variation = &"HintLabel"
	_hold_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hold_label.hide()
	_scoreboard_box.add_child(_hold_label)


func _make_tag() -> void:
	_tag.theme_type_variation = &"TitleLabel"
	_tag.add_theme_font_size_override("font_size", TAG_FONT_SIZE)
	_tag.add_theme_constant_override("outline_size", 12)
	_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tag.anchor_right = 1.0
	_tag.anchor_top = 0.08
	_tag.anchor_bottom = 0.34
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tag.hide()
	_overlay.add_child(_tag)


func _make_feed() -> void:
	_feed.add_theme_constant_override("separation", 4)
	_feed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_feed)
	move_child(_feed, _overlay.get_index())


func _place_feed() -> void:
	_feed.visible = _feed_shown
	if not _feed_shown:
		return
	var panel_height := maxf(_players_panel.size.y, _players_panel.get_combined_minimum_size().y)
	_feed.position = (_players_panel.position + Vector2(0.0, panel_height + _feed_margin)).round()
	_feed.size = Vector2(_players_panel.size.x, 0.0)


func _make_death_line() -> void:
	_death_text.bbcode_enabled = true
	_death_text.fit_content = true
	_death_text.scroll_active = false
	_death_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_death_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_death_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_text.add_theme_font_size_override("normal_font_size", DEATH_FONT_SIZE)
	_death_text.add_theme_constant_override("outline_size", 6)
	_death_text.add_theme_color_override("font_outline_color", Color.BLACK)
	_death_text.hide()
	_stats_list.add_sibling(_death_text)
	_death_text.add_theme_color_override("default_color", get_theme_color("font_color", "Label"))


func _feed_name(peer_id: int) -> Label:
	var label := _feed_label(Net.get_player_name(peer_id))
	label.add_theme_color_override("font_color", Net.get_color(peer_id))
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func _feed_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", FEED_FONT_SIZE)
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _make_notice() -> void:
	_notice.theme_type_variation = &"TitleLabel"
	_notice.add_theme_font_size_override("font_size", 34)
	_notice.add_theme_constant_override("outline_size", 10)
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice.hide()
	_overlay.add_child(_notice)


func set_controls_active(active: bool) -> void:
	_controls_wanted = active
	_update_controls()


func _update_controls() -> void:
	_touch_controls.active = _controls_wanted and not _leave_dialog.visible


func _make_player_row(peer_id: int, is_local: bool, stars_out: Dictionary[int, ScorePips],
		crosses_out: Dictionary[int, CrossMark]) -> Control:
	var row := PanelContainer.new()
	row.add_theme_stylebox_override("panel", _row_style())
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 10)
	row.add_child(hbox)

	var badge := PlayerBadge.create(Net.get_color_index(peer_id), Net.get_look_level(peer_id))
	badge.custom_minimum_size = Vector2(BADGE_SIZE, BADGE_SIZE)
	var cross := CrossMark.new()
	cross.hide()
	badge.add_child(cross)
	crosses_out[peer_id] = cross
	hbox.add_child(badge)
	row.set_meta("badge", badge)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 0)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_child(vbox)
	var name_label := Label.new()
	name_label.text = Net.get_player_name(peer_id)
	name_label.add_theme_font_size_override("font_size", 22)
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if is_local:
		name_label.set_meta("local", true)
		name_label.add_theme_color_override("font_color", GOLD)
	_show_away(name_label, peer_id, Net.is_away(peer_id))
	row.set_meta("name_label", name_label)
	vbox.add_child(name_label)
	var stars := ScorePips.new()
	stars.set_score(0, _target_score)
	vbox.add_child(stars)
	stars_out[peer_id] = stars
	return row


func _make_timer() -> void:
	var style := (_players_panel.get_theme_stylebox("panel") as StyleBoxFlat).duplicate() as StyleBoxFlat
	# The font leaves empty space under the digits: pad the top more so they sit centered.
	style.content_margin_top = 6.0
	style.content_margin_bottom = 0.0
	style.content_margin_left = 16.0
	style.content_margin_right = 16.0
	style.set_corner_radius_all(14)
	_timer_panel.add_theme_stylebox_override("panel", style)
	_timer_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_timer_label.theme_type_variation = &"TitleLabel"
	_timer_label.add_theme_font_size_override("font_size", TIMER_FONT_SIZE)
	_timer_label.add_theme_constant_override("outline_size", 8)
	_timer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_timer_panel.add_child(_timer_label)
	# Shown from the first round start: a phone waiting for a round has no timer yet.
	_timer_panel.hide()
	add_child(_timer_panel)
	move_child(_timer_panel, _overlay.get_index())
	var font := _timer_label.get_theme_font("font")
	_timer_label.custom_minimum_size.x = font.get_string_size("0:00", HORIZONTAL_ALIGNMENT_LEFT, -1,
			TIMER_FONT_SIZE).x + 6.0


func _place_timer() -> void:
	_timer_panel.reset_size()
	var size := _timer_panel.get_combined_minimum_size()
	_timer_panel.size = size
	_timer_panel.position = Vector2(_timer_anchor.x - size.x / 2.0,
			maxf(_timer_anchor.y - size.y / 2.0, _timer_top)).round()


static func _make_stat_icon(kind: PowerUp.Kind) -> TextureRect:
	var picture := TextureRect.new()
	picture.texture = PowerUpItem.icon(kind)
	picture.custom_minimum_size = Vector2(STAT_ICON_SIZE, STAT_ICON_SIZE)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	return picture


static func _row_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.16, 0.33, 0.21)
	style.set_corner_radius_all(12)
	style.content_margin_left = 6.0
	style.content_margin_right = 8.0
	style.content_margin_top = 4.0
	style.content_margin_bottom = 4.0
	return style


class ScorePips:
	extends Control

	const STAR_SIZE := 18.0
	const GAP := 3.0

	var _score := 0
	var _target := 3

	func set_score(score: int, target: int) -> void:
		_score = score
		_target = maxi(maxi(target, 1), score)
		custom_minimum_size = Vector2(_target * (STAR_SIZE + GAP), STAR_SIZE)
		queue_redraw()

	func _draw() -> void:
		for index: int in _target:
			var centre := Vector2(index * (STAR_SIZE + GAP) + STAR_SIZE / 2.0, STAR_SIZE / 2.0)
			var points := star_points(centre, STAR_SIZE / 2.0)
			if index < _score:
				draw_colored_polygon(points, Hud.GOLD)
			else:
				draw_colored_polygon(points, Color(1, 1, 1, 0.14))
			points.append(points[0])
			var edge := Color(0.35, 0.15, 0.02) if index < _score else Color(1, 1, 1, 0.35)
			draw_polyline(points, edge, 1.5, true)

	static func star_points(centre: Vector2, radius: float) -> PackedVector2Array:
		var points := PackedVector2Array()
		for index: int in 10:
			var reach := radius if index % 2 == 0 else radius * 0.45
			var angle := -PI / 2.0 + index * PI / 5.0
			points.append(centre + Vector2.from_angle(angle) * reach)
		return points


class CrossMark:
	extends Control

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var inset := size * 0.18
		var colour := Color(0.85, 0.1, 0.08)
		draw_line(inset, size - inset, colour, 5.0, true)
		draw_line(Vector2(size.x - inset.x, inset.y), Vector2(inset.x, size.y - inset.y), colour, 5.0, true)
