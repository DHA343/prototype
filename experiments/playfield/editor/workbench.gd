@tool
extends EditorPlugin

const Mechanism = preload("res://experiments/playfield/mechanism.gd")
const Wall = preload("res://experiments/playfield/wall.gd")
const Outline = preload("res://experiments/playfield/wall_outline.gd")
const Flipper = preload("res://experiments/playfield/flipper.gd")
const BUMPER = preload("res://experiments/playfield/bumper.tscn")
const LegacyPair = preload("res://experiments/playfield/editor/mirror_pair.gd")
const Mirrors = preload("res://experiments/playfield/editor/mirrors.gd")
const Guides = preload("res://experiments/playfield/editor/guides.gd")
const Canvas = preload("res://experiments/playfield/editor/canvas.gd")
const Inspector = preload("res://experiments/playfield/editor/inspector.gd")

const BOARD := &"_playfield_board"
const SETTINGS := "playfield_workbench"
const MARK := "この2Dシーンをプレイフィールドに指定"
const STEPS := [1, 2, 4, 8, 16, 32, 64, 128]

enum Context {
	REMOVE,
	EXTEND,
	PAIR,
	INTERNAL,
	UNLINK,
	GO_TO_SOURCE,
}
enum Menu {
	WALL,
	FLIPPER,
	BUMPER,
	COLLISION,
	SWEEP,
	AXIS_VISIBLE,
	CENTER_VIEW,
	POSITION_SNAP,
	ANGLE_SNAP,
	ENDPOINT_SNAP,
	ANGLE_STEP,
}

var field: Node2D
var objects: Array[Node2D] = []
var interval := 16
var angle_step := 5.0
var position_snap := true
var angle_snap := true
var endpoint_snap := true
var preview_start: Dictionary

var _show_collision := false
var _show_sweep := true
var _show_axis := true
var _index: Dictionary[String, Node2D]
var _known: Dictionary[String, Node2D]
var _pending: Dictionary
var _synced: Dictionary
var _queued_index := false
var _busy := false
var _canvas := Canvas.new()
var _guides := Guides.new()
var _inspector := Inspector.new()
var _preview_item: Node2D
var _preview_target: Node2D
var _target_start: Dictionary

var _toolbar: HBoxContainer
var _context_bar: HBoxContainer
var _menu: MenuButton
var _display_menu: MenuButton
var _snap_menu: MenuButton
var _context: PopupMenu
var _status: Label
var _step: OptionButton
var _radius: SpinBox
var _vertex_settings: HBoxContainer
var _applied_radius: Label
var _axis_dialog: ConfirmationDialog
var _axis_value: SpinBox
var _angle_dialog: ConfirmationDialog
var _angle_value: SpinBox
var _overlay: Control
var _seen_boards: Variant


func _enter_tree() -> void:
	_canvas.workbench = self
	_inspector.workbench = self
	_read_settings()
	_guides.grid_mode_selected.connect(_set_grid_mode)
	_build_toolbar()
	add_inspector_plugin(_inspector)
	add_tool_menu_item(MARK, _mark_scene)
	set_force_draw_over_forwarding_enabled()
	scene_changed.connect(_on_scene_changed)
	get_tree().tree_changed.connect(_on_tree_changed)
	get_undo_redo().version_changed.connect(_on_history_changed)
	EditorInterface.get_selection().selection_changed.connect(_on_selection_changed)
	_on_scene_changed(EditorInterface.get_edited_scene_root())


func _exit_tree() -> void:
	_canvas.cancel()
	_guides.release_native_grid()
	_disconnect_objects()
	get_tree().tree_changed.disconnect(_on_tree_changed)
	get_undo_redo().version_changed.disconnect(_on_history_changed)
	EditorInterface.get_selection().selection_changed.disconnect(_on_selection_changed)
	remove_tool_menu_item(MARK)
	remove_inspector_plugin(_inspector)
	remove_control_from_container(CONTAINER_CANVAS_EDITOR_MENU, _toolbar)
	_toolbar.queue_free()
	if is_instance_valid(_context_bar):
		remove_control_from_container(CONTAINER_CANVAS_EDITOR_BOTTOM, _context_bar)
		_context_bar.queue_free()
	_canvas.workbench = null
	_inspector.workbench = null


func _handles(object: Object) -> bool:
	if not is_instance_valid(field):
		return false
	if object == field or (object is Node and (object as Node).owner == field):
		return true
	var selected := EditorInterface.get_selection().get_selected_nodes()
	return selected.size() == 1 and objects.has(selected[0])


func _forward_canvas_gui_input(event: InputEvent) -> bool:
	return is_instance_valid(field) and _canvas.input(event)


