@tool
extends EditorInspectorPlugin

const Mirrors = preload("res://experiments/playfield/editor/mirrors.gd")
const LABELS := {
	&"closed": "壁を閉じる",
	&"bounce": "反発係数",
	&"line_color": "線の色",
	&"line_width": "線幅",
	&"length": "長さ",
	&"root_diameter": "根元の直径",
	&"tip_diameter": "先端の直径",
	&"travel": "回転できる角度",
	&"direction": "回転方向",
	&"input_side": "入力の割り当て",
	&"body_above_edge": "本体の位置（基準辺に対して）",
	&"radius": "半径",
}

var workbench: EditorPlugin


func _can_handle(object: Object) -> bool:
	return object is Node2D and is_instance_valid(workbench) and workbench.source_for(object) != null


func _parse_begin(object: Object) -> void:
	var source: Node2D = workbench.source_for(object)
	var label := Label.new()
	label.text = "ミラーの反転先（編集元は %s）" % source.name
	add_custom_control(label)
	var item := object as Node2D
	var placement := Label.new()
	placement.text = "位置 %s　角度 %.1f°" % [item.position, item.rotation_degrees]
	add_custom_control(placement)
	for key: StringName in Mirrors.snapshot(item):
		if LABELS.has(key):
			var row := Label.new()
			row.text = "%s  %s" % [LABELS[key], _property_text(key, item.get(key))]
			add_custom_control(row)


func _property_text(key: StringName, value: Variant) -> String:
	match key:
		&"closed":
			return "はい" if value else "いいえ"
		&"direction":
			return "時計回り" if value > 0 else "反時計回り"
		&"input_side":
			return "左" if value == 0 else "右"
		&"body_above_edge":
			return "上" if value else "下"
		&"travel":
			return "%.1f°" % value
		&"line_width", &"length", &"root_diameter", &"tip_diameter", &"radius":
			return "%s px" % str(value)
	return str(value)


func _parse_property(
	_object: Object, _type: Variant.Type, _name: String, _hint_type: PropertyHint,
	_hint_string: String, _usage_flags: int, _wide: bool
) -> bool:
	return true
