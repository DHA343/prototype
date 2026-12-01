extends Control

const HeatShell = preload("res://tests/ball/heat_shell.gd")
const MAIN_SCENE: PackedScene = preload("res://main/main.tscn")
const WORLD_SIZE := Vector2i(1920, 1080)
const RENDER_SIZE := Vector2i(640, 360)
const BOARD_REGION := Rect2(156, 0, 328, 360)
const DETAIL_SIZE := Vector2(48.0, 48.0)
const REPLAY_STOP_TIME: float = 0.075

var _arenas: Array[PinballLab]
var _effects: Array[HeatShell]
var _closeups: Array[TextureRect]
var _focused_board: int = -1
var _replay_requested: bool
var _reset_requested: bool
var _replay_time: float = -1.0

@onready var _body: HBoxContainer = $Margins/Content/Body
@onready var _boards: HBoxContainer = $Margins/Content/Body/Boards
@onready var _focus_detail: CenterContainer = $Margins/Content/Body/FocusDetail
@onready var _focus_image: TextureRect = $Margins/Content/Body/FocusDetail/Image
@onready var _status: Label = $Margins/Content/Status
@onready var _details: HBoxContainer = $Margins/Content/Details


func _ready() -> void:
	_add_board("1  単色の弧", HeatShell.Mode.ARC)
	_add_board("2  シェーダーの膜", HeatShell.Mode.BAND)
	_add_board("3  炎のスプライト", HeatShell.Mode.SPRITE)
	_add_board("4  陽炎", HeatShell.Mode.HAZE)
	_set_paused(false)


func _physics_process(delta: float) -> void:
	if get_tree().paused:
		return
	for index in _arenas.size():
		var arena := _arenas[index]
		if _reset_requested:
			arena.reset_ball()
		if _replay_requested:
			_strike_replay(arena, delta)
		else:
			arena.advance(delta)
		_effects[index].sync_to_ball()
	_reset_requested = false
	if _replay_requested:
		_replay_time = 0.0
		_replay_requested = false
	if _replay_time >= 0.0:
		_replay_time += delta
		if _replay_time >= REPLAY_STOP_TIME:
			_replay_time = -1.0
			_pause_after_draw()


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
	if code >= KEY_KP_0 and code <= KEY_KP_4:
		code = KEY_0 + (code - KEY_KP_0)
	match code:
		KEY_0, KEY_1, KEY_2, KEY_3, KEY_4:
			_select_board(code - KEY_1)
		KEY_ENTER:
			_replay_requested = true
			_reset_requested = false
			_set_paused(false)
		KEY_P:
			_replay_time = -1.0
			if get_tree().paused:
				_set_paused(false)
			else:
				_pause_after_draw()
		KEY_R:
			_replay_time = -1.0
			_replay_requested = false
			_reset_requested = true
			_set_paused(false)
		_:
			return
	get_viewport().set_input_as_handled()


func _strike_replay(arena: PinballLab, delta: float) -> void:
	arena.flippers.reset_input()
	var flipper := arena.flippers.items[0]
	var root := flipper.pivot_socket.global_position
	var tip := flipper.tip_socket.global_position
	var normal := Vector2.UP.rotated((tip - root).angle())
	var point := root.lerp(tip, 0.58) + normal * (arena.ball.radius + 4.0)
	# Send a falling ball into the rising flipper so the normal hit sets the state.
	arena.place_ball(point, Vector2.DOWN * 680.0)
	var swings := arena.flippers.plan_motion(true, false)
	arena.flippers.advance(delta, true, false)
	arena.ball.advance(delta, swings)