func _forward_canvas_force_draw_over_viewport(overlay: Control) -> void:
	if not is_instance_valid(field):
		return
	_overlay = overlay
	_guides.claim_native_grid(overlay)
	if _seen_boards == null:
		_seen_boards = {}
	var board := field.get_instance_id()
	if not _seen_boards.has(board):
		_seen_boards[board] = true
		var visible := Rect2(overlay.size * 0.06, overlay.size * 0.88)
		var view := EditorInterface.get_editor_viewport_2d().global_canvas_transform
		if not visible.encloses(view * Guides.content_bounds(field, objects)):
			_center_view.call_deferred(board, true)
	if _guides.shows_grid(position_snap):
		Guides.grid(overlay, field, interval)
	if _show_axis:
		Guides.axis(overlay, field, axis())
	_draw_selection(overlay)
	_draw_placement(overlay)


func _apply_changes() -> void:
	if is_instance_valid(field):
		_canvas.cancel()
		_reindex()
		_flush_changes()


func axis() -> float:
	return float(field.get_meta(Mirrors.AXIS, 0.0))


func half_for(item: Node2D) -> Dictionary:
	return item.get_meta(Mirrors.HALF, {})


func target_for(item: Node2D) -> Node2D:
	if not is_instance_valid(field) or not is_instance_valid(item):
		return null
	var id := String(item.get_meta(Mirrors.ID, ""))
	if _index.get(id) != item:
		return null
	var pairs: Dictionary = field.get_meta(Mirrors.PAIRS, {})
	return _index.get(pairs.get(id, ""))


func source_for(item: Node2D) -> Node2D:
	if not is_instance_valid(field) or not is_instance_valid(item):
		return null
	var id := String(item.get_meta(Mirrors.ID, ""))
	if _index.get(id) != item:
		return null
	var pairs: Dictionary = field.get_meta(Mirrors.PAIRS, {})
	var key: Variant = pairs.find_key(id)
	return _index.get(key) if key != null else null


func select_object(item: Node2D, append := false) -> void:
	var selection := EditorInterface.get_selection()
	if not append:
		selection.clear()
	selection.add_node(item)
	if not append:
		EditorInterface.edit_node(item)
	_on_selection_changed()


func refresh() -> void:
	if not is_instance_valid(_toolbar):
		return
	_toolbar.visible = is_instance_valid(field)
	if not _toolbar.visible:
		if is_instance_valid(_context_bar):
			_context_bar.hide()
		update_overlays()
		return
	var item := _canvas.selected
	var vertex := _canvas.vertex
	var wall := item as Wall if is_instance_valid(item) else null
	var edit_radius := wall != null and vertex >= 0 and vertex < wall.outline.points.size()
	if is_instance_valid(_vertex_settings):
		_vertex_settings.visible = edit_radius
	_applied_radius.hide()
	if edit_radius:
		var asked := wall.outline.radii[vertex]
		var applied := wall.outline.applied_radius(vertex, wall.closed)
		if not _radius.get_line_edit().has_focus():
			_radius.set_value_no_signal(asked)
		if asked > applied + 0.005:
			_applied_radius.text = "実際の半径 %.2f px" % applied
			_applied_radius.show()
	_status.text = _hint(item)
	_status.visible = not _status.text.is_empty()
	if is_instance_valid(_context_bar):
		_context_bar.visible = edit_radius or _status.visible
	update_overlays()


func begin_preview(item: Node2D) -> void:
	_preview_item = item
	preview_start = Mirrors.snapshot(item)
	_preview_target = target_for(item)
	_target_start = Mirrors.snapshot(_preview_target) if _preview_target else {}


func preview(delta: Dictionary) -> void:
	if not is_instance_valid(_preview_item):
		return
	var state := preview_start.duplicate()
	state.merge(delta, true)
	_busy = true
	state = _materialize(_preview_item, state, axis())
	Mirrors.apply(_preview_item, state)
	if is_instance_valid(_preview_target):
		Mirrors.apply(_preview_target, Mirrors.object_state(
			field, _preview_target, _preview_item, state, axis()
		))
	_busy = false
	refresh()


func finish_preview(commit: bool) -> void:
	if not is_instance_valid(_preview_item):
		_preview_item = null
		_preview_target = null
		preview_start.clear()
		_target_start.clear()
		return
	if commit:
		var after := Mirrors.snapshot(_preview_item)
		var target_after := Mirrors.snapshot(_preview_target) if is_instance_valid(_preview_target) else {}
		if preview_start != after or _target_start != target_after:
			var history := get_undo_redo()
			history.create_action("プレイフィールドを編集", UndoRedo.MERGE_DISABLE, field)
			_record(history, _preview_item, preview_start, after)
			if is_instance_valid(_preview_target):
				_record(history, _preview_target, _target_start, target_after)
			history.commit_action(false)
	else:
		_busy = true
		Mirrors.apply(_preview_item, preview_start)
		if is_instance_valid(_preview_target):
			Mirrors.apply(_preview_target, _target_start)
		_busy = false
	_preview_item = null
	_preview_target = null
	preview_start.clear()
	_target_start.clear()


