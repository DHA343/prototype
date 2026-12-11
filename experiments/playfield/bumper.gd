@tool
extends "res://experiments/playfield/mechanism.gd"

@export_range(4, 120, 1, "suffix:px") var radius := 22.0:
	set(value):
		if radius == value:
			return
		radius = value
		if is_instance_valid(_circle):
			_circle.radius = radius
		queue_redraw()
		edited.emit()
@export_range(0, 1, 0.01) var bounce := 0.7:
	set(value):
		bounce = value
		if physics_material_override:
			physics_material_override.bounce = bounce
		edited.emit()

var _circle: CircleShape2D


func _ready() -> void:
	super._ready()
	var collider := get_node("CollisionShape2D") as CollisionShape2D
	_circle = collider.shape.duplicate() as CircleShape2D
	if is_equal_approx(radius, 22.0) and not is_equal_approx(_circle.radius, 22.0):
		radius = _circle.radius
	_circle.radius = radius
	collider.shape = _circle
	collider.debug_color = Color.TRANSPARENT
	if not Engine.is_editor_hint():
		physics_material_override = PhysicsMaterial.new()
		physics_material_override.bounce = bounce


func _draw() -> void:
	draw_circle(Vector2.ZERO, radius, Color("#5eaf83"), true, -1, true)
