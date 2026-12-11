@tool
extends "res://experiments/playfield/mechanism.gd"

const Outline = preload("res://experiments/playfield/wall_outline.gd")

@export var closed := false:
	set(value):
		if closed == value:
			return
		closed = value
		_rebuild()
		edited.emit()
@export_range(0, 1, 0.01) var bounce := 0.45:
	set(value):
		bounce = value
		if physics_material_override:
			physics_material_override.bounce = bounce
		edited.emit()
@export var line_color := Color("#93ced8"):
	set(value):
		line_color = value
		queue_redraw()
		edited.emit()
@export_range(1, 24, 0.5, "suffix:px") var line_width := 5.0:
	set(value):
		line_width = value
		queue_redraw()
		edited.emit()
@export_storage var outline: Outline = Outline.new():
	set(value):
		if outline == value:
			return
		outline = value
		outline.upgrade()
		_rebuild()
		edited.emit()

var line: PackedVector2Array
var _collider: CollisionShape2D


func _ready() -> void:
	super._ready()
	outline.upgrade()
	if not Engine.is_editor_hint():
		physics_material_override = PhysicsMaterial.new()
		physics_material_override.bounce = bounce
	_collider = CollisionShape2D.new()
	_collider.debug_color = Color("#66dff0")
	add_child(_collider, false, Node.INTERNAL_MODE_BACK)
	_rebuild()


func _draw() -> void:
	if line.size() > 1:
		draw_polyline(line, line_color, line_width, true)


func _get_configuration_warnings() -> PackedStringArray:
	if closed and outline.points.size() < 3:
		return PackedStringArray(["A closed wall needs at least three points."])
	return PackedStringArray()


func _rebuild() -> void:
	if not is_instance_valid(_collider):
		return
	line = outline.tessellate(closed)
	var segments := PackedVector2Array()
	for index in range(1, line.size()):
		if not line[index - 1].is_equal_approx(line[index]):
			segments.append(line[index - 1])
			segments.append(line[index])
	if segments.is_empty():
		_collider.shape = null
	else:
		var shape := ConcavePolygonShape2D.new()
		shape.segments = segments
		_collider.shape = shape
	queue_redraw()
	if Engine.is_editor_hint():
		update_configuration_warnings()