func commit_edit(title: String, item: Node2D, delta: Dictionary) -> void:
	if source_for(item):
		return
	var before := Mirrors.snapshot(item)
	var state := before.duplicate()
	state.merge(delta, true)
	state = _materialize(item, state, axis())
	var history := get_undo_redo()
	history.create_action(title, UndoRedo.MERGE_DISABLE, field)
	_record(history, item, before, state)
	var target := target_for(item)
	if target:
		_record(history, target, Mirrors.snapshot(target), Mirrors.object_state(
			field, target, item, state, axis()
		))
	history.commit_action()
	refresh()


func place_wall(points: PackedVector2Array, closed: bool) -> void:
	var wall := Wall.new()
	var outline := Outline.new()
	outline.points.clear()
	outline.radii.clear()
	outline.bulges.clear()
	for point in points:
		outline.append(point - points[0])
	wall.outline = outline
	wall.closed = closed
	_add_object(wall, "Wall", Transform2D(0.0, points[0]))


func place_item(kind: StringName, transform: Transform2D) -> void:
	if kind == &"flipper":
		_add_object(Flipper.new(), "Flipper", transform)
	else:
		_add_object(BUMPER.instantiate() as Node2D, "Bumper", transform)


func open_context(position: Vector2) -> void:
	var item := _canvas.selected
	if not is_instance_valid(item):
		return
	_context.clear()
	var from := source_for(item)
	var peer := target_for(item)
	var half := half_for(item)
	if from:
		_context.add_item("編集元を選択", Context.GO_TO_SOURCE)
		_context.add_item("ミラーを解除", Context.UNLINK)
	else:
		if item is Wall and _canvas.vertex >= 0:
			_context.add_item("頂点を削除", Context.REMOVE)
			if not item.closed and (_canvas.vertex == 0 or (
				half.is_empty() and _canvas.vertex == item.outline.points.size() - 1
			)):
				_context.add_item("端点から延長", Context.EXTEND)
			_context.add_separator()
		if peer or not half.is_empty() or not _relation(item).is_empty():
			_context.add_item("ミラーを解除", Context.UNLINK)
		else:
			_context.add_item("別オブジェクトとしてミラー", Context.PAIR)
			if item is Wall:
				_context.add_item("同じ壁の内部でミラー", Context.INTERNAL)
	_context.position = Vector2i(_overlay.get_screen_transform() * position)
	_context.popup()


func _on_scene_changed(root: Node) -> void:
	var next := root as Node2D
	if not next or not next.get_meta(BOARD, false):
		next = null
	if field == next:
		refresh()
		return
	_canvas.set_selection(null)
	_canvas.cancel()
	_disconnect_objects()
	_index.clear()
	_known.clear()
	_pending.clear()
	_synced.clear()
	field = next
	if field:
		_reindex()
		_on_selection_changed()
	else:
		_guides.release_native_grid()
	refresh()


func _on_selection_changed() -> void:
	if not is_instance_valid(field):
		return
	var selected := EditorInterface.get_selection().get_selected_nodes()
	var item: Node2D
	if selected.size() == 1 and objects.has(selected[0]):
		item = selected[0] as Node2D
	_canvas.set_selection(item)
	if selected.is_empty():
		_focus_field.call_deferred(field.get_instance_id())
	refresh()


func _focus_field(identity: int) -> void:
	if not is_instance_valid(field) or field.get_instance_id() != identity:
		return
	if EditorInterface.get_selection().get_selected_nodes().is_empty():
		EditorInterface.edit_node(field)


func _on_tree_changed() -> void:
	if is_instance_valid(field) and not _queued_index:
		_queued_index = true
		_reindex.call_deferred()


func _on_history_changed() -> void:
	var root := EditorInterface.get_edited_scene_root()
	_on_scene_changed(root)
	if field:
		_on_tree_changed()
		refresh()


func _on_mechanism_edited(item: Node2D) -> void:
	if not _busy and is_instance_valid(field):
		if _pending.is_empty():
			_flush_changes.call_deferred()
		_pending[item.get_instance_id()] = item


func _reindex() -> void:
	_queued_index = false
	if not is_instance_valid(field):
		return
	var all: Array[Node2D] = []
	var outlines: Dictionary
	for existing in objects:
		if is_instance_valid(existing) and existing is Wall and existing.owner == field:
			_remember_outlines(existing, outlines)
	_index.clear()
	for node in field.find_children("*", "StaticBody2D"):
		if node is not Mechanism or node.owner != field:
			continue
		var item := node as Mechanism
		all.append(item)
		var identity := String(item.get_meta(Mirrors.ID, ""))
		if not identity.is_empty():
			var previous: Node2D = _known.get(identity)
			if is_instance_valid(previous) and previous != item:
				# Godot のノード複製はメタデータもコピーする。関係は元のノードに残す。
				item.remove_meta(Mirrors.ID)
			else:
				_known[identity] = item
				_index[identity] = item
		if not objects.has(item):
			if item is Wall:
				_isolate_outlines(item, outlines)
			item.edited.connect(_on_mechanism_edited.bind(item))
	for object in objects:
		if is_instance_valid(object) and not all.has(object):
			(object as Mechanism).edited.disconnect(_on_mechanism_edited.bind(object))
			_synced.erase(object.get_instance_id())
	objects = all
	# 構成変更時は参照を解決し直す。同じ入力のままなら反転形状を再計算しない。
	for item in objects:
		_synchronize(item)
	refresh()


