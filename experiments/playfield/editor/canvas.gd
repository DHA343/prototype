@tool
extends RefCounted

const Wall = preload("res://experiments/playfield/wall.gd")
const Outline = preload("res://experiments/playfield/wall_outline.gd")
const Flipper = preload("res://experiments/playfield/flipper.gd")
const Bumper = preload("res://experiments/playfield/bumper.gd")
const Mirrors = preload("res://experiments/playfield/editor/mirrors.gd")
const Guides = preload("res://experiments/playfield/editor/guides.gd")

enum Drag {
	NONE,
	VERTEX,
	ARC,
	MOVE,
	ROTATE,
	DIMENSION,
}
enum Place {
	NONE,
	WALL,
	FLIPPER,
	BUMPER,
	EXTEND,
}

var workbench: EditorPlugin
var selected: Node2D
var vertex := -1
var placement := Place.NONE
var draft := PackedVector2Array()
var cursor: Vector2
var has_cursor := false
var candidate: Dictionary
var width := 1.0

var _extend_first := false
var _drag := Drag.NONE
var _edge := -1
var _dimension: StringName
var _start_screen: Vector2
var _last_screen: Vector2
var _anchor_offset: Vector2
var _start_field: Transform2D
var _start_angle: float
var _start_local: Vector2
var _changed := false


func set_selection(node: Node2D) -> void:
	if node == selected:
		return
	cancel()
	selected = node
	vertex = -1


func start_placement(mode: Place) -> void:
	cancel()
	placement = mode


func cancel() -> void:
	if _drag != Drag.NONE:
		workbench.finish_preview(false)
	_drag = Drag.NONE
	placement = Place.NONE
	draft.clear()
	candidate.clear()
	has_cursor = false
	workbench.refresh()


func input(event: InputEvent) -> bool:
	if event is InputEventKey:
		return _key(event)
	if event is InputEventMouseMotion:
		var mouse := event as InputEventMouseMotion
		if placement != Place.NONE:
			_placement_cursor(mouse.position, mouse.shift_pressed)
			workbench.refresh()
		if _drag != Drag.NONE:
			if mouse.button_mask & MOUSE_BUTTON_MASK_LEFT:
				_move(mouse.position, mouse.shift_pressed)
			else:
				cancel()
			return true
		return placement != Place.NONE
	if event is not InputEventMouseButton:
		return false
	var button := event as InputEventMouseButton
	if button.button_index == MOUSE_BUTTON_RIGHT and button.pressed:
		return _right_click(button.position)
	if button.button_index != MOUSE_BUTTON_LEFT:
		return false
	if not button.pressed:
		if _drag == Drag.NONE:
			return placement != Place.NONE
		if _changed:
			_move(button.position, button.shift_pressed)
		workbench.finish_preview(_changed)
		_drag = Drag.NONE
		candidate.clear()
		workbench.refresh()
		return true
	if Input.is_physical_key_pressed(KEY_SPACE) or button.meta_pressed:
		return false
	if placement != Place.NONE:
		_place(button.position, button.shift_pressed)
		return true
	return _press(button)


func set_radius(value: float) -> void:
	if not is_instance_valid(selected) or selected is not Wall or vertex < 0:
		return
	var wall := selected as Wall
	var data := _edit_wall(wall)
	var outline := _source_outline(data)
	if vertex >= outline.points.size() or is_equal_approx(value, outline.radii[vertex]):
		return
	outline.radii[vertex] = value
	workbench.commit_edit("丸め半径を変更", wall, data)


func remove_vertex() -> void:
	if not is_instance_valid(selected) or selected is not Wall or vertex < 0:
		return
	var wall := selected as Wall
	var data := _edit_wall(wall)
	var outline := _source_outline(data)
	var half: Variant = data[Mirrors.HALF]
	if vertex >= outline.points.size():
		return
	if half:
		if outline.points.size() <= 2:
			return
		Mirrors.remove_shared(half, vertex)
	else:
		if outline.points.size() <= (3 if wall.closed else 2):
			return
		outline.remove_vertex(vertex, wall.closed)
	vertex = mini(vertex, outline.points.size() - 1)
	workbench.commit_edit("頂点を削除", wall, data)


