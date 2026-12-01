extends Node2D

enum Mode {
	ARC,
	BAND,
	SPRITE,
	HAZE,
}

const BAND_SHADER: Shader = preload("res://tests/ball/heat_band.gdshader")
const HAZE_SHADER: Shader = preload("res://tests/ball/heat_haze.gdshader")
const FLAME: Texture2D = preload("res://tests/ball/heat_flame.svg")
const RIM_COLOR := Color("#ffc969")

var mode: Mode

@onready var _ball: PinballBall = get_parent() as PinballBall


func _ready() -> void:
	hide()
	z_index = 1
	match mode:
		Mode.BAND, Mode.HAZE:
			var surface := ShaderMaterial.new()
			surface.shader = BAND_SHADER if mode == Mode.BAND else HAZE_SHADER
			material = surface
		Mode.SPRITE:
			var sprite := Sprite2D.new()
			sprite.texture = FLAME
			sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			sprite.scale = Vector2.ONE * (_ball.radius * 4.0 / FLAME.get_width())
			add_child(sprite)


func _draw() -> void:
	if mode == Mode.ARC:
		var angle := deg_to_rad(76.0)
		draw_arc(Vector2.ZERO, _ball.radius * 1.28, -angle, angle, 28, RIM_COLOR, 4.0, true)
	elif mode == Mode.BAND or mode == Mode.HAZE:
		var extent := Vector2.ONE * (_ball.radius * 2.0)
		draw_rect(Rect2(-extent, extent * 2.0), Color.WHITE)


func sync_to_ball() -> void:
	var direction := _ball.velocity
	if not _ball.can_apply_flip_knockback() or direction.is_zero_approx():
		hide()
		return
	rotation = direction.angle()
	if not visible:
		reset_physics_interpolation()
		show()