func _isolate_outlines(wall: Wall, known: Dictionary) -> void:
	if known.has(wall.outline):
		wall.outline = wall.outline.copy() as Outline
	var half := half_for(wall)
	if half and known.has(half.outline):
		half = half.duplicate()
		half.outline = half.outline.copy()
		wall.set_meta(Mirrors.HALF, half)
	_remember_outlines(wall, known)


func _remember_outlines(wall: Wall, known: Dictionary) -> void:
	known[wall.outline] = true
	var half := half_for(wall)
	if half:
		known[half.outline] = true


func _disconnect_objects() -> void:
	for item in objects:
		if is_instance_valid(item):
			(item as Mechanism).edited.disconnect(_on_mechanism_edited.bind(item))
	objects.clear()


func _flush_changes() -> void:
	var changed := _pending.values()
	_pending.clear()
	if not is_instance_valid(field):
		return
	for item in changed:
		if is_instance_valid(item) and objects.has(item) and item != _preview_item:
			_synchronize(item)
	refresh()


func _synchronize(item: Node2D) -> void:
	if _busy or source_for(item) or item == _preview_item:
		return
	var target := target_for(item)
	if not target and half_for(item).is_empty():
		return
	var input := Mirrors.snapshot(item)
	var signature := [
		input, axis(), Mirrors.relative(field, item, item.transform),
		target.get_instance_id() if target else 0,
		Mirrors.parent_transform(target) if target else Transform2D.IDENTITY,
	]
	var identity := item.get_instance_id()
	if _synced.get(identity) == signature:
		return
	_busy = true
	var state := _materialize(item, input.duplicate(), axis())
	Mirrors.apply(item, state)
	if target:
		Mirrors.apply(target, Mirrors.object_state(field, target, item, state, axis()))
	signature[0] = Mirrors.snapshot(item)
	_synced[identity] = signature
	_busy = false


func _materialize(item: Node2D, state: Dictionary, x: float) -> Dictionary:
	var half: Variant = state.get(Mirrors.HALF)
	if half:
		var local := Mirrors.relative(field, item, state.transform)
		if absf(local.determinant()) > 0.000001:
			state.outline = Mirrors.compose(half, state.closed, local, x)
	return state


func _record(
	history: EditorUndoRedoManager, item: Node2D, before: Dictionary, after: Dictionary
) -> void:
	for key: StringName in after:
		if Mirrors.equal(before[key], after[key]):
			continue
		if key == Mirrors.HALF:
			history.add_do_method(item, &"set_meta", key, after[key])
			history.add_undo_method(item, &"set_meta", key, before[key])
		else:
			history.add_do_property(item, key, after[key])
			history.add_undo_property(item, key, before[key])


func _record_add(history: EditorUndoRedoManager, parent: Node, item: Node) -> void:
	history.add_do_method(parent, &"add_child", item, true)
	history.add_do_method(item, &"set_owner", field)
	history.add_undo_method(parent, &"remove_child", item)
	history.add_do_reference(item)


func _add_object(item: Node2D, label: String, transform: Transform2D) -> void:
	item.name = label
	item.transform = transform
	var history := get_undo_redo()
	history.create_action("オブジェクトを追加", UndoRedo.MERGE_DISABLE, field)
	_record_add(history, field, item)
	history.commit_action()
	_reindex()
	select_object(item)


func _relation(item: Node2D) -> String:
	var identity := String(item.get_meta(Mirrors.ID, ""))
	if _index.get(identity) != item:
		return ""
	var pairs: Dictionary = field.get_meta(Mirrors.PAIRS, {})
	if pairs.has(identity):
		return identity
	return String(pairs.find_key(identity)) if identity in pairs.values() else ""


func _create_pair(source: Node2D) -> void:
	var target: Node2D
	if source is Wall:
		target = Wall.new()
	elif source is Flipper:
		target = Flipper.new()
	else:
		target = BUMPER.instantiate() as Node2D
	target.name = String(source.name) + "Mirror"
	var history := get_undo_redo()
	var previous: Variant = field.get_meta(Mirrors.PAIRS) if field.has_meta(Mirrors.PAIRS) else null
	var pairs: Dictionary = previous.duplicate() if previous else {}
	history.create_action("別オブジェクトとしてミラー", UndoRedo.MERGE_DISABLE, field)
	_record_add(history, source.get_parent(), target)
	var origin := _record_id(history, source)
	var copy := _record_id(history, target)
	pairs[origin] = copy
	history.add_do_method(field, &"set_meta", Mirrors.PAIRS, pairs)
	history.add_undo_method(field, &"set_meta", Mirrors.PAIRS, previous)
	history.commit_action()
	_reindex()
	# 再追加する場合も確定した反転先のデータを保持する。
	refresh()


