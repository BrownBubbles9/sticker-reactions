extends SceneTree

const Board = preload("res://scripts/ui/board.gd")

class TestGame:
	var players := [null, null]
	var phase := "main"

class TestNet:
	var team := false
	var active := true
	var sent: Array = []

	func send(data: Dictionary) -> void:
		sent.append(data)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures: Array[String] = []
	var saved_cfg := ConfigFile.new()
	saved_cfg.load(Board.REACTION_SETTINGS_PATH)
	var had_setting := saved_cfg.has_section_key("reactions", "disabled")
	var saved_value = saved_cfg.get_value("reactions", "disabled", [])
	if Board.save_disabled_reactions([]) != OK:
		printerr("FAIL: could not prepare reaction settings")
		quit(1)
		return

	var board = Board.new()
	root.add_child(board)
	board.set_process(false)
	board.hide()
	board.game = TestGame.new()
	board.local_player = 0
	board.ai_agent = RefCounted.new()
	board._refresh_reaction_visibility()
	board._layout_reaction_picker(false)
	if Board.REACTION_IDS != ["like", "love", "laugh", "wow", "sad"] \
			or not board.reaction_button.visible or board.reaction_button.disabled \
			or board._reaction_grid.get_child_count() != Board.REACTION_IDS.size():
		failures.append("picker contains unsupported reactions or is unavailable against a bot")
	board.reaction_button.pressed.emit()
	if not board.reaction_picker.visible:
		failures.append("reaction picker did not open")

	board._send_reaction("sad")
	var local_view: Dictionary = board._reaction_views["bottom"]
	if not local_view["panel"].visible or local_view["label"].text != "😢" \
			or local_view["image"].visible or local_view["panel"].size != Vector2(112, 112):
		failures.append("bot match emoji was not displayed")
	board._tick_reactions(2.9)
	if not local_view["panel"].visible:
		failures.append("emoji disappeared before three seconds")
	board._tick_reactions(0.11)
	if local_view["panel"].visible:
		failures.append("emoji remained visible after three seconds")

	var net := TestNet.new()
	board.ai_agent = null
	board.net = net
	board._reaction_last_send_ms = -1000000
	board._reaction_last_receive_ms = -1000000
	board._refresh_reaction_visibility()
	board._send_reaction("like")
	board.net_receive({"t": "reaction", "id": "wow"})
	var remote_view: Dictionary = board._reaction_views["top"]
	if net.sent.size() != 1 or net.sent[0].get("id") != "like" \
			or not remote_view["panel"].visible or remote_view["label"].text != "😮":
		failures.append("online emoji reactions were not sent or received")
	board._reaction_last_receive_ms = -1000000
	board.net_receive({"t": "reaction", "id": "sticker_14"})
	if remote_view["label"].text != "😮":
		failures.append("unavailable sticker reaction was accepted")

	var disabled: Array = Board.REACTION_IDS.duplicate()
	disabled.erase("love")
	if Board.save_disabled_reactions(disabled) != OK:
		failures.append("could not save disabled reactions")
	board.refresh_reaction_settings()
	await process_frame
	await process_frame
	if Board.disabled_reactions() != disabled or board._reaction_grid.get_child(0).visible \
			or not board._reaction_grid.get_child(1).visible or board._reaction_grid.get_child(2).visible \
			or board.reaction_picker.size.y > 100.0:
		failures.append("saved emoji selection did not filter and resize the picker")
	var fresh = Board.new()
	root.add_child(fresh)
	if fresh._reaction_grid.get_child(0).visible or not fresh._reaction_grid.get_child(1).visible:
		failures.append("emoji settings were not restored on a new board")
	fresh.free()

	board._reaction_last_send_ms = -1000000
	var sent_before := net.sent.size()
	board._send_reaction("like")
	if net.sent.size() != sent_before:
		failures.append("disabled emoji reaction was sent")
	board._send_reaction("love")
	if net.sent.size() != sent_before + 1 or net.sent.back().get("id") != "love":
		failures.append("enabled emoji reaction could not be sent")

	if Board.save_disabled_reactions(Board.REACTION_IDS.duplicate()) != OK:
		failures.append("could not disable all emoji reactions")
	board.refresh_reaction_settings()
	board._reaction_last_receive_ms = -1000000
	board.net_receive({"t": "reaction", "id": "like"})
	if board.reaction_button.visible or remote_view["label"].text != "👍":
		failures.append("empty selection or incoming emoji was handled incorrectly")

	board.free()
	var restore := ConfigFile.new()
	if restore.load(Board.REACTION_SETTINGS_PATH) != OK:
		failures.append("could not load settings for restoration")
	else:
		if had_setting:
			restore.set_value("reactions", "disabled", saved_value)
		elif restore.has_section_key("reactions", "disabled"):
			restore.erase_section_key("reactions", "disabled")
		if restore.save(Board.REACTION_SETTINGS_PATH) != OK:
			failures.append("could not restore reaction settings")
	for failure in failures:
		printerr("FAIL: ", failure)
	if failures.is_empty():
		print("OK: emoji reactions, settings, online and bot modes")
	quit(0 if failures.is_empty() else 1)
