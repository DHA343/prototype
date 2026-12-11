@tool
extends "res://experiments/playfield/mechanism.gd"

enum Direction {
	COUNTERCLOCKWISE = -1,
	CLOCKWISE = 1,
}
enum InputSide {
	LEFT,
	RIGHT,
}

@export_range(24, 320, 1, "suffix:px") var length := 96.0:
	set(value):
		if length == value:
			return
		length = value
		_rebuild()
		edited.emit()
@export_range(4, 80, 1, "suffix:px") var root_diameter := 30.0:
	set(value):
		if root_diameter == value:
			return
		root_diameter = value
		_rebuild()
		edited.emit()
@export_range(4, 64, 1, "suffix:px") var tip_diameter := 16.0:
	set(value):
		if tip_diameter == value:
			return
		tip_diameter = value
		_rebuild()
		edited.emit()
@export_range(0, 110, 1, "suffix:°") var travel := 45.0:
	set(value):
		travel = value
		edited.emit()
@export var direction := Direction.COUNTERCLOCKWISE:
	set(value):
		direction = value
		edited.emit()
@export var input_side := InputSide.LEFT:
	set(value):
		input_side = value
		edited.emit()
@export_range(0, 1, 0.01) var bounce := 0.5:
	set(value):
		bounce = value
		if physics_material_override:
			physics_material_override.bounce = bounce
		edited.emit()
@export var body_above_edge := false:
	set(value):
		if body_above_edge == value:
			return
		body_above_edge = value
		_rebuild()
		edited.emit()

var polygon: PackedVector2Array
var _collider: CollisionShape2D


func _ready() -> void:
	super._ready()
	if not Engine.is_editor_hint():
		physics_material_override = PhysicsMaterial.new()
		physics_material_override.bounce = bounce
	_collider = CollisionShape2D.new()
	_collider.debug_color = Color("#f1aa53")
	add_child(_collider, false, Node.INTERNAL_MODE_BACK)
	_rebuild()


func _draw() -> void:
	if not polygon.is_empty():
		draw_colored_polygon(polygon, Color("#edb66f"))


func pivot() -> Vector2:
	return Vector2(0.0, root_diameter * (-0.5 if body_above_edge else 0.5))


func _rebuild() -> void:
	if not is_instance_valid(_collider):
		return
	var root_radius := root_diameter * 0.5
	var tip_radius := tip_diameter * 0.5
	var root_center := pivot()
	var tip_center := Vector2(length, tip_radius * signf(root_center.y))
	# 上辺の端点を厳密に y = 0 に置き、円周の近似点と合わせて凸包を取る。
	var samples := PackedVector2Array([Vector2.ZERO, Vector2(length, 0.0)])
	for index in 32:
		if index == (8 if body_above_edge else 24):
			continue
		var normal := Vector2.from_angle(TAU * index / 32.0)
		samples.append(root_center + root_radius * normal)
		samples.append(tip_center + tip_radius * normal)
	polygon = Geometry2D.convex_hull(samples)
	polygon.resize(polygon.size() - 1)
	var shape := ConvexPolygonShape2D.new()
	shape.points = polygon
	_collider.shape = shape
	queue_redraw()