func _record_id(history: EditorUndoRedoManager, item: Node2D) -> String:
	var identity := String(item.get_meta(Mirrors.ID, ""))
	if identity.is_empty():
		identity = Crypto.new().generate_random_bytes(12).hex_encode()
		history.add_do_method(item, &"set_meta", Mirrors.ID, identity)
		history.add_undo_method(item, &"remove_meta", Mirrors.ID)
	return identity


func _create_internal(wall: Wall) -> void:
	var local := Mirrors.relative(field, wall, wall.transform)
	var half := Mirrors.new_half(wall.outline, wall.closed, local, axis())
	if half.is_empty():
		EditorInterface.get_editor_toaster().push_toast(
			"壁内部のミラーには、対称軸の片側にある壁を選ぶ。共有頂点は接続側の端に置く。"
		)
		return
	var result := Mirrors.compose(half, wall.closed, local, axis())
	if result.points.size() < (3 if wall.closed else 2):
		return
	commit_edit("同じ壁の内部でミラー", wall, {Mirrors.HALF: half})


func _unlink(item: Node2D) -> void:
	if item.has_meta(Mirrors.HALF):
		commit_edit("壁内部のミラーを解除", item, {Mirrors.HALF: null})
		return
	var identity := _relation(item)
	if identity.is_empty():
		return
	var before: Dictionary = field.get_meta(Mirrors.PAIRS, {})
	var after := before.duplicate()
	after.erase(identity)
	var history := get_undo_redo()
	history.create_action("ミラーを解除", UndoRedo.MERGE_DISABLE, field)
	history.add_do_method(field, &"set_meta", Mirrors.PAIRS, after)
	history.add_undo_method(field, &"set_meta", Mirrors.PAIRS, before)
	history.commit_action()
	_reindex()
	EditorInterface.edit_node(item)


func _set_axis(x: float) -> void:
	if not field or is_equal_approx(x, axis()):
		return
	var previous: Variant = field.get_meta(Mirrors.AXIS) if field.has_meta(Mirrors.AXIS) else null
	var history := get_undo_redo()
	history.create_action("対称軸を変更", UndoRedo.MERGE_DISABLE, field)
	history.add_do_method(field, &"set_meta", Mirrors.AXIS, x)
	history.add_undo_method(field, &"set_meta", Mirrors.AXIS, previous)
	for item in objects:
		var target := target_for(item)
		if half_for(item).is_empty() and not target:
			continue
		var before := Mirrors.snapshot(item)
		var state := _materialize(item, before.duplicate(), x)
		_record(history, item, before, state)
		if target:
			_record(history, target, Mirrors.snapshot(target), Mirrors.object_state(
				field, target, item, state, x
			))
	history.commit_action()
	refresh()


func _mark_scene() -> void:
	var root := EditorInterface.get_edited_scene_root() as Node2D
	if not root:
		EditorInterface.get_editor_toaster().push_toast("2D シーンを作成してから指定する。")
		return
	if root.get_meta(BOARD, false):
		return
	var history := get_undo_redo()
	history.create_action("プレイフィールドに指定", UndoRedo.MERGE_DISABLE, root)
	history.add_do_method(root, &"set_meta", BOARD, true)
	history.add_undo_method(root, &"remove_meta", BOARD)
	if root.has_meta(&"playfield_axis_x"):
		history.add_do_method(root, &"set_meta", Mirrors.AXIS, root.get_meta(&"playfield_axis_x"))
		history.add_undo_method(root, &"remove_meta", Mirrors.AXIS)
	var pairs: Dictionary
	for child in root.get_children():
		if child is LegacyPair and is_instance_valid(child.source) and is_instance_valid(child.target):
			pairs[_record_id(history, child.source)] = _record_id(history, child.target)
			history.add_do_method(root, &"remove_child", child)
			history.add_undo_method(root, &"add_child", child, true)
			history.add_undo_method(child, &"set_owner", root)
			history.add_undo_reference(child)
	if not pairs.is_empty():
		history.add_do_method(root, &"set_meta", Mirrors.PAIRS, pairs)
		history.add_undo_method(root, &"remove_meta", Mirrors.PAIRS)
	history.commit_action()
	_on_scene_changed(root)
	select_object(root)