func _add_board(title: String, mode: HeatShell.Mode) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override(&"separation", 12)
	_boards.add_child(column)
	var label := Label.new()
	label.text = title
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override(&"font_size", 26)
	column.add_child(label)

	var view := SubViewport.new()
	view.process_mode = Node.PROCESS_MODE_PAUSABLE
	view.size = RENDER_SIZE
	view.size_2d_override = WORLD_SIZE
	view.size_2d_override_stretch = true
	view.disable_3d = true
	view.use_hdr_2d = true
	view.world_2d = World2D.new()
	view.audio_listener_enable_2d = _arenas.is_empty()
	column.add_child(view)
	_add_view(column, view.get_texture(), BOARD_REGION, 490.0)
	_closeups.append(_add_view(_details, view.get_texture(), Rect2(Vector2.ZERO, DETAIL_SIZE), 192.0))

	var arena := MAIN_SCENE.instantiate() as PinballLab
	var field := arena.get_node("Playfield")
	var post_processing := arena.get_node("PostProcessing") as PostProcessing
	post_processing.enabled = false
	var spawner := arena.get_node("EnemySpawner") as EnemySpawner
	spawner.enabled = false
	var launcher := field.get_node("MissileLauncher") as MissileLauncher
	launcher.volley_size = 0
	field.get_node("DebugSummon").set_process_unhandled_key_input(false)
	field.get_node("ShotGuide").set_physics_process(false)
	_add_grid(field)

	var effect := HeatShell.new()
	effect.name = "HeatShell"
	effect.mode = mode
	field.get_node("Ball").add_child(effect)
	view.add_child(arena)
	arena.set_physics_process(false)
	_arenas.append(arena)
	_effects.append(effect)


func _add_view(
	parent: Control, source: ViewportTexture, region: Rect2, height: float,
) -> TextureRect:
	var crop := AtlasTexture.new()
	crop.atlas = source
	crop.region = region
	crop.filter_clip = true
	var display := TextureRect.new()
	display.custom_minimum_size.y = height
	display.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	display.size_flags_vertical = Control.SIZE_EXPAND_FILL
	display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	display.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	display.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	display.texture = crop
	parent.add_child(display)
	return display


func _add_grid(field: Node) -> void:
	var grid := Node2D.new()
	grid.name = "RefractionGrid"
	grid.z_index = -2
	grid.draw.connect(func() -> void:
		var bounds := Rect2(BOARD_REGION.position * 3.0, BOARD_REGION.size * 3.0)
		grid.draw_rect(bounds, Color("#101925"))
		var lines := PackedVector2Array()
		# The same grid in every view exposes displacement even away from walls.
		for x in range(504, 1452, 36):
			lines.append(Vector2(x, bounds.position.y))
			lines.append(Vector2(x, bounds.end.y))
		for y in range(36, 1080, 36):
			lines.append(Vector2(bounds.position.x, y))
			lines.append(Vector2(bounds.end.x, y))
		grid.draw_multiline(lines, Color("#263445"), 3.0)
	)
	field.add_child(grid)


func _select_board(index: int) -> void:
	_focused_board = index
	var focused := index >= 0
	for board_index in _boards.get_child_count():
		var column := _boards.get_child(board_index) as Control
		column.visible = not focused or board_index == index
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL if focused else Control.SIZE_FILL
	_focus_image.texture = _closeups[index].texture if focused else null
	_update_layout()


func _update_layout() -> void:
	var paused := get_tree().paused
	var focused := _focused_board >= 0
	_details.visible = paused and not focused
	_focus_detail.visible = paused and focused
	if paused:
		_status.text = "一時停止中  ·  右は同じフレームの拡大" if focused \
			else "一時停止中  ·  下段は同じフレームの拡大"
	else:
		_status.text = "打球後のノックバック有効中に表示"


func _pause_after_draw() -> void:
	if not RenderingServer.frame_post_draw.is_connected(_freeze_frame):
		RenderingServer.frame_post_draw.connect(_freeze_frame, CONNECT_ONE_SHOT)


func _freeze_frame() -> void:
	_set_paused(true)


func _set_paused(paused: bool) -> void:
	if not paused and RenderingServer.frame_post_draw.is_connected(_freeze_frame):
		RenderingServer.frame_post_draw.disconnect(_freeze_frame)
	get_tree().paused = paused
	_update_layout()
	for index in _arenas.size():
		var arena := _arenas[index]
		var view := arena.get_viewport() as SubViewport
		# Capture every board on the same frame, even if some are hidden.
		view.render_target_update_mode = (
			SubViewport.UPDATE_DISABLED if paused else SubViewport.UPDATE_ALWAYS
		)
		if not paused:
			continue
		var center := arena.ball.position * (Vector2(RENDER_SIZE) / Vector2(WORLD_SIZE))
		var corner := (center - DETAIL_SIZE * 0.5).round()
		var crop := _closeups[index].texture as AtlasTexture
		crop.region = Rect2(corner.clamp(BOARD_REGION.position, BOARD_REGION.end - DETAIL_SIZE),
			DETAIL_SIZE)
