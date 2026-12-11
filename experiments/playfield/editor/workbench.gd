@tool
extends EditorPlugin

enum Command {
	ADD_WALL,
	ADD_FLIPPER,
	ADD_BUMPER,
	INSERT,
	REMOVE,
	HANDLES,
	JOIN,
	MIRROR,
	UNLINK,
	AXIS,
	GRID,
	COLLISION,
}
enum Pick {
	NONE,
	INSERT,
	JOIN,
}

const Wall = preload("res://experiments/playfield/wall.gd")
const Outline = preload("res://experiments/playfield/wall_outline.gd")
const Flipper = preload("res://experiments/playfield/flipper.gd")
const BUMPER = preload("res://experiments/playfield/bumper.tscn")
const MirrorPair = preload("res://experiments/playfield/editor/mirror_pair.gd")
const AXIS_META := &"playfield_axis_x"
const POINT_COLOR := Color("#b4e5f0")
const ACTIVE_COLOR := Color("#ffe699")
const HANDLE_COLOR := Color("#eea9e6")
const COLLISION_COLOR := Color("#55edbb")

var _bar: HBoxContainer
var _menu: MenuButton
var _points: Button
var _radius: SpinBox
var _status: Label
var _number_dialog: ConfirmationDialog
var _number: SpinBox
var _field: Node2D
var _selected: Node2D
var _pairs: Array[MirrorPair] = []
var _vertex := -1
var _pick := Pick.NONE
var _drag_slot := -1
var _drag_start: Vector2
var _drag_offset: Vector2
var _grid_step := 0.0
var _show_collision := false
var _refresh_delay := 0.0
var _number_command := Command.AXIS


func _enter_tree() -> void:
	_build_controls()
	set_force_draw_over_forwarding_enabled()
	EditorInterface.get_selection().selection_changed.connect(_on_selection_changed)
	scene_changed.connect(_on_scene_changed)
	_on_scene_changed(EditorInterface.get_edited_scene_root())


func _exit_tree() -> void:
	_cancel_interaction()
	EditorInterface.get_selection().selection_changed.disconnect(_on_selection_changed)
	remove_control_from_container(CONTAINER_CANVAS_EDITOR_MENU, _bar)
	remove_control_from_container(CONTAINER_CANVAS_EDITOR_BOTTOM, _status)
	_bar.queue_free()
	_status.queue_free()
	_number_dialog.queue_free()


func _process(delta: float) -> void:
	_refresh_delay -= delta
	if _refresh_delay > 0.0:
		return
	_refresh_delay = 0.08
	_sync_mirrors()
	_update_controls()
	if _selected or not _pairs.is_empty():
		update_overlays()


func _apply_changes() -> void:
	_sync_mirrors()


func _handles(object: Object) -> bool:
	return object is Wall or object is Flipper


func _forward_canvas_gui_input(event: InputEvent) -> bool:
	if not is_instance_valid(_selected) or not _selected.is_visible_in_tree():
		return false
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if _pick != Pick.NONE or _drag_slot >= 0:
			_cancel_interaction()
			return true
	if event is InputEventMouseMotion and _drag_slot >= 0:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			_preview_drag(event.position)
		else:
			_cancel_interaction()
		return true
	if event is not InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT:
		return false
	if not event.pressed:
		if _drag_slot >= 0:
			_commit_drag()
			return true
		return false
	if event.alt_pressed or event.ctrl_pressed or event.meta_pressed or event.shift_pressed:
		return false
	if Input.is_physical_key_pressed(KEY_SPACE):
		return false
	if _pick == Pick.INSERT:
		_insert_vertex(event.position)
		return true
	if _pick == Pick.JOIN:
		_join_endpoint(event.position)
		return true
	return _points.button_pressed and _start_drag(event.position)


