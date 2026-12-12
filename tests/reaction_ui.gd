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
	var cfg := ConfigFile.new()
	cfg.load(Board.REACTION_SETTINGS_PATH)
	var had_setting := cfg.has_section_key("reactions", "disabled")
	var saved = cfg.get_value("reactions", "disabled", [])
	if Board.save_disabled_reactions([]) != OK:
		printerr("FAIL: could not prepare reaction settings")
		quit(1)
		return
	var available := Board.available_reaction_ids()
	if not available.has("sticker_scythe") or not available.has("sticker_wave"):
		failures.append("bundled stickers are not available")
	var expected_optional := OS.get_environment("CW_EXPECT_OPTIONAL")
	if expected_optional in ["absent", "partial", "present"]:
		if available.has("sticker") != (expected_optional == "present"):
			failures.append("optional sticker availability is incorrect for " + expected_optional)
	var board = Board.new()
	root.add_child(board)
	board.set_process(false)
	board.hide()
	board.game = TestGame.new()
	board.local_player = 0
	board.ai_agent = RefCounted.new()
	board._refresh_reaction_visibility()
	board._layout_reaction_picker(false)
	if board._reaction_grid.get_child_count() != available.size() or not board.reaction_button.visible:
		failures.append("picker contains missing reactions or is unavailable")
	if expected_optional in ["absent", "partial"]:
		board.net = TestNet.new()
		board.ai_agent = null
		board._reaction_last_send_ms = -1000000
		board._send_reaction("sticker")
		if not board.net.sent.is_empty() or board._sticker_frames.has("sticker"):
			failures.append("missing sticker was sent")
		board.net = null
		board.ai_agent = RefCounted.new()
	for id: String in Board.REACTION_IDS:
		if Board.REACTION_STICKERS.has(id) and available.has(id) != Board.sticker_frames_available(id):
			failures.append("incorrect availability: " + id)
	if expected_optional == "present":
		board._send_reaction("sticker")
		if not board._sticker_frames.has("sticker") or board._sticker_frames["sticker"].size() != 35:
			failures.append("complete optional sticker did not load")
		board._reaction_last_send_ms = -1000000
	board._send_reaction("sticker_wave")
	await process_frame
	var local: Dictionary = board._reaction_views["bottom"]
	board._tick_reactions(0.2)
	if local["sticker"] != "sticker_wave" or local["frame"] < 5 or not local["image"].visible:
		failures.append("waving sticker did not animate in bot mode")
	board._reaction_last_send_ms = -1000000
	board._send_reaction("sticker_scythe")
	board._tick_reactions(0.2)
	if local["sticker"] != "sticker_scythe" or absf(local["image"].rotation) < deg_to_rad(25.0):
		failures.append("scythe did not swing")
	board._reaction_last_send_ms = -1000000
	board._send_reaction("like")
	if local["image"].rotation != 0.0 or local["label"].text != "👍":
		failures.append("emoji did not reset the sticker transform")
	var net := TestNet.new()
	board.ai_agent = null
	board.net = net
	board._reaction_last_send_ms = -1000000
	board._reaction_last_receive_ms = -1000000
	board._send_reaction("sticker_wave")
	board.net_receive({"t": "reaction", "id": "sticker_wave"})
	board._tick_reactions(0.2)
	var remote: Dictionary = board._reaction_views["top"]
	if net.sent.size() != 1 or net.sent[0].get("id") != "sticker_wave" \
			or remote["sticker"] != "sticker_wave" or remote["frame"] < 5:
		failures.append("waving sticker was not sent, received, or animated")
	var disabled := available.duplicate()
	disabled.erase("love")
	if Board.save_disabled_reactions(disabled) != OK:
		failures.append("could not save disabled reactions")
	board.refresh_reaction_settings()
	await process_frame
	if board._reaction_grid.get_child(0).visible or not board._reaction_grid.get_child(1).visible:
		failures.append("saved selection did not filter reactions")
	var fresh = Board.new()
	root.add_child(fresh)
	if fresh._reaction_grid.get_child(0).visible or not fresh._reaction_grid.get_child(1).visible:
		failures.append("saved selection was not restored on a new board")
	fresh.free()
	board.free()
	var restore := ConfigFile.new()
	if restore.load(Board.REACTION_SETTINGS_PATH) != OK:
		failures.append("could not load settings for restoration")
	else:
		if had_setting:
			restore.set_value("reactions", "disabled", saved)
		elif restore.has_section_key("reactions", "disabled"):
			restore.erase_section_key("reactions", "disabled")
		if restore.save(Board.REACTION_SETTINGS_PATH) != OK:
			failures.append("could not restore reaction settings")
	for failure in failures:
		printerr("FAIL: ", failure)
	if failures.is_empty():
		print("OK: optional reaction assets, animation, settings, online and bot modes")
	quit(0 if failures.is_empty() else 1)
