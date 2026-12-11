@tool
extends Resource

const ARC_EPSILON := 0.0001
const CHORD_ERROR := 0.25

@export_storage var points := PackedVector2Array([Vector2.ZERO, Vector2(96, 0)])
@export_storage var radii := PackedFloat32Array([0.0, 0.0])
# 各頂点から次の頂点への膨らみ。開いた壁では最後の要素を使用しない。
@export_storage var bulges := PackedFloat32Array([0.0, 0.0])

var _legacy_in: PackedVector2Array
var _legacy_out: PackedVector2Array


func _init() -> void:
	resource_local_to_scene = true


func _set(property: StringName, value: Variant) -> bool:
	match property:
		&"incoming":
			_legacy_in = value
		&"outgoing":
			_legacy_out = value
		_:
			return false
	return true


func upgrade() -> void:
	if radii.size() != points.size():
		radii.resize(points.size())
	if _legacy_in.size() == points.size() and _legacy_out.size() == points.size():
		bulges.resize(points.size())
		for index in points.size():
			var next := (index + 1) % points.size()
			var a := points[index]
			var b := points[next]
			var middle := a.lerp(b, 0.5) + (_legacy_out[index] + _legacy_in[next]) * 0.375
			bulges[index] = bulge_at(a, b, middle)
		_legacy_in.clear()
		_legacy_out.clear()
	elif bulges.size() != points.size():
		bulges.resize(points.size())


static func bulge_at(a: Vector2, b: Vector2, point: Vector2) -> float:
	var chord := b - a
	if chord.is_zero_approx():
		return 0.0
	return clampf(chord.cross(point - a) * 2.0 / chord.length_squared(), -1.0, 1.0)


static func center(a: Vector2, b: Vector2, bulge: float) -> Vector2:
	var chord := b - a
	return a.lerp(b, 0.5) - chord.orthogonal() * ((bulge * bulge - 1.0) / (4.0 * bulge))


static func arc_point(a: Vector2, b: Vector2, bulge: float, t: float) -> Vector2:
	if absf(bulge) < ARC_EPSILON or a.is_equal_approx(b) or t <= 0.0 or t >= 1.0:
		return a.lerp(b, clampf(t, 0.0, 1.0))
	var origin := center(a, b, bulge)
	return origin + (a - origin).rotated(-4.0 * atan(bulge) * t)


static func split_bulge(bulge: float, t: float) -> float:
	return tan(atan(bulge) * t)


func copy() -> Resource:
	var result := duplicate()
	result.points = points.duplicate()
	result.radii = radii.duplicate()
	result.bulges = bulges.duplicate()
	return result


func matches(other: Resource) -> bool:
	return points == other.points and radii == other.radii and bulges == other.bulges


func reflected() -> Resource:
	var result := copy()
	result.points = Transform2D.FLIP_X * points
	for i in bulges.size():
		result.bulges[i] = -bulges[i]
	return result


func append(point: Vector2, radius := 0.0, bulge := 0.0) -> void:
	points.append(point)
	radii.append(radius)
	bulges.append(bulge)


func extend(point: Vector2, at_start: bool) -> void:
	if at_start:
		points.insert(0, point)
		radii.insert(0, 0.0)
		bulges.insert(0, 0.0)
	else:
		bulges[points.size() - 1] = 0.0
		append(point)


func edge_count(closed: bool) -> int:
	return maxi(0, points.size() - (0 if closed and points.size() >= 3 else 1))


func split(edge: int, t: float) -> void:
	var next := (edge + 1) % points.size()
	var bulge := clampf(bulges[edge], -1.0, 1.0)
	var point := arc_point(points[edge], points[next], bulge, t)
	bulges[edge] = split_bulge(bulge, t)
	points.insert(edge + 1, point)
	radii.insert(edge + 1, 0.0)
	bulges.insert(edge + 1, split_bulge(bulge, 1.0 - t))


func remove_vertex(index: int, closed: bool) -> void:
	var count := points.size()
	if closed or (index > 0 and index < count - 1):
		var previous := posmod(index - 1, count)
		var next := (index + 1) % count
		bulges[previous] = _merge_bulges(
			points[previous], points[index], points[next], bulges[previous], bulges[index]
		)
	points.remove_at(index)
	radii.remove_at(index)
	bulges.remove_at(index)
	if not closed and not bulges.is_empty():
		bulges[bulges.size() - 1] = 0.0


func inward_at(index: int) -> Vector2:
	if points.size() < 2 or (index != 0 and index != points.size() - 1):
		return Vector2.ZERO
	var edge := 0 if index == 0 else index - 1
	var chord := (points[edge + 1] - points[edge]).normalized()
	var angle := 2.0 * atan(clampf(bulges[edge], -1, 1))
	return chord.rotated(angle) if index == 0 else -chord.rotated(-angle)