func _forward_canvas_force_draw_over_viewport(overlay: Control) -> void:
	if not is_instance_valid(_field):
		return
	if not _pairs.is_empty():
		_draw_axis(overlay)
	if is_instance_valid(_selected) and _selected.is_visible_in_tree():
		if _selected is Wall and _points.button_pressed:
			_draw_vertices(overlay, _selected as Wall)
		elif _selected is Flipper:
			_draw_flipper(overlay, _selected as Flipper)
	if _pick == Pick.JOIN:
		for wall in _walls():
			if wall != _selected and not wall.closed:
				var canvas := _editor_transform(wall)
				for vertex: int in [0, wall.outline.points.size() - 1]:
					overlay.draw_arc(
						canvas * wall.outline.points[vertex], 8, 0, TAU, 20, ACTIVE_COLOR, 2, true
					)
	if _show_collision and is_instance_valid(_selected):
		_draw_collision(overlay)


func _build_controls() -> void:
	_bar = HBoxContainer.new()
	_menu = MenuButton.new()
	_menu.text = "Playfield"
	var popup := _menu.get_popup()
	popup.add_item("Add Wall", Command.ADD_WALL)
	popup.add_item("Add Flipper", Command.ADD_FLIPPER)
	popup.add_item("Add Bumper", Command.ADD_BUMPER)
	popup.add_separator()
	popup.add_item("Insert Point", Command.INSERT)
	popup.add_item("Delete Point", Command.REMOVE)
	popup.add_item("Toggle Curve Handles", Command.HANDLES)
	popup.add_item("Join to Wall Endpoint", Command.JOIN)
	popup.add_separator()
	popup.add_item("Create Mirror", Command.MIRROR)
	popup.add_item("Unlink Mirror", Command.UNLINK)
	popup.add_item("Mirror Axis X…", Command.AXIS)
	popup.add_item("Point Grid Step…", Command.GRID)
	popup.add_check_item("Show Selected Collision", Command.COLLISION)
	popup.id_pressed.connect(_on_command)
	_menu.about_to_popup.connect(_update_controls)
	_bar.add_child(_menu)

	_points = Button.new()
	_points.text = "Points"
	_points.toggle_mode = true
	_points.focus_mode = Control.FOCUS_NONE
	_points.tooltip_text = "Drag a point or curve handle. Use Playfield for point commands."
	_points.toggled.connect(_on_points_toggled)
	_bar.add_child(_points)

	_radius = SpinBox.new()
	_radius.prefix = "Radius"
	_radius.suffix = "px"
	_radius.max_value = 160.0
	_radius.step = 0.5
	_radius.tooltip_text = "Applies to corners between straight segments."
	_radius.value_changed.connect(_on_radius_changed)
	_bar.add_child(_radius)
	add_control_to_container(CONTAINER_CANVAS_EDITOR_MENU, _bar)

	_status = Label.new()
	add_control_to_container(CONTAINER_CANVAS_EDITOR_BOTTOM, _status)

	_number_dialog = ConfirmationDialog.new()
	_number = SpinBox.new()
	_number.step = 1
	_number.suffix = "px"
	_number_dialog.add_child(_number)
	_number_dialog.confirmed.connect(_on_number_confirmed)
	add_child(_number_dialog)


func _on_selection_changed() -> void:
	var selection := EditorInterface.get_selection().get_selected_nodes()
	var candidate := selection[0] as Node2D if selection.size() == 1 else null
	if (
		not is_instance_valid(_field) or not candidate
		or not (candidate is Wall or candidate is Flipper)
		or candidate.owner != _field
	):
		candidate = null
	if candidate != _selected:
		_cancel_interaction()
		_selected = candidate
		_vertex = -1
		_points.set_pressed_no_signal(false)
	_update_controls()
	update_overlays()


func _on_scene_changed(root: Node) -> void:
	_field = root as Node2D
	_sync_mirrors()
	_on_selection_changed()


func _on_points_toggled(_enabled: bool) -> void:
	_cancel_interaction()
	_update_controls()
	update_overlays()


func _on_radius_changed(value: float) -> void:
	var wall := _selected as Wall
	if not wall or not _has_vertex(wall) or _is_mirror_target(wall):
		return
	var edited := wall.outline.copy() as Outline
	edited.radii[_vertex] = value
	_commit_outline("Change Corner Radius", wall, edited)