func begin_extension() -> bool:
	if not is_instance_valid(selected) or selected is not Wall or selected.closed:
		return false
	var half := workbench.half_for(selected) as Dictionary
	if vertex != 0 and (not half.is_empty() or vertex != selected.outline.points.size() - 1):
		return false
	_extend_first = vertex == 0
	start_placement(Place.EXTEND)
	return true


func near_endpoint(screen: Vector2, source: Node2D) -> Dictionary:
	var best := 14.0 * EditorInterface.get_editor_scale()
	var match_point: Dictionary
	var target: Node2D = workbench.target_for(source) if source else null
	for node: Node2D in workbench.objects:
		if node == source or node == target or node is not Wall or not node.is_visible_in_tree():
			continue
		var wall := node as Wall
		if wall.closed or wall.outline.points.size() < 2:
			continue
		var view := Guides.projection(wall)
		for index: int in [0, wall.outline.points.size() - 1]:
			var point := wall.outline.points[index]
			var distance := screen.distance_to(view * point)
			if distance < best:
				best = distance
				match_point = {
					"screen": view * point,
					"position": workbench.field.to_local(wall.to_global(point)),
					"tangent": _relative(wall).basis_xform(-wall.outline.inward_at(index)),
				}
	return match_point


func _press(event: InputEventMouseButton) -> bool:
	var screen := event.position
	var item := selected
	if is_instance_valid(item) and workbench.source_for(item) == null:
		var wall := item as Wall
		if wall and event.alt_pressed:
			var hit_vertex := _vertex_at(wall, screen)
			if hit_vertex >= 0:
				vertex = hit_vertex
				if begin_extension():
					_placement_cursor(screen, event.shift_pressed)
					workbench.refresh()
				return true
			return _insert(wall, screen)

		if event.ctrl_pressed and not event.alt_pressed:
			var over_handle := false
			if wall:
				over_handle = _vertex_at(wall, screen) >= 0 or _arc_at(wall, screen) >= 0
			else:
				over_handle = not _dimension_at(item, screen).is_empty()
			if over_handle:
				_begin(item, Drag.MOVE, screen)
				return true

		if not event.ctrl_pressed and not event.alt_pressed:
			if screen.distance_to(Guides.rotation_handle(item)) < _pick_radius():
				_begin(item, Drag.ROTATE, screen)
				return true
			if wall:
				vertex = _vertex_at(wall, screen)
				if vertex >= 0:
					_begin(item, Drag.VERTEX, screen)
					workbench.refresh()
					return true
				_edge = _arc_at(wall, screen)
				if _edge >= 0:
					_begin(item, Drag.ARC, screen)
					return true
			else:
				_dimension = _dimension_at(item, screen)
				if not _dimension.is_empty():
					_begin(item, Drag.DIMENSION, screen)
					return true
		if (not event.alt_pressed and _hits(item, screen)) or (
			item is Flipper and screen.distance_to(Guides.projection(item).origin) < _pick_radius()
		):
			_begin(item, Drag.MOVE, screen)
			return true

	var hit := _object_at(screen)
	if hit:
		workbench.select_object(hit, event.shift_pressed)
		return true
	if is_instance_valid(selected) and not event.shift_pressed and not event.alt_pressed:
		workbench.select_object(workbench.field)
		return true
	return false


func _key(event: InputEventKey) -> bool:
	if event.keycode == KEY_SHIFT:
		if _drag != Drag.NONE:
			_move(_last_screen, event.pressed)
			return true
		if placement != Place.NONE and has_cursor:
			_placement_cursor(_last_screen, event.pressed)
			workbench.refresh()
			return true
	if not event.pressed:
		return false
	if event.keycode == KEY_ESCAPE and (_drag != Drag.NONE or placement != Place.NONE):
		cancel()
		return true
	if event.keycode == KEY_ENTER and placement == Place.WALL:
		_finish_wall()
		return true
	if not is_instance_valid(selected) or event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return false
	var locked: bool = workbench.source_for(selected) != null
	if event.keycode == KEY_DELETE:
		if not locked and vertex >= 0:
			remove_vertex()
			return true
		return locked
	var shifts := {
		KEY_LEFT: Vector2.LEFT, KEY_RIGHT: Vector2.RIGHT,
		KEY_UP: Vector2.UP, KEY_DOWN: Vector2.DOWN,
	}
	if not shifts.has(event.keycode):
		return false
	if not locked:
		var transform := _relative(selected)
		var snapping: bool = workbench.position_snap != event.shift_pressed
		transform.origin += shifts[event.keycode] * (workbench.interval if snapping else 1.0)
		transform.origin = _snap(transform.origin, event.shift_pressed)
		workbench.commit_edit("オブジェクトを移動", selected, {&"transform": _local(selected, transform)})
	return true