func _build_toolbar() -> void:
	_toolbar = HBoxContainer.new()
	_menu = MenuButton.new()
	_menu.text = "追加"
	var popup := _menu.get_popup()
	popup.add_item("壁を描く", Menu.WALL)
	popup.add_item("フリッパーを置く", Menu.FLIPPER)
	popup.add_item("バンパーを置く", Menu.BUMPER)
	popup.id_pressed.connect(_on_menu)
	_toolbar.add_child(_menu)

	_display_menu = MenuButton.new()
	_display_menu.text = "表示"
	var display := _display_menu.get_popup()
	display.add_item("盤面全体を表示", Menu.CENTER_VIEW)
	display.add_separator()
	display.add_check_item("ミラーの対称軸", Menu.AXIS_VISIBLE)
	display.add_check_item("当たり判定", Menu.COLLISION)
	display.set_item_tooltip(display.get_item_index(Menu.COLLISION), "選択中の当たり判定を表示する。")
	display.add_check_item("フリッパーの可動範囲", Menu.SWEEP)
	display.set_item_tooltip(
		display.get_item_index(Menu.SWEEP), "選択中のフリッパーが回転するときに通る範囲を表示する。"
	)
	display.id_pressed.connect(_on_menu)
	_display_menu.about_to_popup.connect(_update_display_menu)
	_toolbar.add_child(_display_menu)
	_build_snap_menu()

	var spacing_label := Label.new()
	spacing_label.text = "グリッド間隔"
	_toolbar.add_child(spacing_label)
	_step = OptionButton.new()
	_step.tooltip_text = "表示と位置合わせに使うグリッドの間隔。表示の切り替えは「ビュー → グリッド」。"
	for index in STEPS.size():
		_step.add_item("%d px" % STEPS[index])
	_step.select(STEPS.find(interval))
	_step.item_selected.connect(_set_interval)
	_toolbar.add_child(_step)
	var mirror_button := _button("ミラー設定…", _open_axis_dialog)
	mirror_button.tooltip_text = "ミラーの対称軸の位置を設定する。"
	_toolbar.add_child(mirror_button)
	add_control_to_container(CONTAINER_CANVAS_EDITOR_MENU, _toolbar)

	_build_context_bar()
	_context = PopupMenu.new()
	_context.id_pressed.connect(_on_context_command)
	add_child(_context)
	_axis_dialog = ConfirmationDialog.new()
	_axis_dialog.title = "ミラー設定"
	var axis_settings := VBoxContainer.new()
	var axis_label := Label.new()
	axis_label.text = "対称軸の位置（盤面の原点から右が正、左が負）"
	axis_settings.add_child(axis_label)
	_axis_value = _spin("px", -8192.0, 8192.0, 0.5, 0.0)
	axis_settings.add_child(_axis_value)
	_axis_dialog.add_child(axis_settings)
	_axis_dialog.confirmed.connect(func(): _set_axis(_axis_value.value))
	add_child(_axis_dialog)


func _build_snap_menu() -> void:
	_snap_menu = MenuButton.new()
	_snap_menu.text = "スナップ"
	var popup := _snap_menu.get_popup()
	popup.add_check_item("グリッドに揃える", Menu.POSITION_SNAP)
	popup.set_item_tooltip(
		popup.get_item_index(Menu.POSITION_SNAP), "配置や移動の位置をグリッドに揃える。"
	)
	popup.add_check_item("回転角を揃える", Menu.ANGLE_SNAP)
	popup.set_item_tooltip(
		popup.get_item_index(Menu.ANGLE_SNAP), "回転角を設定した角度の刻みに揃える。"
	)
	popup.add_check_item("壁の端点に吸着", Menu.ENDPOINT_SNAP)
	popup.set_item_tooltip(
		popup.get_item_index(Menu.ENDPOINT_SNAP), "壁の端点やフリッパーを近くの壁の端点に吸着させる。"
	)
	popup.add_separator()
	popup.add_item("角度の刻み…", Menu.ANGLE_STEP)
	popup.id_pressed.connect(_on_menu)
	_snap_menu.about_to_popup.connect(_update_snap_menu)
	_toolbar.add_child(_snap_menu)

	_angle_dialog = ConfirmationDialog.new()
	_angle_dialog.title = "角度の刻み"
	var settings := VBoxContainer.new()
	var label := Label.new()
	label.text = "たとえば 5° なら、0°、5°、10° に揃える。"
	settings.add_child(label)
	_angle_value = _spin("°", 0.5, 90.0, 0.5, angle_step)
	settings.add_child(_angle_value)
	_angle_dialog.add_child(settings)
	_angle_dialog.confirmed.connect(func():
		angle_step = _angle_value.value
		_save_setting("angle_step", angle_step))
	add_child(_angle_dialog)


