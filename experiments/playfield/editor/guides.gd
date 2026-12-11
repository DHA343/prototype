@tool
extends RefCounted

signal grid_mode_selected(mode: int)

enum GridMode {
	SHOW,
	WHEN_SNAPPING,
	HIDE,
	TOGGLE,
}

const Mirrors = preload("res://experiments/playfield/editor/mirrors.gd")
const Outline = preload("res://experiments/playfield/wall_outline.gd")
const Wall = preload("res://experiments/playfield/wall.gd")
const Flipper = preload("res://experiments/playfield/flipper.gd")
const Bumper = preload("res://experiments/playfield/bumper.gd")

const POINT := Color("#a9e6ff")
const ACTIVE := Color("#ffe792")
const ARC := Color("#eaa9ee")
const TARGET := Color("#9ea5b0")
const AXIS := Color(0.94, 0.65, 0.89, 0.6)
const COLLISION := Color("#72efad")

var _native_grid: PopupMenu
var _native_canvas: Control
var _view_menu: PopupMenu
var _grid_entry := -1
var _board_grid: PopupMenu
var _grid_mode := GridMode.SHOW
var _grid_requested := false
var _saved_grid_mode := -1
var _sweep_signature: Array
var _swept_polygon: PackedVector2Array


static func projection(item: Node2D) -> Transform2D:
	var view := EditorInterface.get_editor_viewport_2d().global_canvas_transform
	return view * item.get_global_transform_with_canvas()


static func wall(
	overlay: Control, node: Wall, selected: int, half: Dictionary, locked: bool
) -> void:
	var transform := projection(node)
	var outline := node.outline
	var limit := outline.points.size() if half.is_empty() else half.outline.points.size() as int
	var scale := EditorInterface.get_editor_scale()
	for index in outline.points.size():
		var point := transform * outline.points[index]
		var tint := POINT if index < limit and not locked else TARGET
		if selected == index:
			tint = ACTIVE
		overlay.draw_circle(point, (5.5 if index == selected else 4.0) * scale, tint, true, -1, true)

	if locked:
		return
	for index in outline.edge_count(node.closed):
		if index >= limit - 1 and not half.is_empty() and Mirrors.seam(
			half, node.closed, index, outline.points.size()
		).is_empty():
			continue
		var a := outline.points[index]
		var b := outline.points[(index + 1) % outline.points.size()]
		if a.is_equal_approx(b):
			continue
		var point := transform * Outline.arc_point(a, b, outline.bulges[index], 0.5)
		diamond(overlay, point, 4.0 * scale, ARC)


func flipper(overlay: Control, node: Flipper, controls: bool, sweep: bool) -> void:
	var transform := projection(node)
	var pivot := node.pivot()
	var rest := transform * node.polygon
	if sweep and rest.size() >= 3:
		var spin := deg_to_rad(node.travel) * node.direction
		var signature := [node.polygon, pivot, spin]
		if _sweep_signature != signature:
			_sweep_signature = signature
			_swept_polygon = sweep_polygon(node.polygon, pivot, spin)
		if _swept_polygon.size() >= 3:
			overlay.draw_colored_polygon(transform * _swept_polygon, Color(1, 0.76, 0.35, 0.20))
		_outline(overlay, rest, POINT)
		_outline(overlay, transform * _rotated(node.polygon, pivot, spin), ACTIVE)
	overlay.draw_arc(transform * pivot, 5, 0, TAU, 24, ARC, 1.5, true)
	overlay.draw_circle(transform.origin, 4, POINT, true, -1, true)
	if controls:
		for handle in flipper_handles(node).values():
			diamond(overlay, transform * handle, 5.0, ARC)


static func flipper_handles(node: Flipper) -> Dictionary:
	var side := -1.0 if node.body_above_edge else 1.0
	return {
		&"length": Vector2(node.length, 0),
		&"root_diameter": Vector2(0, node.root_diameter * side),
		&"tip_diameter": Vector2(node.length, node.tip_diameter * side),
	}


static func rotation_handle(node: Node2D) -> Vector2:
	var origin := projection(node)
	return origin.origin - origin.y.normalized() * 30.0 * EditorInterface.get_editor_scale()


static func diamond(overlay: Control, point: Vector2, radius: float, color: Color) -> void:
	overlay.draw_colored_polygon(PackedVector2Array([
		point + Vector2.UP * radius, point + Vector2.RIGHT * radius,
		point + Vector2.DOWN * radius, point + Vector2.LEFT * radius,
	]), color)


