@tool
extends Resource

@export_storage var points := PackedVector2Array([Vector2.ZERO, Vector2(96, 0)])
@export_storage var incoming := PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
@export_storage var outgoing := PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
@export_storage var radii := PackedFloat32Array([0.0, 0.0])


func _init() -> void:
	resource_local_to_scene = true


func insert(index: int, point: Vector2) -> void:
	points.insert(index, point)
	incoming.insert(index, Vector2.ZERO)
	outgoing.insert(index, Vector2.ZERO)
	radii.insert(index, 0.0)


func remove(index: int) -> void:
	points.remove_at(index)
	incoming.remove_at(index)
	outgoing.remove_at(index)
	radii.remove_at(index)


func copy() -> Resource:
	# Resource.duplicate() だけでは PackedArray の中身は共有される。
	var result := duplicate()
	result.points = points.duplicate()
	result.incoming = incoming.duplicate()
	result.outgoing = outgoing.duplicate()
	result.radii = radii.duplicate()
	return result


func reflected() -> Resource:
	var result := duplicate()
	var reflection := Transform2D(Vector2.LEFT, Vector2.DOWN, Vector2.ZERO)
	result.points = reflection * points
	result.incoming = reflection * incoming
	result.outgoing = reflection * outgoing
	result.radii = radii.duplicate()
	return result


func matches(other: Resource) -> bool:
	return (
		points == other.points
		and incoming == other.incoming
		and outgoing == other.outgoing
		and radii == other.radii
	)


func inward_at(index: int) -> Vector2:
	var at_start := index == 0
	var neighbor := 1 if at_start else index - 1
	var first := outgoing[index] if at_start else incoming[index]
	var second := incoming[neighbor] if at_start else outgoing[neighbor]
	var chord := points[neighbor] - points[index]
	for direction: Vector2 in [first, chord + second, chord]:
		if not direction.is_zero_approx():
			return direction.normalized()
	return Vector2.ZERO


func tessellate(closed: bool) -> PackedVector2Array:
	var curve := Curve2D.new()
	for index in points.size():
		var should_round := closed or (index > 0 and index < points.size() - 1)
		if not should_round or not _append_corner(curve, index):
			curve.add_point(points[index], incoming[index], outgoing[index])
	if closed and curve.point_count > 2:
		curve.add_point(curve.get_point_position(0), curve.get_point_in(0))
	return curve.tessellate(6, 3.0)


func _append_corner(curve: Curve2D, index: int) -> bool:
	var previous := posmod(index - 1, points.size())
	var next := (index + 1) % points.size()
	if radii[index] <= 0.0 or not (
		outgoing[previous].is_zero_approx() and incoming[index].is_zero_approx()
		and outgoing[index].is_zero_approx() and incoming[next].is_zero_approx()
	):
		return false

	var point := points[index]
	var before := points[previous] - point
	var after := points[next] - point
	if before.is_zero_approx() or after.is_zero_approx():
		return false
	var toward_previous := before.normalized()
	var toward_next := after.normalized()
	var interior := absf(toward_previous.angle_to(toward_next))
	if interior < 0.001 or interior > PI - 0.001:
		return false
	var tangent := tan(interior * 0.5)
	var trim := minf(radii[index] / tangent, minf(before.length(), after.length()) * 0.49)
	# 円弧の接線を保つ3次ベジェ近似。共有辺の半分未満で止める。
	var control := (4.0 / 3.0) * tan((PI - interior) * 0.25) * (trim * tangent)
	curve.add_point(point + toward_previous * trim, Vector2.ZERO, -toward_previous * control)
	curve.add_point(point + toward_next * trim, -toward_next * control, Vector2.ZERO)
	return true
