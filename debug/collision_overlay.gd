extends Node2D

enum DisplayMode {
	NORMAL,
	OVERLAY,
	COLLISION_ONLY,
}

const STROKE: Color = Color(1.0, 0.73, 0.28)
const FILL: Color = Color(1.0, 0.73, 0.28, 0.25)
const STROKE_WIDTH: float = 3.0

@export var boundary_visual: CanvasItem
@export var enemy_visuals: CanvasItem
@export var background_visual: CanvasLayer

var _display_mode: DisplayMode = DisplayMode.NORMAL
var _collisions: Array[CollisionShape2D]
var _boundary_alpha: float
var _enemies_visible: bool
var _background_visible: bool
var _playfield_viewport: Viewport
var _playfield_mask: int

@onready var _playfield: CanvasLayer = get_parent()


func _ready() -> void:
	# 境界は実行時にコライダーを生成するため、シーン上の owner がない。
	_collisions.assign(_playfield.find_children("*", "CollisionShape2D", true, false))
	_boundary_alpha = boundary_visual.self_modulate.a
	_enemies_visible = enemy_visuals.visible
	_background_visible = background_visual.visible
	# LowResolutionLayer は自身の _ready() で描画用の Viewport を生成する。
	await _playfield.ready
	_playfield_viewport = _playfield.custom_viewport as Viewport
	_playfield_mask = _playfield_viewport.canvas_cull_mask
	_apply_display_mode()


func _process(_delta: float) -> void:
	queue_redraw()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_F2 and event.pressed and not event.echo:
		_display_mode = ((_display_mode + 1) % DisplayMode.size()) as DisplayMode
		_apply_display_mode()
		get_viewport().set_input_as_handled()


func _draw() -> void:
	var to_overlay := global_transform.affine_inverse()
	for collision in _collisions:
		_draw_collision(collision, to_overlay)
	for child: Node in enemy_visuals.get_children():
		var enemy := child as Enemy
		if enemy == null or not enemy.active:
			continue
		for collision: CollisionShape2D in enemy.find_children("*", "CollisionShape2D", true, false):
			_draw_collision(collision, to_overlay)


func _draw_collision(collision: CollisionShape2D, to_overlay: Transform2D) -> void:
	if not is_instance_valid(collision) or collision.disabled:
		return
	var body := collision.get_parent()
	if (body is PinballFlipper and not body.visible) or (body is PinballBall and not body.active):
		return
	draw_set_transform_matrix(to_overlay * collision.global_transform)
	_draw_shape(collision.shape)


func _apply_display_mode() -> void:
	var collision_only := _display_mode == DisplayMode.COLLISION_ONLY
	visible = _display_mode != DisplayMode.NORMAL
	set_process(visible)
	# 通常の壁はオーバーレイと同じ線分を描画する。
	boundary_visual.self_modulate.a = 0.0 if visible else _boundary_alpha
	# 敵は LowResolutionLayer のキャンバス外にあり、メインの Viewport に描画される。
	enemy_visuals.visible = _enemies_visible and not collision_only
	background_visual.visible = _background_visible and not collision_only
	_playfield_viewport.canvas_cull_mask = visibility_layer if collision_only else _playfield_mask


func _draw_shape(shape: Shape2D) -> void:
	if shape is CircleShape2D:
		draw_circle(Vector2.ZERO, shape.radius, FILL, true, -1.0, true)
		draw_circle(Vector2.ZERO, shape.radius, STROKE, false, STROKE_WIDTH, true)
	elif shape is ConvexPolygonShape2D:
		var points: PackedVector2Array = shape.points
		if points.size() < 3:
			return
		draw_colored_polygon(points, FILL)
		points.append(points[0])
		draw_polyline(points, STROKE, STROKE_WIDTH, true)
	elif shape is ConcavePolygonShape2D and not shape.segments.is_empty():
		draw_multiline(shape.segments, STROKE, STROKE_WIDTH, true)