func _right_click(screen: Vector2) -> bool:
	if placement == Place.WALL and draft.size() >= 2:
		_finish_wall()
		return true
	if placement != Place.NONE or _drag != Drag.NONE:
		cancel()
		return true
	var hit := _object_at(screen)
	if not hit:
		return false
	if hit != selected:
		workbench.select_object(hit)
	if hit is Wall and workbench.source_for(hit) == null:
		vertex = _vertex_at(hit, screen)
	workbench.open_context(screen)
	workbench.refresh()
	return true


func _begin(item: Node2D, mode: Drag, screen: Vector2) -> void:
	_drag = mode
	_start_screen = screen
	_last_screen = screen
	_changed = false
	_start_field = _relative(item)
	var in_field := _field_point(screen)
	_anchor_offset = _start_field.origin - in_field
	_start_angle = (in_field - _start_field.origin).angle()
	_start_local = Guides.projection(item).affine_inverse() * screen
	workbench.begin_preview(item)


func _move(screen: Vector2, shift: bool) -> void:
	_last_screen = screen
	if not _changed and _start_screen.distance_to(screen) < 2.0:
		return
	_changed = true
	var data: Dictionary
	var item := selected
	var local := Guides.projection(item).affine_inverse() * screen
	var initial: Dictionary = workbench.preview_start
	candidate.clear()
	match _drag:
		Drag.VERTEX, Drag.ARC:
			var wall := item as Wall
			data = _edit_wall(wall, initial)
			var outline := _source_outline(data)
			if _drag == Drag.VERTEX:
				var original := outline.points[vertex]
				var desired := _start_field * (local + original - _start_local)
				var half: Variant = data[Mirrors.HALF]
				if workbench.endpoint_snap and not wall.closed and (
					vertex == 0 or (not half and vertex == outline.points.size() - 1)
				):
					candidate = near_endpoint(screen, item)
				var snapped: Vector2 = candidate.position if candidate else _snap(desired, shift)
				outline.points[vertex] = _start_field.affine_inverse() * snapped
				if half and ((half.first and vertex == 0) or (
					half.last and vertex == outline.points.size() - 1
				)):
					outline.points[vertex] = Mirrors.on_axis(
						outline.points[vertex], _start_field, workbench.axis()
					)
			else:
				var full := initial.outline as Outline
				var half: Variant = data[Mirrors.HALF]
				var key := Mirrors.seam(half, wall.closed, _edge, full.points.size()) if half else &""
				var bulge := Outline.bulge_at(full.points[_edge], full.points[
					(_edge + 1) % full.points.size()
				], local)
				if key.is_empty():
					outline.bulges[_edge] = bulge
				else:
					half[key] = bulge
		Drag.MOVE:
			var transform := _start_field
			transform.origin = _snap(_field_point(screen) + _anchor_offset, shift)
			if item is Flipper and workbench.endpoint_snap:
				var anchor := Guides.projection(workbench.field) * (_field_point(screen) + _anchor_offset)
				candidate = near_endpoint(anchor, item)
				if candidate and not candidate.tangent.is_zero_approx():
					transform.origin = candidate.position
					transform = _turned(transform, candidate.tangent.angle() - transform.x.angle())
			data = {&"transform": _local(item, transform)}
		Drag.ROTATE:
			var pointer := _field_point(screen) - _start_field.origin
			var initial_angle := _start_field.x.angle()
			var angle := initial_angle + angle_difference(_start_angle, pointer.angle())
			if workbench.angle_snap != shift:
				angle = snappedf(angle, deg_to_rad(workbench.angle_step))
			data = {&"transform": _local(item, _turned(_start_field, angle - initial_angle))}
		Drag.DIMENSION:
			var initial_value := float(initial[_dimension])
			var delta := local - _start_local
			if item is Bumper:
				data = {_dimension: clampf(initial_value + delta.x, 4.0, 120.0)}
			elif _dimension == &"length":
				data = {_dimension: clampf(initial_value + delta.x, 24.0, 320.0)}
			else:
				var side := -1.0 if item.body_above_edge else 1.0
				var maximum := 80.0 if _dimension == &"root_diameter" else 64.0
				data = {_dimension: clampf(initial_value + delta.y * side, 4.0, maximum)}
	workbench.preview(data)


