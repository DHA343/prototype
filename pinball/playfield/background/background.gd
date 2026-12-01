extends CanvasLayer

@export var boundary: PinballBoundary

@export_group("Appearance")
@export var checker_material: ShaderMaterial
@export var outside_material: ShaderMaterial

@onready var _outside: ColorRect = $Outside
@onready var _inside: Polygon2D = $Inside


func _ready() -> void:
	_inside.material = checker_material
	_outside.material = outside_material
	_outside.color = Color.WHITE
	boundary.geometry_changed.connect(_refresh)
	_outside.resized.connect(_refresh)
	_refresh()


func _refresh() -> void:
	var view := _outside.get_rect()
	var start := boundary.to_local(view.position)
	var end := boundary.to_local(view.end)
	_outside.set_instance_shader_parameter("half_width", boundary.width * 0.5)
	_outside.set_instance_shader_parameter("view_left", start.x)
	_outside.set_instance_shader_parameter("view_width", end.x - start.x)

	_inside.transform = boundary.global_transform
	_inside.polygon = _fill_outline(Rect2(start, end - start))


func _fill_outline(_view: Rect2) -> PackedVector2Array:
	return boundary.playfield_outline()