func _on_command(id: int) -> void:
	var popup := _menu.get_popup()
	if not is_instance_valid(_field) or popup.is_item_disabled(popup.get_item_index(id)):
		return
	_cancel_interaction()
	var wall := _selected as Wall if is_instance_valid(_selected) else null
	match id:
		Command.ADD_WALL:
			_add_object(Wall.new(), "Wall")
		Command.ADD_FLIPPER:
			_add_object(Flipper.new(), "Flipper")
		Command.ADD_BUMPER:
			_add_object(BUMPER.instantiate() as Node2D, "Bumper")
		Command.INSERT:
			_points.set_pressed_no_signal(true)
			_pick = Pick.INSERT
		Command.REMOVE:
			_remove_vertex(wall)
		Command.HANDLES:
			_toggle_handles(wall)
		Command.JOIN:
			_pick = Pick.JOIN
		Command.MIRROR:
			_create_mirror()
		Command.UNLINK:
			_unlink_mirror()
		Command.AXIS, Command.GRID:
			_open_number_dialog(id)
		Command.COLLISION:
			_show_collision = not _show_collision
	_update_controls()
	update_overlays()


func _on_number_confirmed() -> void:
	if _number_command == Command.GRID:
		_grid_step = _number.value
		return
	if not is_instance_valid(_field):
		return
	var history := get_undo_redo()
	history.create_action("Move Mirror Axis", UndoRedo.MERGE_DISABLE, _field)
	history.add_do_method(_field, &"set_meta", AXIS_META, _number.value)
	if _field.has_meta(AXIS_META):
		history.add_undo_method(_field, &"set_meta", AXIS_META, _axis())
	else:
		history.add_undo_method(_field, &"remove_meta", AXIS_META)
	history.commit_action()
	_sync_mirrors()
	update_overlays()


func _open_number_dialog(id: int) -> void:
	_number_command = id as Command
	var axis := id == Command.AXIS
	_number_dialog.title = "Mirror Axis X in Scene Root" if axis else "Point Grid Step (0 = Off)"
	_number.set_min(-8192 if axis else 0)
	_number.set_max(8192 if axis else 256)
	_number.set_value_no_signal(_axis() if axis else _grid_step)
	_number_dialog.popup_centered(Vector2i(310, 100))


func _add_object(node: Node2D, label: String) -> void:
	node.name = label
	var history := get_undo_redo()
	history.create_action("Add " + label, UndoRedo.MERGE_DISABLE, _field)
	_record_add(history, _field, node)
	history.commit_action()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(node)


func _record_add(history: EditorUndoRedoManager, parent: Node, node: Node) -> void:
	history.add_do_method(parent, &"add_child", node, true)
	history.add_do_method(node, &"set_owner", _field)
	history.add_undo_method(parent, &"remove_child", node)
	history.add_do_reference(node)


func _update_controls() -> void:
	_bar.visible = is_instance_valid(_field)
	if not _bar.visible:
		_status.hide()
		return
	var wall := _selected as Wall if is_instance_valid(_selected) else null
	var derived := is_instance_valid(_selected) and _is_mirror_target(_selected)
	var editable_wall := is_instance_valid(wall) and not derived
	var active := editable_wall and _has_vertex(wall)
	var join := is_instance_valid(_selected) and not derived and (
		_selected is Flipper or (active and not wall.closed and _is_endpoint(wall, _vertex))
	)
	_points.visible = editable_wall
	if not editable_wall:
		_points.set_pressed_no_signal(false)
	_radius.visible = active and _points.button_pressed
	if _radius.visible and not _radius.get_line_edit().has_focus():
		_radius.set_value_no_signal(wall.outline.radii[_vertex])
	var popup := _menu.get_popup()
	_disable_item(Command.INSERT, not editable_wall)
	_disable_item(Command.REMOVE, not active or wall.outline.points.size() <= (3 if wall.closed else 2))
	_disable_item(Command.HANDLES, not active)
	_disable_item(Command.JOIN, not join)
	_disable_item(Command.MIRROR, not is_instance_valid(_selected) or _pair_for(_selected) != null)
	_disable_item(Command.UNLINK, not is_instance_valid(_selected) or _pair_for(_selected) == null)
	popup.set_item_checked(popup.get_item_index(Command.COLLISION), _show_collision)

	var message := ""
	if _pick == Pick.INSERT:
		message = "Click to insert after the selected point, or append if none is selected. Esc cancels."
	elif _pick == Pick.JOIN:
		message = "Click a highlighted endpoint on another wall. Esc cancels."
	elif derived:
		message = "Mirror target. Edit its source or use Playfield → Unlink Mirror."
	elif editable_wall and _points.button_pressed:
		message = "Drag points and handles. Playfield has insert, delete, curve and join commands."
	_status.text = message
	_status.visible = not message.is_empty()