func _build_context_bar() -> void:
	_context_bar = HBoxContainer.new()
	_context_bar.add_theme_constant_override(&"separation", 16)
	_vertex_settings = HBoxContainer.new()
	_context_bar.add_child(_vertex_settings)
	var radius_label := Label.new()
	radius_label.text = "頂点の丸め半径"
	_vertex_settings.add_child(radius_label)
	_radius = _spin("px", 0.0, 512.0, 0.5, 0.0)
	_radius.tooltip_text = "選んだ頂点の角を丸める半径。隣り合う辺が短い場合は実際の半径が小さくなる。"
	_radius.value_changed.connect(_canvas.set_radius)
	_vertex_settings.add_child(_radius)
	_applied_radius = Label.new()
	_vertex_settings.add_child(_applied_radius)
	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_context_bar.add_child(_status)
	add_control_to_container(CONTAINER_CANVAS_EDITOR_BOTTOM, _context_bar)


func _on_menu(command: int) -> void:
	if not field:
		return
	match command:
		Menu.WALL:
			_canvas.start_placement(Canvas.Place.WALL)
		Menu.FLIPPER:
			_canvas.start_placement(Canvas.Place.FLIPPER)
		Menu.BUMPER:
			_canvas.start_placement(Canvas.Place.BUMPER)
		Menu.COLLISION:
			_show_collision = not _show_collision
			_save_setting("show_collision", _show_collision)
		Menu.SWEEP:
			_show_sweep = not _show_sweep
			_save_setting("show_sweep", _show_sweep)
		Menu.AXIS_VISIBLE:
			_show_axis = not _show_axis
			_save_setting("show_axis", _show_axis)
		Menu.CENTER_VIEW:
			_center_view(field.get_instance_id(), false)
		Menu.POSITION_SNAP:
			position_snap = not position_snap
			_save_setting("position_snap", position_snap)
		Menu.ANGLE_SNAP:
			angle_snap = not angle_snap
			_save_setting("angle_snap", angle_snap)
		Menu.ENDPOINT_SNAP:
			endpoint_snap = not endpoint_snap
			_save_setting("endpoint_snap", endpoint_snap)
		Menu.ANGLE_STEP:
			_angle_value.set_value_no_signal(angle_step)
			_angle_dialog.popup_centered(Vector2i(300, 110))
	if command in [Menu.POSITION_SNAP, Menu.ANGLE_SNAP, Menu.ENDPOINT_SNAP]:
		_update_snap_menu()
	refresh()


func _center_view(board: int, shrink_only: bool) -> void:
	if is_instance_valid(field) and field.get_instance_id() == board and is_instance_valid(_overlay):
		Guides.fit_view(_overlay, Guides.content_bounds(field, objects), shrink_only)


func _open_axis_dialog() -> void:
	if is_instance_valid(field):
		_axis_value.set_value_no_signal(axis())
		_axis_dialog.popup_centered(Vector2i(300, 110))


func _update_display_menu() -> void:
	var popup := _display_menu.get_popup()
	popup.set_item_checked(popup.get_item_index(Menu.COLLISION), _show_collision)
	popup.set_item_checked(popup.get_item_index(Menu.SWEEP), _show_sweep)
	popup.set_item_checked(popup.get_item_index(Menu.AXIS_VISIBLE), _show_axis)


func _update_snap_menu() -> void:
	var popup := _snap_menu.get_popup()
	popup.set_item_checked(popup.get_item_index(Menu.POSITION_SNAP), position_snap)
	popup.set_item_checked(popup.get_item_index(Menu.ANGLE_SNAP), angle_snap)
	popup.set_item_checked(popup.get_item_index(Menu.ENDPOINT_SNAP), endpoint_snap)


func _on_context_command(command: int) -> void:
	var item := _canvas.selected
	if not is_instance_valid(item):
		return
	match command:
		Context.REMOVE:
			_canvas.remove_vertex()
		Context.EXTEND:
			_canvas.begin_extension()
		Context.PAIR:
			_create_pair(item)
		Context.INTERNAL:
			_create_internal(item as Wall)
		Context.UNLINK:
			_unlink(item)
		Context.GO_TO_SOURCE:
			var source := source_for(item)
			if source:
				select_object(source)
	refresh()


func _hint(item: Node2D) -> String:
	match _canvas.placement:
		Canvas.Place.WALL:
			return "クリックで頂点を追加。Enter または右クリックで完成。Esc で中止。"
		Canvas.Place.EXTEND:
			return "延長先をクリック。Esc で中止。"
		Canvas.Place.FLIPPER, Canvas.Place.BUMPER:
			return "置きたい場所をクリック。Esc で中止。"
	if not is_instance_valid(item):
		return ""
	var source := source_for(item)
	if source:
		return "ミラーの反転先（編集元は %s）" % source.name
	if item is Wall:
		return "水色の丸で頂点を移動。紫のひし形で弧を調整。区間を Alt+クリックで頂点を追加。"
	return "本体をドラッグして移動。紫のひし形で大きさを調整。黄色い輪で回転。"