func edge_parameter(edge: int, point: Vector2) -> float:
	var a := points[edge]
	var b := points[(edge + 1) % points.size()]
	var chord := b - a
	if chord.is_zero_approx():
		return 0.0
	var bulge := clampf(bulges[edge], -1.0, 1.0)
	if absf(bulge) < ARC_EPSILON:
		return clampf(chord.dot(point - a) / chord.length_squared(), 0.0, 1.0)

	var origin := center(a, b, bulge)
	var sweep := -4.0 * atan(bulge)
	var angle := fposmod((a - origin).angle_to(point - origin) * signf(sweep), TAU)
	if angle <= absf(sweep):
		return angle / absf(sweep)
	return 0.0 if point.distance_squared_to(a) < point.distance_squared_to(b) else 1.0


func corner_trims(closed: bool) -> PackedFloat32Array:
	var count := points.size()
	var requested := PackedFloat32Array()
	requested.resize(count)
	for i in count:
		var tangent := _corner_tangent(i, closed)
		if tangent > 0.0:
			requested[i] = maxf(radii[i], 0.0) / tangent

	var factors := PackedFloat32Array()
	factors.resize(count)
	factors.fill(1.0)
	for i in edge_count(closed):
		var next := (i + 1) % count
		var sum := requested[i] + requested[next]
		var length := points[i].distance_to(points[next])
		if sum > length:
			var factor := length / sum
			factors[i] = minf(factors[i], factor)
			factors[next] = minf(factors[next], factor)
	for i in count:
		requested[i] *= factors[i]
	return requested


func applied_radius(index: int, closed: bool) -> float:
	return corner_trims(closed)[index] * _corner_tangent(index, closed)


func tessellate(closed: bool) -> PackedVector2Array:
	var count := points.size()
	if count < 2:
		return points.duplicate()
	closed = closed and count >= 3
	var trims := corner_trims(closed)
	var line := PackedVector2Array()
	for i in count:
		var point := points[i]
		var previous := posmod(i - 1, count)
		var next := (i + 1) % count
		var bulge := clampf(bulges[i], -1.0, 1.0)
		if trims[i] > ARC_EPSILON:
			var before := (points[previous] - point).normalized()
			var after := (points[next] - point).normalized()
			var half := absf(before.angle_to(after)) * 0.5
			var radius := trims[i] * tan(half)
			var origin := point + (before + after).normalized() * (radius / sin(half))
			var start := point + before * trims[i]
			var end := point + after * trims[i]
			_append_point(line, start)
			_append_arc(line, origin, start, end, (start - origin).angle_to(end - origin))
		else:
			_append_point(line, point)
		if i < edge_count(closed) and absf(bulge) >= ARC_EPSILON:
			if not point.is_equal_approx(points[next]):
				var origin := center(point, points[next], bulge)
				_append_arc(line, origin, point, points[next], -4.0 * atan(bulge))
	if closed and not line[0].is_equal_approx(line[-1]):
		line.append(line[0])
	return line


func _corner_tangent(index: int, closed: bool) -> float:
	var count := points.size()
	if count < 3 or (not closed and (index == 0 or index == count - 1)):
		return 0.0
	var previous := posmod(index - 1, count)
	if absf(bulges[previous]) >= ARC_EPSILON or absf(bulges[index]) >= ARC_EPSILON:
		return 0.0
	var before := points[previous] - points[index]
	var after := points[(index + 1) % count] - points[index]
	if before.is_zero_approx() or after.is_zero_approx():
		return 0.0
	var angle := absf(before.angle_to(after))
	if angle < 0.001 or angle > PI - 0.001:
		return 0.0
	return tan(angle * 0.5)


static func _append_arc(
	line: PackedVector2Array, origin: Vector2, start: Vector2, end: Vector2, sweep: float
) -> void:
	var radius := origin.distance_to(start)
	var step := TAU / 24.0
	if radius > CHORD_ERROR:
		step = minf(step, 2.0 * acos(clampf(1.0 - CHORD_ERROR / radius, -1.0, 1.0)))
	var sections := clampi(ceili(absf(sweep) / maxf(step, 0.0001)), 1, 1024)
	for segment in range(1, sections):
		line.append(origin + (start - origin).rotated(sweep * float(segment) / sections))
	_append_point(line, end)


static func _append_point(line: PackedVector2Array, point: Vector2) -> void:
	if line.is_empty() or not line[-1].is_equal_approx(point):
		line.append(point)


static func _merge_bulges(a: Vector2, middle: Vector2, b: Vector2, left: float, right: float) -> float:
	if absf(left) < ARC_EPSILON or absf(right) < ARC_EPSILON or signf(left) != signf(right):
		return 0.0
	var angle := atan(left) + atan(right)
	if absf(angle) > PI * 0.25 + ARC_EPSILON:
		return 0.0
	var first := center(a, middle, left)
	var second := center(middle, b, right)
	if first.distance_to(second) > maxf(first.distance_to(a) * 0.0001, 0.001):
		return 0.0
	return clampf(tan(angle), -1.0, 1.0)