static func grid(overlay: Control, field: Node2D, interval: float) -> void:
	var view := projection(field)
	if absf(view.determinant()) < 0.000001:
		return
	var inverse := view.affine_inverse()
	var bounds := Rect2(inverse * Vector2.ZERO, Vector2.ZERO)
	for point in [Vector2(overlay.size.x, 0), overlay.size, Vector2(0, overlay.size.y)]:
		bounds = bounds.expand(inverse * point)

	var step := interval
	var zoom := minf(view.x.length(), view.y.length())
	while step * zoom < 13.0:
		step *= 2.0
	var last := bounds.end
	var color := Color(0.51, 0.69, 0.80, 0.20)
	for index in range(floori(bounds.position.x / step), ceili(last.x / step) + 1):
		var x := index * step
		overlay.draw_line(view * Vector2(x, bounds.position.y), view * Vector2(x, last.y), color)
	for index in range(floori(bounds.position.y / step), ceili(last.y / step) + 1):
		var y := index * step
		overlay.draw_line(view * Vector2(bounds.position.x, y), view * Vector2(last.x, y), color)


static func axis(overlay: Control, field: Node2D, x: float) -> void:
	var view := projection(field)
	var point := view * Vector2(x, 0)
	var down := view.y.normalized()
	var span := overlay.size.length() + point.distance_to(overlay.size * 0.5)
	overlay.draw_dashed_line(point - down * span, point + down * span, AXIS, 1, 8, true)


static func collision(overlay: Control, item: Node2D) -> void:
	for node in item.get_children(true):
		if node is not CollisionShape2D:
			continue
		var shape: Shape2D = node.shape
		var canvas := projection(node)
		if shape is ConcavePolygonShape2D:
			overlay.draw_multiline(canvas * shape.segments, COLLISION, 1.5, true)
		elif shape is ConvexPolygonShape2D:
			_outline(overlay, canvas * shape.points, COLLISION)
		elif shape is CircleShape2D:
			var points := PackedVector2Array()
			for index in 48:
				points.append(canvas * (Vector2.from_angle(TAU * index / 48) * shape.radius))
			_outline(overlay, points, COLLISION)


static func sweep_polygon(polygon: PackedVector2Array, pivot: Vector2, radians: float) -> PackedVector2Array:
	var farthest := 0.0
	for point in polygon:
		farthest = maxf(farthest, point.distance_to(pivot))
	var step := minf(deg_to_rad(6.0), 8.0 / maxf(farthest, 1.0))
	var count := clampi(ceili(absf(radians) / step), 1, 96)
	var envelope := polygon
	for index in range(1, count + 1):
		var pose := _rotated(polygon, pivot, radians * float(index) / count)
		# 各姿勢は回転軸を共有するため、和集合は一つの輪郭になる。
		var merged := Geometry2D.merge_polygons(envelope, pose)
		if not merged.is_empty():
			envelope = merged[0]
	return envelope


func claim_native_grid(overlay: Control) -> bool:
	if is_instance_valid(_board_grid):
		return true
	_grid_requested = true
	var item := _canvas_editor(overlay)
	if not item:
		return false
	# Godot 4.7 の標準グリッドサブメニュー。ラベルはエディタの翻訳に依存する。
	for child in item.find_children("*", "PopupMenu", true, false):
		var popup := child as PopupMenu
		if popup.item_count != 5 or not popup.is_item_separator(3):
			continue
		if not popup.is_item_radio_checkable(0) or not popup.is_item_radio_checkable(1):
			continue
		if not popup.is_item_radio_checkable(2) or not popup.get_item_shortcut(4):
			continue
		var parent := popup.get_parent() as PopupMenu
		if parent:
			for index in parent.item_count:
				if parent.get_item_submenu_node(index) == popup:
					_replace_grid_menu.call_deferred(item, parent, index, popup)
					return false
	return false


func set_grid_mode(mode: int) -> void:
	_grid_mode = mode as GridMode
	if is_instance_valid(_board_grid):
		for index in 3:
			_board_grid.set_item_checked(index, index == mode)


func shows_grid(snapping: bool) -> bool:
	if not is_instance_valid(_board_grid):
		return false
	return _grid_mode == GridMode.SHOW or (_grid_mode == GridMode.WHEN_SNAPPING and snapping)


