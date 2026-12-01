extends CanvasLayer

@onready var _panel: PanelContainer = $Panel


func _ready() -> void:
	layer = RenderLayers.OVERLAY


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.keycode == KEY_F1 and event.pressed and not event.echo:
		_panel.visible = not _panel.visible
		get_viewport().set_input_as_handled()