func _insert(wall: Wall, screen: Vector2) -> bool:
	var full := wall.outline
	var data := _edit_wall(wall)
	var outline := _source_outline(data)
	var half: Variant = data[Mirrors.HALF]
	var view := Guides.projection(wall)
	var local := view.affine_inverse() * screen
	var trims := full.corner_trims(wall.closed)
	var best := _pick_radius()
	var chosen := -1
	var parameter := 0.0
	var seam: StringName
	for edge in full.edge_count(wall.closed):
		var key := Mirrors.seam(half, wall.closed, edge, full.points.size()) if half else &""
		if half and key.is_empty() and edge >= outline.points.size() - 1:
			continue
		var next := (edge + 1) % full.points.size()
		var length := full.points[edge].distance_to(full.points[next])
		if length < 0.001:
			continue
		var t := full.edge_parameter(edge, local)
		if not key.is_empty():
			t = 0.5
		if t <= (trims[edge] + 0.001) / length or t >= 1.0 - (trims[next] + 0.001) / length:
			continue
		var point := Outline.arc_point(full.points[edge], full.points[next], full.bulges[edge], t)
		var distance := screen.distance_to(view * point)
		if distance < best:
			chosen = edge
			best = distance
			parameter = t
			seam = key
	if chosen == -1:
		return false
	if seam.is_empty():
		outline.split(chosen, parameter)
		vertex = chosen + 1
	else:
		var next := (chosen + 1) % full.points.size()
		Mirrors.split_seam(half, seam, Outline.arc_point(
			full.points[chosen], full.points[next], full.bulges[chosen], 0.5
		))
		vertex = 0 if seam == &"begin" else outline.points.size() - 1
	workbench.commit_edit("区間上に頂点を挿入", wall, data)
	return true


func _place(screen: Vector2, shift: bool) -> void:
	_placement_cursor(screen, shift)
	match placement:
		Place.WALL:
			if draft.is_empty() or not draft[-1].is_equal_approx(cursor):
				draft.append(cursor)
			workbench.refresh()
		Place.EXTEND:
			var wall := selected as Wall
			var data := _edit_wall(wall)
			var outline := _source_outline(data)
			var local := _relative(wall).affine_inverse() * cursor
			if local.is_equal_approx(outline.points[0 if _extend_first else -1]):
				return
			outline.extend(local, _extend_first)
			vertex = 0 if _extend_first else outline.points.size() - 1
			placement = Place.NONE
			candidate.clear()
			workbench.commit_edit("壁を延長", wall, data)
		Place.FLIPPER, Place.BUMPER:
			var name := &"flipper" if placement == Place.FLIPPER else &"bumper"
			var angle := 0.0
			if name == &"flipper" and candidate and not candidate.tangent.is_zero_approx():
				angle = candidate.tangent.angle()
			placement = Place.NONE
			candidate.clear()
			workbench.place_item(name, Transform2D(angle, cursor))


func _finish_wall() -> void:
	if draft.size() < 2:
		return
	var data := draft.duplicate()
	var closed := data.size() > 3 and data[0].is_equal_approx(data[-1])
	if closed:
		data.remove_at(data.size() - 1)
	placement = Place.NONE
	draft.clear()
	candidate.clear()
	workbench.place_wall(data, closed)


