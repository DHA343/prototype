extends Control

const MAIN_PREVIEW: PackedScene = preload("./main_preview.tscn")
const VIEW_SIZE: Vector2i = Vector2i(1920, 1080)
const SIZES: Array[int] = [32, 64, 96, 128]

@onready var _options: GridContainer = $Margins/Layout/Options


func _ready() -> void:
	for cell_size: int in SIZES:
		_add_option(cell_size)


func _add_option(cell_size: int) -> void:
	var option := VBoxContainer.new()
	option.name = "Size%d" % cell_size
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.size_flags_vertical = Control.SIZE_EXPAND_FILL
	option.add_theme_constant_override("separation", 6)

	var label := Label.new()
	label.text = "%d px" % cell_size
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_color_override("font_color", Color(0.72, 0.8, 0.86))
	label.add_theme_font_size_override("font_size", 26)
	option.add_child(label)

	var frame := TextureRect.new()
	frame.name = "Preview"
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	frame.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	option.add_child(frame)

	var viewport := SubViewport.new()
	viewport.name = "Viewport"
	viewport.disable_3d = true
	viewport.use_hdr_2d = true
	viewport.world_2d = World2D.new()
	viewport.size = VIEW_SIZE
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	frame.add_child(viewport)

	var playfield := MAIN_PREVIEW.instantiate()
	playfield.process_mode = Node.PROCESS_MODE_DISABLED
	var inside: Polygon2D = playfield.get_node("Background/Inside")
	inside.set_instance_shader_parameter("spacing", float(cell_size))
	viewport.add_child(playfield)
	_options.add_child(option)
	frame.texture = viewport.get_texture()