func _replace_grid_menu(canvas: Control, parent: PopupMenu, entry: int, popup: PopupMenu) -> void:
	if not _grid_requested or is_instance_valid(_board_grid):
		return
	if parent.get_item_submenu_node(entry) != popup:
		return
	popup.about_to_popup.emit()
	for index in 3:
		if popup.is_item_checked(index):
			_saved_grid_mode = popup.get_item_id(index)
			break
	if _saved_grid_mode < 0:
		return

	_native_grid = popup
	_native_canvas = canvas
	_view_menu = parent
	_grid_entry = entry
	_board_grid = PopupMenu.new()
	_board_grid.add_radio_check_item("表示", GridMode.SHOW)
	_board_grid.add_radio_check_item("「グリッドに揃える」がオンのときだけ表示", GridMode.WHEN_SNAPPING)
	_board_grid.add_radio_check_item("隠す", GridMode.HIDE)
	_board_grid.add_separator()
	_board_grid.add_shortcut(popup.get_item_shortcut(4), GridMode.TOGGLE)
	_board_grid.set_item_text(4, "グリッドの表示を切り替え")
	_board_grid.id_pressed.connect(_on_board_grid_selected)
	# 標準の描画は止め、同じ場所に盤面グリッドの表示設定を置く。
	_hide_native_grid()
	parent.set_item_submenu_node(entry, _board_grid)
	_native_canvas.connect(&"grid_visibility_changed", _on_native_grid_changed)
	set_grid_mode(_grid_mode)
	_native_canvas.queue_redraw()


static func content_bounds(field: Node2D, objects: Array[Node2D]) -> Rect2:
	var bounds := Rect2(field.get_global_transform_with_canvas().origin, Vector2.ZERO)
	var has_content := false
	for item in objects:
		if not item.is_visible_in_tree():
			continue
		var model := item.get_global_transform_with_canvas()
		var outline := PackedVector2Array()
		if item is Wall:
			outline = item.line
		elif item is Flipper:
			outline = item.polygon
		else:
			var radius: float = item.radius
			outline = PackedVector2Array([
				Vector2(-radius, -radius), Vector2(radius, -radius),
				Vector2(radius, radius), Vector2(-radius, radius),
			])
		for local in outline:
			var point := model * local
			bounds = bounds.expand(point) if has_content else Rect2(point, Vector2.ZERO)
			has_content = true
	return bounds


static func fit_view(overlay: Control, bounds: Rect2, shrink_only: bool) -> void:
	var editor := _canvas_editor(overlay)
	if not editor:
		return
	editor.call(&"center_at", bounds.get_center())
	if bounds.size.is_zero_approx():
		return
	var widgets := overlay.find_children("*", "EditorZoomWidget", true, false)
	if widgets.is_empty():
		return
	var widget: Node = widgets[0]
	var ratio := (overlay.size * 0.84) / bounds.size.max(Vector2.ONE)
	var ceiling := float(widget.call(&"get_zoom")) if shrink_only else (
		maxf(1.0, EditorInterface.get_editor_scale()) * 2.0
	)
	widget.emit_signal(&"zoom_changed", minf(minf(ratio.x, ratio.y), ceiling))

func release_native_grid() -> void:
	_grid_requested = false
	if is_instance_valid(_native_canvas):
		_native_canvas.disconnect(&"grid_visibility_changed", _on_native_grid_changed)
	if is_instance_valid(_native_grid):
		_view_menu.set_item_submenu_node(_grid_entry, _native_grid)
		_native_grid.id_pressed.emit(_saved_grid_mode)
	if is_instance_valid(_board_grid):
		_board_grid.queue_free()
	_board_grid = null
	_view_menu = null
	_grid_entry = -1
	_native_grid = null
	_native_canvas = null
	_saved_grid_mode = -1


func _on_board_grid_selected(id: int) -> void:
	if id == GridMode.TOGGLE:
		id = GridMode.SHOW if _grid_mode == GridMode.HIDE else GridMode.HIDE
	set_grid_mode(id)
	grid_mode_selected.emit(id)


func _on_native_grid_changed(visible: bool) -> void:
	if visible:
		_hide_native_grid.call_deferred()


func _hide_native_grid() -> void:
	if is_instance_valid(_native_grid):
		_native_grid.id_pressed.emit(_native_grid.get_item_id(2))


static func _canvas_editor(overlay: Control) -> Control:
	var item: Node = overlay
	while item and item.get_class() != "CanvasItemEditor":
		item = item.get_parent()
	return item as Control


static func _rotated(polygon: PackedVector2Array, pivot: Vector2, angle: float) -> PackedVector2Array:
	var result := PackedVector2Array()
	for point in polygon:
		result.append(pivot + (point - pivot).rotated(angle))
	return result


static func _outline(overlay: Control, points: PackedVector2Array, color: Color) -> void:
	if points.size() < 2:
		return
	points = points.duplicate()
	points.append(points[0])
	overlay.draw_polyline(points, color, 1.5, true)