func _disable_item(id: int, disabled: bool) -> void:
	var popup := _menu.get_popup()
	popup.set_item_disabled(popup.get_item_index(id), disabled)


func _has_vertex(wall: Wall) -> bool:
	return _vertex >= 0 and _vertex < wall.outline.points.size()


func _is_endpoint(wall: Wall, index: int) -> bool:
	return index == 0 or index == wall.outline.points.size() - 1


func _start_drag(screen: Vector2) -> bool:
	var wall := _selected as Wall
	if not wall or _is_mirror_target(wall):
		return false
	var canvas := _editor_transform(wall)
	var outline := wall.outline
	var best := 10.0 * EditorInterface.get_editor_scale()
	var index := -1
	var slot := 0
	if _has_vertex(wall):
		for handle: int in [1, 2]:
			var vector := outline.incoming[_vertex] if handle == 1 else outline.outgoing[_vertex]
			if vector.is_zero_approx():
				continue
			var distance := screen.distance_to(canvas * (outline.points[_vertex] + vector))
			if distance < best:
				best = distance
				index = _vertex
				slot = handle
	for candidate in outline.points.size():
		var distance := screen.distance_to(canvas * outline.points[candidate])
		if distance < best:
			best = distance
			index = candidate
			slot = 0
	if index < 0:
		return false
	_vertex = index
	_drag_slot = slot
	_drag_start = screen
	var local := outline.points[index]
	if slot == 1:
		local += outline.incoming[index]
	elif slot == 2:
		local += outline.outgoing[index]
	_drag_offset = local - canvas.affine_inverse() * screen
	_update_controls()
	update_overlays()
	return true


func _preview_drag(screen: Vector2) -> void:
	var wall := _selected as Wall
	if not wall.preview and _drag_start.distance_to(screen) < 2.0:
		return
	var local := _point_at(wall, screen, _drag_offset)
	var edited := wall.outline.copy() as Outline
	match _drag_slot:
		0:
			edited.points[_vertex] = local
		1:
			edited.incoming[_vertex] = local - edited.points[_vertex]
		2:
			edited.outgoing[_vertex] = local - edited.points[_vertex]
	wall.preview = edited
	update_overlays()


func _commit_drag() -> void:
	var wall := _selected as Wall
	var edited := wall.preview
	var action := "Move Wall Point" if _drag_slot == 0 else "Move Curve Handle"
	_cancel_interaction()
	if edited:
		_commit_outline(action, wall, edited)


func _cancel_interaction() -> void:
	if is_instance_valid(_selected) and _selected is Wall and (_selected as Wall).preview:
		(_selected as Wall).preview = null
	_drag_slot = -1
	_pick = Pick.NONE
	if is_instance_valid(_status):
		_update_controls()
	update_overlays()


func _editor_transform(item: Node2D) -> Transform2D:
	# 2D エディタのパンとズームは Viewport のグローバルキャンバス変換に入る。
	var view := EditorInterface.get_editor_viewport_2d().global_canvas_transform
	return view * item.get_global_transform_with_canvas()


func _point_at(wall: Wall, screen: Vector2, offset := Vector2.ZERO) -> Vector2:
	var local := _editor_transform(wall).affine_inverse() * screen + offset
	if _grid_step > 0:
		return wall.to_local(wall.to_global(local).snapped(Vector2.ONE * _grid_step))
	return local


func _insert_vertex(screen: Vector2) -> void:
	var wall := _selected as Wall
	var edited := wall.outline.copy() as Outline
	var index := _vertex + 1 if _has_vertex(wall) else edited.points.size()
	edited.insert(index, _point_at(wall, screen))
	_vertex = index
	_pick = Pick.NONE
	_commit_outline("Insert Wall Point", wall, edited)


