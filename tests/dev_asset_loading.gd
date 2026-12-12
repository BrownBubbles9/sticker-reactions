extends SceneTree


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main = scene.instantiate()
	root.add_child(main)
	main.set_process(false)
	var scripts: Dictionary = main.get_script().get_script_constant_map()
	var board_script: Script = scripts.get("Board")
	var run_script: Script = scripts.get("RunScreen")
	var board = board_script.new()
	var ok: bool = board.has_method("_send_reaction") and board.has_method("refresh_external_assets") \
		and board_script.PLAYMAT != null and run_script.CARD_BACK != null
	board.free()
	main.free()
	if not ok:
		printerr("FAIL: project scripts or installed assets were not loaded")
		quit(1)
		return
	print("OK: project scripts and installed assets")
	quit(0)
