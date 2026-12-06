extends SceneTree


func _initialize() -> void:
	_load_suite.call_deferred()


func _load_suite() -> void:
	var arguments := OS.get_cmdline_user_args()
	if arguments.size() != 1:
		push_error("Usage: godot --headless --script res://tests/run.gd -- res://path/to/test.gd")
		quit(1)
		return
	# Autoload の初期化が完了してから、テストとその依存スクリプトを読み込む。
	var suite := load(arguments[0]) as GDScript
	if suite == null or not suite.can_instantiate() or suite.get_instance_base_type() != &"SceneTree":
		push_error("Expected a SceneTree test script.")
		quit(1)
		return
	set_script(suite)
	call("_initialize")
