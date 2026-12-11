@tool
extends RefCounted

const Wall = preload("res://experiments/playfield/wall.gd")
const Outline = preload("res://experiments/playfield/wall_outline.gd")
const Flipper = preload("res://experiments/playfield/flipper.gd")

const AXIS := &"_playfield_axis_x"
const PAIRS := &"_playfield_pairs"
const ID := &"_playfield_id"
const HALF := &"_playfield_half"

const WALL_PROPERTIES: Array[StringName] = [&"closed", &"outline", &"bounce", &"line_color", &"line_width"]
const FLIPPER_PROPERTIES: Array[StringName] = [
	&"length", &"root_diameter", &"tip_diameter", &"travel", &"bounce",
	&"direction", &"input_side", &"body_above_edge",
]
const BUMPER_PROPERTIES: Array[StringName] = [&"radius", &"bounce"]


static func snapshot(node: Node2D) -> Dictionary:
	var state := {&"transform": node.transform}
	var properties := BUMPER_PROPERTIES
	if node is Wall:
		properties = WALL_PROPERTIES
	elif node is Flipper:
		properties = FLIPPER_PROPERTIES
	for property in properties:
		state[property] = node.get(property)
	if node is Wall:
		state[HALF] = node.get_meta(HALF) if node.has_meta(HALF) else null
	return state


static func value(node: Node2D, key: StringName) -> Variant:
	if key == HALF:
		return node.get_meta(HALF) if node.has_meta(HALF) else null
	return node.get(key)


static func apply(node: Node2D, state: Dictionary) -> void:
	for key: StringName in state:
		var target: Variant = state[key]
		if equal(value(node, key), target):
			continue
		if key == HALF:
			node.set_meta(key, target)
		else:
			node.set(key, target)


static func equal(a: Variant, b: Variant) -> bool:
	if a is Outline and b is Outline:
		return a.matches(b)
	if a is Transform2D and b is Transform2D:
		return a.is_equal_approx(b)
	return a == b


static func reflection(axis: float) -> Transform2D:
	return Transform2D(Vector2.LEFT, Vector2.DOWN, Vector2(2.0 * axis, 0.0))


static func parent_transform(node: Node2D) -> Transform2D:
	var parent := node.get_parent() as CanvasItem
	return parent.get_global_transform() if parent and not node.top_level else Transform2D.IDENTITY


static func relative(field: Node2D, node: Node2D, transform: Transform2D) -> Transform2D:
	return field.global_transform.affine_inverse() * parent_transform(node) * transform


static func object_state(
	field: Node2D, target: Node2D, source: Node2D, state: Dictionary, axis: float
) -> Dictionary:
	var result := state.duplicate()
	var local := Transform2D.FLIP_X if source is Wall else Transform2D.FLIP_Y
	var reflected := reflection(axis) * relative(field, source, state.transform) * local
	result.transform = parent_transform(target).affine_inverse() * field.global_transform * reflected
	result.erase(HALF)
	if source is Wall:
		result.outline = (state.outline as Outline).reflected()
	elif source is Flipper:
		result.direction = -int(state.direction)
		result.input_side = 1 - int(state.input_side)
		result.body_above_edge = not state.body_above_edge
	return result


static func new_half(shape: Outline, closed: bool, local: Transform2D, axis: float) -> Dictionary:
	if shape.points.size() < 2:
		return {}
	var first_on_axis := absf((local * shape.points[0]).x - axis) <= 0.01
	var last_on_axis := absf((local * shape.points[-1]).x - axis) <= 0.01
	if not closed and first_on_axis and not last_on_axis:
		shape = _reverse_open_half(shape)
		last_on_axis = true
	var positive := false
	var negative := false
	for index in shape.points.size():
		var x := (local * shape.points[index]).x - axis
		positive = positive or x > 0.01
		negative = negative or x < -0.01
		if absf(x) <= 0.01 and (index != shape.points.size() - 1 and (index != 0 or not closed)):
			return {}
	if positive == negative:
		return {}

	return {
		"outline": shape.copy(), "first": closed and first_on_axis, "last": last_on_axis,
		"begin": 0.0, "end": 0.0,
	}


static func compose(data: Dictionary, closed: bool, local: Transform2D, axis: float) -> Outline:
	var half := data.outline as Outline
	var result := half.copy() as Outline
	var inverse := local.affine_inverse()
	var flip := inverse * reflection(axis) * local
	var count := half.points.size()
	var first := closed and bool(data.first)
	var last := bool(data.last)
	if first:
		result.points[0] = on_axis(half.points[0], local, axis)
	if last:
		result.points[count - 1] = on_axis(half.points[count - 1], local, axis)
		result.bulges[count - 1] = half.bulges[count - 2]
	else:
		result.bulges[count - 1] = data.end

	var start_index := count - (2 if last else 1)
	for index in range(start_index, 0 if first else -1, -1):
		# 鏡映と頂点列の逆順の両方で符号が変わるため、片側の膨らみをそのまま使う。
		var bulge: float = half.bulges[index - 1] if index > 0 else (data.begin if closed else 0.0)
		result.append(flip * half.points[index], half.radii[index], bulge)
	return result


static func on_axis(point: Vector2, local: Transform2D, axis: float) -> Vector2:
	var field_point := local * point
	field_point.x = axis
	return local.affine_inverse() * field_point


static func seam(data: Dictionary, closed: bool, edge: int, size: int) -> StringName:
	var half := data.outline as Outline
	if not data.last and edge == half.points.size() - 1:
		return &"end"
	if closed and not data.first and edge == size - 1:
		return &"begin"
	return &""


static func split_seam(data: Dictionary, edge: StringName, midpoint: Vector2) -> void:
	var half := data.outline as Outline
	var bulge := Outline.split_bulge(data[edge], 0.5)
	if edge == &"end":
		data.last = true
		half.bulges[half.points.size() - 1] = bulge
		half.append(midpoint)
	else:
		data.first = true
		half.extend(midpoint, true)
		half.bulges[0] = bulge


static func remove_shared(data: Dictionary, index: int) -> void:
	var half := data.outline as Outline
	if index == 0 and data.first:
		data.first = false
		data.begin = _join_seam(half.bulges[0])
	elif index == half.points.size() - 1 and data.last:
		data.last = false
		data.end = _join_seam(half.bulges[index - 1])
	half.remove_vertex(index, false)


static func _join_seam(bulge: float) -> float:
	return tan(clampf(2.0 * atan(bulge), -PI * 0.25, PI * 0.25))


static func _reverse_open_half(shape: Outline) -> Outline:
	var result := shape.copy() as Outline
	result.points.reverse()
	result.radii.reverse()
	for i in range(result.points.size() - 1):
		result.bulges[i] = -shape.bulges[shape.points.size() - 2 - i]
	result.bulges[result.points.size() - 1] = 0.0
	return result
