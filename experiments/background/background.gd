extends Control

const PREVIEW_MARGIN: Vector2 = Vector2(200.0, 110.0)

@onready var _boundary: PinballBoundary = $Boundary
@onready var _previews: Array[ColorRect] = [
	$Margins/Layout/Options/Stripes/Preview,
	$Margins/Layout/Options/HexTiles/Preview,
	$Margins/Layout/Options/Mottled/Preview,
	$Margins/Layout/Options/Checker/Preview,
]


func _ready() -> void:
	_boundary.geometry_changed.connect(_refresh)
	for preview: ColorRect in _previews:
		preview.resized.connect(_refresh)
	_refresh()


func _refresh() -> void:
	var outline := _boundary.playfield_outline()
	if outline.is_empty():
		return
	var bounds := Rect2(outline[0], Vector2.ZERO)
	for point: Vector2 in outline:
		bounds = bounds.expand(point)

	for preview: ColorRect in _previews:
		_fit_preview(preview, outline, bounds)


func _fit_preview(preview: ColorRect, outline: PackedVector2Array, bounds: Rect2) -> void:
	if preview.size.x <= 0.0 or preview.size.y <= 0.0:
		return
	var target_size := bounds.size + PREVIEW_MARGIN * 2.0
	var preview_scale := minf(preview.size.x / target_size.x, preview.size.y / target_size.y)
	var view_size := preview.size / preview_scale
	var view_origin := bounds.get_center() - view_size * 0.5
	preview.set_instance_shader_parameter("half_width", _boundary.width * 0.5)
	preview.set_instance_shader_parameter("view_left", view_origin.x)
	preview.set_instance_shader_parameter("view_width", view_size.x)

	var playfield: Polygon2D = preview.get_node("Playfield")
	playfield.position = -view_origin * preview_scale
	playfield.scale = Vector2.ONE * preview_scale
	playfield.polygon = outline
	var edge: Line2D = playfield.get_node("Edge")
	edge.points = outline
