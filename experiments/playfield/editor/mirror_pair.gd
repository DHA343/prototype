@tool
extends Node

const Wall = preload("res://experiments/playfield/wall.gd")
const Flipper = preload("res://experiments/playfield/flipper.gd")
const Outline = preload("res://experiments/playfield/wall_outline.gd")
const WALL_PROPERTIES: Array[StringName] = [&"closed", &"bounce", &"line_color", &"line_width"]
const FLIPPER_PROPERTIES: Array[StringName] = [
	&"length", &"root_diameter", &"tip_diameter", &"travel", &"bounce",
]

@export var source: Node2D
@export var target: Node2D


func _validate_property(property: Dictionary) -> void:
	# NodePath への変換には @export の型ヒントが必要。関係の編集はメニューに集約する。
	if property.name in [&"source", &"target"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR


func synchronize(field: Node2D, axis: float) -> void:
	if not is_instance_valid(source) or not is_instance_valid(target):
		return
	if not field.is_ancestor_of(source) or not field.is_ancestor_of(target):
		return

	var reflection := Transform2D(Vector2.LEFT, Vector2.DOWN, Vector2(axis * 2.0, 0.0))
	var local_reflection := Transform2D.FLIP_X if source is Wall else Transform2D.FLIP_Y
	var field_transform := field.global_transform
	var desired := (
		field_transform * reflection * field_transform.affine_inverse()
		* source.global_transform * local_reflection
	)
	if not target.global_transform.is_equal_approx(desired):
		target.global_transform = desired

	if source is Wall and target is Wall:
		var reflected := (source as Wall).outline.reflected() as Outline
		if not (target as Wall).outline.matches(reflected):
			(target as Wall).outline = reflected
		_copy_properties(WALL_PROPERTIES)
	elif source is Flipper and target is Flipper:
		var from := source as Flipper
		var to := target as Flipper
		_copy_properties(FLIPPER_PROPERTIES)
		if to.body_above_edge == from.body_above_edge:
			to.body_above_edge = not from.body_above_edge
		to.direction = -from.direction as Flipper.Direction
		to.input_side = (
			Flipper.InputSide.RIGHT if from.input_side == Flipper.InputSide.LEFT
			else Flipper.InputSide.LEFT
		)


func _copy_properties(properties: Array[StringName]) -> void:
	for property in properties:
		var value: Variant = source.get(property)
		if target.get(property) != value:
			target.set(property, value)
