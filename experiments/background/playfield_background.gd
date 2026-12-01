extends "res://pinball/playfield/background/background.gd"

@export var checker_strip: bool = false


func _fill_outline(view: Rect2) -> PackedVector2Array:
	if not checker_strip:
		return super._fill_outline(view)
	var half_width := boundary.width * 0.5
	return PackedVector2Array([
		Vector2(-half_width, view.position.y), Vector2(half_width, view.position.y),
		Vector2(half_width, view.end.y), Vector2(-half_width, view.end.y),
	])