func _draw_selection(overlay: Control) -> void:
	var item := _canvas.selected
	if not is_instance_valid(item) or not item.is_visible_in_tree():
		return
	var locked := source_for(item) != null
	var counterpart := source_for(item) if locked else target_for(item)
	if counterpart:
		_draw_pair_label(overlay, item, "反転先" if locked else "編集元")
		_draw_pair_label(overlay, counterpart, "編集元" if locked else "反転先")
	if item is Wall:
		Guides.wall(overlay, item, _canvas.vertex, half_for(item), locked)
	elif item is Flipper:
		_guides.flipper(overlay, item, not locked, _show_sweep)
	elif not locked:
		var model := Guides.projection(item)
		Guides.diamond(overlay, model * Vector2(item.radius, 0), 5.0, Guides.ARC)
	if not locked:
		var handle := Guides.rotation_handle(item)
		overlay.draw_line(Guides.projection(item).origin, handle, Guides.TARGET, 1, true)
		overlay.draw_arc(handle, 5, 0, TAU, 20, Guides.ACTIVE, 1.5, true)
	if _show_collision:
		Guides.collision(overlay, item)


func _draw_pair_label(overlay: Control, item: Node2D, label: String) -> void:
	var center := Vector2.ZERO
	if item is Wall and not item.line.is_empty():
		center = item.line[item.line.size() / 2]
	elif item is Flipper:
		center = Vector2(item.length * 0.5, item.pivot().y)
	var point := Guides.projection(item) * center + Vector2(8, -9)
	overlay.draw_string(
		overlay.get_theme_default_font(), point, label, HORIZONTAL_ALIGNMENT_LEFT, -1,
		roundi(13 * EditorInterface.get_editor_scale()), Guides.ACTIVE
	)


func _draw_placement(overlay: Control) -> void:
	if not _canvas.candidate.is_empty():
		overlay.draw_arc(_canvas.candidate.screen, 10, 0, TAU, 24, Guides.ACTIVE, 2, true)
	if _canvas.placement == Canvas.Place.NONE or not _canvas.has_cursor:
		return
	var view := Guides.projection(field)
	var current := view * _canvas.cursor
	overlay.draw_circle(current, 4, Guides.ACTIVE, true, -1, true)
	if _canvas.placement == Canvas.Place.WALL:
		var line: PackedVector2Array = view * _canvas.draft
		line.append(current)
		if line.size() >= 2:
			overlay.draw_polyline(line, Guides.ACTIVE, 2, true)
	elif _canvas.placement == Canvas.Place.EXTEND and is_instance_valid(_canvas.selected):
		var wall := _canvas.selected as Wall
		var start := Guides.projection(wall) * wall.outline.points[_canvas.vertex]
		overlay.draw_line(start, current, Guides.ACTIVE, 2, true)


func _read_settings() -> void:
	var settings := EditorInterface.get_editor_settings()
	interval = int(settings.get_project_metadata(SETTINGS, "interval", 16))
	if not STEPS.has(interval):
		interval = 16
	angle_step = clampf(float(settings.get_project_metadata(SETTINGS, "angle_step", 5.0)), 0.5, 90.0)
	var previous_snap := bool(settings.get_project_metadata(SETTINGS, "snapping", true))
	position_snap = bool(settings.get_project_metadata(SETTINGS, "position_snap", previous_snap))
	angle_snap = bool(settings.get_project_metadata(SETTINGS, "angle_snap", previous_snap))
	endpoint_snap = bool(settings.get_project_metadata(SETTINGS, "endpoint_snap", true))
	var legacy_grid := bool(settings.get_project_metadata(SETTINGS, "show_grid", true))
	var default_grid := Guides.GridMode.SHOW if legacy_grid else Guides.GridMode.HIDE
	var grid_mode := clampi(
		int(settings.get_project_metadata(SETTINGS, "grid_mode", default_grid)),
		Guides.GridMode.SHOW, Guides.GridMode.HIDE
	)
	_guides.set_grid_mode(grid_mode)
	_show_collision = bool(settings.get_project_metadata(SETTINGS, "show_collision", false))
	_show_sweep = bool(settings.get_project_metadata(SETTINGS, "show_sweep", true))
	_show_axis = bool(settings.get_project_metadata(SETTINGS, "show_axis", true))


func _set_interval(index: int) -> void:
	_step.select(index)
	interval = STEPS[index]
	_save_setting("interval", interval)


func _set_grid_mode(mode: int) -> void:
	_save_setting("grid_mode", mode)


func _save_setting(key: String, value: Variant) -> void:
	EditorInterface.get_editor_settings().set_project_metadata(SETTINGS, key, value)
	refresh()


func _button(label: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	return button


func _spin(units: String, minimum: float, maximum: float, step: float, value: float) -> SpinBox:
	var spin := SpinBox.new()
	spin.custom_minimum_size.x = 84.0 * EditorInterface.get_editor_scale()
	spin.suffix = units
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = step
	spin.value = value
	return spin