func _placement_cursor(screen: Vector2, shift: bool) -> void:
	_last_screen = screen
	cursor = _snap(_field_point(screen), shift)
	candidate.clear()
	if workbench.endpoint_snap and placement != Place.BUMPER:
		candidate = near_endpoint(screen, selected if placement == Place.EXTEND else null)
		if candidate and (placement != Place.FLIPPER or not candidate.tangent.is_zero_approx()):
			cursor = candidate.position
	if placement == Place.WALL and draft.size() >= 3:
		if screen.distance_to(Guides.projection(workbench.field) * draft[0]) < _pick_radius():
			cursor = draft[0]
	has_cursor = true


func _object_at(screen: Vector2) -> Node2D:
	for index in range(workbench.objects.size() - 1, -1, -1):
		var item := workbench.objects[index] as Node2D
		if item.is_visible_in_tree() and _hits(item, screen):
			return item
	return null


func _hits(item: Node2D, screen: Vector2) -> bool:
	var view := Guides.projection(item)
	if item is Wall:
		var line: PackedVector2Array = view * item.line
		for index in range(1, line.size()):
			if screen.distance_to(Geometry2D.get_closest_point_to_segment(
				screen, line[index - 1], line[index]
			)) < _pick_radius():
				return true
		return false
	var local := view.affine_inverse() * screen
	if item is Flipper:
		return Geometry2D.is_point_in_polygon(local, item.polygon)
	return local.length() <= item.radius


func _vertex_at(wall: Wall, screen: Vector2) -> int:
	var half: Dictionary = workbench.half_for(wall)
	var count: int = wall.outline.points.size() if half.is_empty() else half.outline.points.size()
	var view := Guides.projection(wall)
	var best := _pick_radius()
	var hit := -1
	for index in count:
		var distance := screen.distance_to(view * wall.outline.points[index])
		if distance < best:
			best = distance
			hit = index
	return hit


func _arc_at(wall: Wall, screen: Vector2) -> int:
	var half: Dictionary = workbench.half_for(wall)
	var shape := wall.outline
	var view := Guides.projection(wall)
	var best := _pick_radius()
	var hit := -1
	for index in shape.edge_count(wall.closed):
		if not half.is_empty() and index >= half.outline.points.size() - 1:
			if Mirrors.seam(half, wall.closed, index, shape.points.size()).is_empty():
				continue
		var a := shape.points[index]
		var b := shape.points[(index + 1) % shape.points.size()]
		if a.is_equal_approx(b):
			continue
		var distance := screen.distance_to(view * Outline.arc_point(a, b, shape.bulges[index], 0.5))
		if distance < best:
			best = distance
			hit = index
	return hit


func _dimension_at(item: Node2D, screen: Vector2) -> StringName:
	var view := Guides.projection(item)
	var handles := Guides.flipper_handles(item) if item is Flipper else {&"radius": Vector2(item.radius, 0)}
	for key: StringName in handles:
		if screen.distance_to(view * handles[key]) < _pick_radius():
			return key
	return &""


func _edit_wall(wall: Wall, original: Dictionary = {}) -> Dictionary:
	var state := Mirrors.snapshot(wall) if original.is_empty() else original.duplicate()
	if state[Mirrors.HALF] != null:
		var half: Dictionary = state[Mirrors.HALF].duplicate()
		half.outline = half.outline.copy()
		state[Mirrors.HALF] = half
	else:
		state.outline = state.outline.copy()
	return state


func _source_outline(data: Dictionary) -> Outline:
	var half: Variant = data[Mirrors.HALF]
	return (half.outline if half else data.outline) as Outline


func _local(node: Node2D, transform: Transform2D) -> Transform2D:
	return Mirrors.parent_transform(node).affine_inverse() * workbench.field.global_transform * transform


func _relative(node: Node2D) -> Transform2D:
	return Mirrors.relative(workbench.field, node, node.transform)


func _field_point(screen: Vector2) -> Vector2:
	return Guides.projection(workbench.field).affine_inverse() * screen


func _snap(point: Vector2, shift: bool) -> Vector2:
	return point.snapped(Vector2.ONE * workbench.interval) if workbench.position_snap != shift else point


func _pick_radius() -> float:
	return 9.0 * EditorInterface.get_editor_scale()


static func _turned(transform: Transform2D, radians: float) -> Transform2D:
	return Transform2D(transform.x.rotated(radians), transform.y.rotated(radians), transform.origin)