func _remove_vertex(wall: Wall) -> void:
	var edited := wall.outline.copy() as Outline
	edited.remove(_vertex)
	_vertex = mini(_vertex, edited.points.size() - 1)
	_commit_outline("Delete Wall Point", wall, edited)


func _toggle_handles(wall: Wall) -> void:
	var edited := wall.outline.copy() as Outline
	if edited.incoming[_vertex].is_zero_approx() and edited.outgoing[_vertex].is_zero_approx():
		var count := edited.points.size()
		var point := edited.points[_vertex]
		if wall.closed or _vertex > 0:
			edited.incoming[_vertex] = (edited.points[posmod(_vertex - 1, count)] - point) * 0.33
		if wall.closed or _vertex < count - 1:
			edited.outgoing[_vertex] = (edited.points[(_vertex + 1) % count] - point) * 0.33
	else:
		edited.incoming[_vertex] = Vector2.ZERO
		edited.outgoing[_vertex] = Vector2.ZERO
	_commit_outline("Toggle Curve Handles", wall, edited)


func _commit_outline(action: String, wall: Wall, outline: Outline) -> void:
	if wall.outline.matches(outline):
		return
	var history := get_undo_redo()
	history.create_action(action, UndoRedo.MERGE_DISABLE, wall)
	history.add_do_property(wall, &"outline", outline)
	history.add_undo_property(wall, &"outline", wall.outline)
	history.commit_action()
	_sync_mirrors()
	_update_controls()
	update_overlays()


func _walls() -> Array[Wall]:
	var walls: Array[Wall] = []
	for child in _field.find_children("*", "StaticBody2D"):
		if child is Wall and child.owner == _field and child.is_visible_in_tree():
			walls.append(child as Wall)
	return walls


func _join_endpoint(screen: Vector2) -> void:
	var near := 14.0 * EditorInterface.get_editor_scale()
	var wall: Wall
	var endpoint := -1
	for candidate in _walls():
		if candidate.closed or candidate == _selected:
			continue
		var canvas := _editor_transform(candidate)
		for index: int in [0, candidate.outline.points.size() - 1]:
			var distance := screen.distance_to(canvas * candidate.outline.points[index])
			if distance < near:
				near = distance
				wall = candidate
				endpoint = index
	if not wall:
		return
	var point := wall.to_global(wall.outline.points[endpoint])
	var tangent := wall.global_transform.basis_xform(-wall.outline.inward_at(endpoint))
	if _selected is Wall:
		var source := _selected as Wall
		# ペアの相手を参照すると同期直後に接続先が移動する。
		var pair := _pair_for(source)
		if pair and pair.target == wall:
			_status.text = "Choose an endpoint outside this mirror pair."
			return
		var edited := source.outline.copy() as Outline
		edited.points[_vertex] = source.to_local(point)
		_commit_outline("Join Wall Endpoints", source, edited)
	elif not tangent.is_zero_approx():
		var history := get_undo_redo()
		var start := _selected.transform
		var parent := _selected.get_parent() as Node2D
		var parent_inverse := parent.global_transform.affine_inverse() if parent else Transform2D.IDENTITY
		var angle := parent_inverse.basis_xform(tangent).angle() - start.x.angle()
		var aligned := Transform2D(start.x.rotated(angle), start.y.rotated(angle), parent_inverse * point)
		history.create_action("Join Flipper to Wall", UndoRedo.MERGE_DISABLE, _selected)
		history.add_do_property(_selected, &"transform", aligned)
		history.add_undo_property(_selected, &"transform", start)
		history.commit_action()
		_sync_mirrors()
	else:
		return
	_pick = Pick.NONE
	_update_controls()
	update_overlays()


func _axis() -> float:
	return float(_field.get_meta(AXIS_META, 0.0))


func _pair_for(node: Node2D) -> MirrorPair:
	for pair in _pairs:
		if is_instance_valid(pair) and (pair.source == node or pair.target == node):
			return pair
	return null


func _is_mirror_target(node: Node2D) -> bool:
	var pair := _pair_for(node)
	return pair != null and pair.target == node


func _sync_mirrors() -> void:
	_pairs.clear()
	if not is_instance_valid(_field):
		return
	var axis := _axis()
	for child in _field.get_children():
		if child is MirrorPair and child.owner == _field:
			var pair := child as MirrorPair
			_pairs.append(pair)
			pair.synchronize(_field, axis)


func _create_mirror() -> void:
	var target: Node2D = Wall.new() if _selected is Wall else Flipper.new()
	target.name = String(_selected.name) + "Mirror"
	var pair := MirrorPair.new()
	pair.name = "MirrorPair"
	pair.source = _selected
	pair.target = target
	var history := get_undo_redo()
	history.create_action("Create Mirror Pair", UndoRedo.MERGE_DISABLE, _field)
	_record_add(history, _selected.get_parent(), target)
	_record_add(history, _field, pair)
	history.commit_action()
	_sync_mirrors()


func _unlink_mirror() -> void:
	var pair := _pair_for(_selected)
	if not pair:
		return
	var history := get_undo_redo()
	history.create_action("Unlink Mirror Pair", UndoRedo.MERGE_DISABLE, _field)
	history.add_do_method(_field, &"remove_child", pair)
	history.add_undo_method(_field, &"add_child", pair, true)
	history.add_undo_method(pair, &"set_owner", _field)
	history.add_undo_reference(pair)
	history.commit_action()
	_sync_mirrors()


func _draw_vertices(overlay: Control, wall: Wall) -> void:
	var canvas := _editor_transform(wall)
	var outline := wall.preview if wall.preview else wall.outline
	var scale := EditorInterface.get_editor_scale()
	for index in outline.points.size():
		var point := canvas * outline.points[index]
		var selected := index == _vertex
		for vector: Vector2 in [outline.incoming[index], outline.outgoing[index]]:
			if vector.is_zero_approx():
				continue
			var control := canvas * (outline.points[index] + vector)
			overlay.draw_line(point, control, HANDLE_COLOR, 1.0, true)
			overlay.draw_circle(control, (4 if selected else 2) * scale, HANDLE_COLOR, true, -1, true)
		overlay.draw_circle(
			point, (6 if selected else 4) * scale, ACTIVE_COLOR if selected else POINT_COLOR, true, -1, true
		)


func _draw_flipper(overlay: Control, flipper: Flipper) -> void:
	var canvas := _editor_transform(flipper)
	var pivot := flipper.pivot()
	var tip := Vector2(flipper.length, 0)
	var sweep := deg_to_rad(flipper.travel) * flipper.direction
	var path := PackedVector2Array()
	for index in 21:
		path.append(canvas * (pivot + (tip - pivot).rotated(sweep * float(index) / 20)))
	overlay.draw_polyline(path, ACTIVE_COLOR, 1.5, true)
	overlay.draw_line(canvas * pivot, path[path.size() - 1], ACTIVE_COLOR, 1.5, true)
	overlay.draw_line(canvas * Vector2.ZERO, canvas * tip, ACTIVE_COLOR, 1.5, true)
	overlay.draw_circle(canvas * Vector2.ZERO, 4, POINT_COLOR, true, -1, true)
	overlay.draw_arc(canvas * pivot, 5, 0, TAU, 20, HANDLE_COLOR, 2, true)


func _draw_axis(overlay: Control) -> void:
	var canvas := _editor_transform(_field)
	var point := canvas * Vector2(_axis(), 0)
	var down := canvas.basis_xform(Vector2.DOWN).normalized()
	var span := overlay.size.length() + (point - overlay.size * 0.5).length()
	overlay.draw_dashed_line(point - down * span, point + down * span, HANDLE_COLOR, 1, 8, true)


func _draw_collision(overlay: Control) -> void:
	var canvas := _editor_transform(_selected)
	for child in _selected.get_children(true):
		if child is not CollisionShape2D:
			continue
		var shape: Shape2D = child.shape
		if shape is ConcavePolygonShape2D:
			overlay.draw_multiline(canvas * shape.segments, COLLISION_COLOR, 1.5, true)
		elif shape is ConvexPolygonShape2D:
			var polygon: PackedVector2Array = canvas * shape.points
			polygon.append(polygon[0])
			overlay.draw_polyline(polygon, COLLISION_COLOR, 1.5, true)
