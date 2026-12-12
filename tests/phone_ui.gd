extends SceneTree
## The phone layout (docs/MOBILE_UI.md): every screen and every table, screenshots and checks.
## On a phone: nothing leaves the safe part of the screen (a cutout and a gesture bar are
## faked at the edges), every visible button is at least Phone.TOUCH_PART of the screen height
## on both sides, every text at least Phone.FONT_MIN units. With `pc` the same screens are shot
## in the PC layout (only the out-of-screen check), to see that the PC did not change.
##   godot --path . --resolution 2400x1080 -s res://tests/phone_ui.gd -- <output_dir> [phone|pc] [only]
## `only`: comma separated parts to run: menus, select, builder, train, online, sandbox, game, bot, tables.
## Exit code 1 when a check fails; every problem is printed with the screen's name.

const MainScene := preload("res://scenes/main.tscn")
const Board := preload("res://scripts/ui/board.gd")
const CardDB = preload("res://scripts/core/card_db.gd")
const WoodUI = preload("res://scripts/ui/wood_ui.gd")
const Phone = preload("res://scripts/ui/phone.gd")
const Winter = preload("res://scripts/ui/winter.gd")
const DeckShare = preload("res://scripts/net/deck_share.gd")

class ReactionTestNet:
	var team := false
	var active := true
	var sent: Array = []

	func send(data: Dictionary) -> void:
		sent.append(data.duplicate())


var out_dir := "user://shots_phone"
var phone := true
var only: Array = []
var _saved_reactions: Array = []
var _had_reaction_setting := false
var main
var fails := 0
var shots := 0
var problems := {}


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	if args.size() > 1:
		phone = args[1] != "pc"
	if args.size() > 2:
		only = Array(args[2].split(","))
	DirAccess.make_dir_recursive_absolute(out_dir)
	DisplayServer.window_set_mouse_passthrough(PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)]))
	if phone:
		# A camera cutout at the left edge and a gesture bar at the bottom, as a phone held sideways.
		var w := DisplayServer.window_get_size()
		Phone.fake_insets = Vector4(roundf(w.x * 0.035), 0.0, 0.0, roundf(w.y * 0.03))
	var cfg := ConfigFile.new()
	cfg.load(Board.REACTION_SETTINGS_PATH)
	_had_reaction_setting = cfg.has_section_key("reactions", "disabled")
	_saved_reactions = Board.disabled_reactions()
	if Board.save_disabled_reactions([]) != OK:
		push_error("Could not prepare reaction settings for UI test.")
		quit(1)
		return
	main = MainScene.instantiate()
	main.phone_layout = phone
	root.add_child(main)
	Winter.set_on(true, self)      # the New Year look: its snow and drifts are shot too
	_run()


func _part(name: String) -> bool:
	return only.is_empty() or only.has(name)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _idle() -> void:
	for i in 400:
		await process_frame
		if main.board == null or (not main.board._busy and main.board._choice == null):
			break
	await _wait(0.3)


## The rect of a control in window pixels.
func _px(c: Control) -> Rect2:
	var t := c.get_global_transform_with_canvas()
	var r := Rect2(t.origin, c.size * t.get_scale()).abs()
	var k := root.get_final_transform()
	return Rect2(k * r.position, r.size * k.get_scale())


## Inside a window taller than the phone, that scrolls (FitCenter): the finger brings it in.
func _in_tall_window(c: Node) -> bool:
	var p := c.get_parent()
	while p != null and p != main:
		if p.has_method("can_scroll") and p.can_scroll():
			return true
		p = p.get_parent()
	return false


func _scroll_of(c: Node) -> ScrollContainer:
	var p := c.get_parent()
	while p != null and p != main:
		if p is ScrollContainer:
			return p
		p = p.get_parent()
	return null


func _font_px(c: Control) -> float:
	var size := 0
	if c is Label and c.label_settings != null:
		size = c.label_settings.font_size
	else:
		size = c.get_theme_font_size("font_size")
	var t := c.get_global_transform_with_canvas()
	return size * t.get_scale().y * root.get_final_transform().get_scale().y


func _hidden_by_parent(c: Control) -> bool:
	var p := c.get_parent()
	while p != null and p != main:
		if p is CanvasItem and p.modulate.a < 0.05:
			return true
		if p is CanvasLayer and not p.visible:
			return true
		p = p.get_parent()
	return c.modulate.a < 0.05


## Screenshot, then the checks. `extra` controls are checked as touch targets too.
func _check(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	shots += 1
	root.get_texture().get_image().save_png("%s/%02d_%s.png" % [out_dir, shots, name])
	var win := Rect2(Vector2.ZERO, Vector2(DisplayServer.window_get_size()))
	var safe := (Phone.safe_window_rect() if phone else win).grow(2.0)
	var touch := Phone.touch_px()
	var font_min := Phone.FONT_MIN * Phone.SCALE * win.size.y / 1080.0 - 0.5
	var bad := []
	# A window over the screen: only it and the friends panel are in reach of the finger.
	var scope: Array = [main]
	for r in main.overlay.get_children():
		if r is CanvasItem and r.visible:
			scope = [main.overlay, main.social_ui]
	var all: Array = []
	for top: Node in scope:
		all.append_array(top.find_children("*", "Control", true, false))
	for c: Node in all:
		if not (c is Button or c is Label or c is LineEdit) or not c.is_visible_in_tree() or _hidden_by_parent(c):
			continue
		if c.name == "Title" or c.get_meta("phone_skip", false):
			continue
		if main.board != null and c == main.board.banner:
			continue
		var r := _px(c)
		if r.size.x < 2.0 or r.size.y < 2.0:
			continue
		var sc := _scroll_of(c)
		if sc != null:
			var sr := _px(sc)
			if not sr.intersects(r):
				continue             # scrolled away
			r = r.intersection(sr) if c is Button else r
		elif r.size.x < win.size.x - 8.0 or r.size.y < win.size.y - 8.0:
			if not safe.encloses(r) and not _in_tall_window(c):
				bad.append("out  %s «%s» %s" % [c.get_class(), _txt(c), r])
		if not phone:
			continue
		if c is Button and not c.get_meta("phone_small", false):
			if (r.size.x < touch or r.size.y < touch) and (sc == null or _px(c).size.y < touch or _px(c).size.x < touch):
				bad.append("small %s «%s» %dx%d < %d" % [c.get_class(), _txt(c), r.size.x, r.size.y, touch])
		# The table (a fixed 1920x1080 stage) keeps its own least font: board.gd P_FONT.
		var fmin := font_min
		if main.stage.is_ancestor_of(c):
			fmin = 24.0 * win.size.y / 1080.0 * 0.94
		if (c is Label or c is Button or c is LineEdit) and _txt(c) != "" and _font_px(c) < fmin:
			bad.append("font %s «%s» %d < %d" % [c.get_class(), _txt(c), _font_px(c), fmin])
	if main.board != null and phone:
		bad.append_array(_board_checks(touch))
	if phone:
		bad.append_array(await _scroll_checks(scope))
	if bad.is_empty():
		print("OK   ", name)
	else:
		fails += 1
		problems[name] = bad
		print("FAIL %s: %d" % [name, bad.size()])
		for b in bad.slice(0, 12):
			print("       ", b)


## A finger on the screen (window pixels), as a phone sends it: touches and drags; Godot makes
## the left button of them, TouchInput the scrolling.
func _finger(from: Vector2, to: Vector2, steps := 8) -> void:
	var t := InputEventScreenTouch.new()
	t.index = 0
	t.position = from
	t.pressed = true
	Input.parse_input_event(t)
	await process_frame
	for i in range(1, steps + 1):
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.position = from.lerp(to, float(i) / steps)
		d.relative = (to - from) / steps
		Input.parse_input_event(d)
		await process_frame
	var u := InputEventScreenTouch.new()
	u.index = 0
	u.position = to
	u.pressed = false
	Input.parse_input_event(u)
	await process_frame
	await process_frame


## A tap of a finger on the middle of a control.
func _finger_tap(c: Control) -> void:
	var at := _px(c).get_center()
	await _finger(at, at, 0)


## Every window taller than the screen and every list with more than it shows moves under a
## dragged finger (then goes back where it was).
func _scroll_checks(scope: Array) -> Array:
	var out := []
	var win := Vector2(DisplayServer.window_get_size())
	for n: Node in get_nodes_in_group("phone_scroll"):
		if not (n.is_visible_in_tree() and n.can_scroll()):
			continue
		var was: float = n.scroll_y
		n.scroll_y = 0.0
		n.queue_sort()
		await process_frame
		# A point of the window on the screen that is no list of its own (a finger there moves the list).
		var box := _px(n.get_child(0)).intersection(Rect2(Vector2.ZERO, win))
		var lists_in: Array = n.find_children("*", "ScrollContainer", true, false).filter(
			func(c): return c.is_visible_in_tree() and (c.get_v_scroll_bar().max_value > c.size.y + 1 or c.get_h_scroll_bar().max_value > c.size.x + 1))
		var at := Vector2(-1, -1)
		for iy in range(8, 0, -1):
			for ix in 9:
				var q := box.position + box.size * Vector2((ix + 0.5) / 9.0, (iy - 0.5) / 8.0)
				if lists_in.any(func(c): return _px(c).has_point(q)):
					continue
				at = q
				break
			if at.x >= 0.0:
				break
		if at.x < 0.0:
			out.append("tall window %s: no place to drag it" % n.get_path())
			continue
		await _finger(at, at - Vector2(0, win.y * 0.3))
		if n.scroll_y < minf(1.0, n._overflow * 0.9):
			out.append("tall window %s does not scroll under the finger (%.1f of %.1f, at %s)" % [n.get_path(), n.scroll_y, n._overflow, at])
		n.scroll_y = was
		n.queue_sort()
		await process_frame
	var lists := 0
	for top: Node in scope:
		for sc: ScrollContainer in top.find_children("*", "ScrollContainer", true, false):
			if lists >= 3 or not sc.is_visible_in_tree() or _hidden_by_parent(sc):
				continue
			var r := _px(sc)
			var vis := r.intersection(Rect2(Vector2.ZERO, win))
			if vis.size.x < 40.0 or vis.size.y < 40.0:
				continue
			var v := sc.get_v_scroll_bar().max_value > sc.size.y + 4.0 and sc.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
			var h := sc.get_h_scroll_bar().max_value > sc.size.x + 4.0 and sc.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
			if not v and not h:
				continue
			lists += 1
			var v0 := sc.scroll_vertical
			var h0 := sc.scroll_horizontal
			sc.scroll_vertical = 0
			sc.scroll_horizontal = 0
			await process_frame
			var at := vis.get_center()
			var dir := Vector2(0, -vis.size.y * 0.35) if v else Vector2(-vis.size.x * 0.35, 0)
			await _finger(at, at + dir)
			if sc.scroll_vertical < 1 and sc.scroll_horizontal < 1:
				out.append("list %s does not scroll under the finger" % sc.name)
			sc.scroll_vertical = v0
			sc.scroll_horizontal = h0
			await process_frame
	return out


## Press and release of the left button at a point of the window (pixels).
func _tap_at(px: Vector2) -> void:
	for pressed in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = pressed
		e.position = px
		e.global_position = px
		root.push_input(e)
		await process_frame


func ok_zoom(cond: bool, what: String) -> void:
	if not cond:
		fails += 1
		print("FAIL ", what)


func _txt(c: Control) -> String:
	var t = c.get("text")
	return str(t).left(28).replace("\n", " ") if t != null else ""


## The cards of the table a finger presses: the own hand and the creatures/buildings of the field.
func _board_checks(touch: float) -> Array:
	var b = main.board
	var out := []
	if b.game == null or b.picker_layer.visible or b.inspect_layer.visible:
		return out
	var k := root.get_final_transform()
	for uid in b.views:
		var v = b.views[uid]
		if not v.visible or not v.is_inside_tree():
			continue
		var c = b.game.card(uid)
		if c == null:
			continue
		var zone: String = str(c.get("zone")) if c.get("zone") != null else ""
		var rect: Rect2 = v.get_global_transform_with_canvas() * v.get_rect() if v.has_method("get_rect") else Rect2()
		if rect.size == Vector2.ZERO:
			continue
		var r := Rect2(k * rect.position, rect.size * k.get_scale()).abs()
		if (zone == "creature" or zone == "building") and minf(r.size.x, r.size.y) < touch:
			out.append("card %s %s %dx%d < %d" % [zone, c.id, r.size.x, r.size.y, touch])
	return out


func _close_overlays() -> void:
	for r in main.overlay.get_children():
		main._close_overlay(r)
	await _wait(0.4)


func _button(where: Node, text: String) -> Button:
	for btn: Button in where.find_children("*", "Button", true, false):
		if btn.is_visible_in_tree() and (btn.text == text or btn.get_meta("game", "") == text):
			return btn
	return null


func _press(where: Node, text: String) -> bool:
	var b := _button(where, text)
	if b == null:
		print("FAIL no button «%s»" % text)
		fails += 1
		return false
	b.pressed.emit()
	return true


func _run() -> void:
	await _wait(1.2)
	if _part("menus"):
		await _menus()
	if _part("select"):
		await _selects()
	if _part("builder"):
		await _builder()
	if _part("train"):
		await _train()
	if _part("online"):
		await _online()
	if _part("game"):
		await _game()
	if _part("bot"):
		await _bot_reactions()
	if _part("tables") or _part("sandbox"):
		await _tables()
	var restore := ConfigFile.new()
	if restore.load(Board.REACTION_SETTINGS_PATH) != OK:
		fails += 1
		print("FAIL could not load reaction settings for restoration")
	else:
		if _had_reaction_setting:
			restore.set_value("reactions", "disabled", _saved_reactions)
		elif restore.has_section_key("reactions", "disabled"):
			restore.erase_section_key("reactions", "disabled")
		if restore.save(Board.REACTION_SETTINGS_PATH) != OK:
			fails += 1
			print("FAIL could not restore reaction settings")
	print("PHONE %s shots=%d fails=%d" % ["phone" if phone else "pc", shots, fails])
	quit(1 if fails > 0 else 0)


## «Оформление ПК-версии» on a phone: the button, then the settings and the main menu in the PC
## layout at the phone's resolution (only the out-of-screen check), then back to the phone one.
func _pc_look() -> void:
	var kept = main._load_setting("ui", "pc_look", null)
	main.phone_device = true
	main.show_settings()
	await _wait(0.5)
	await _check("settings_phone_device")
	_settings_button("Оформление ПК").pressed.emit()
	await _wait(0.6)
	if main.phone_layout or Phone.active or not bool(main._load_setting("ui", "pc_look", false)):
		fails += 1
		problems["pc_look"] = ["the PC look did not turn on"]
		print("FAIL pc_look: still the phone layout")
	phone = false
	await _check("settings_pc_look")
	await _close_overlays()
	main.show_title()
	await _wait(0.6)
	await _check("title_pc_look")
	main.show_settings()
	await _wait(0.5)
	_settings_button("Оформление ПК").pressed.emit()
	await _wait(0.6)
	phone = true
	if not main.phone_layout or not Phone.active:
		fails += 1
		problems["phone_look"] = ["the phone layout did not come back"]
		print("FAIL phone_look: still the PC layout")
	await _check("settings_phone_again")
	await _close_overlays()
	main.phone_device = false
	if kept == null:
		var cfg := ConfigFile.new()
		cfg.load(main.SETTINGS_PATH)
		if cfg.has_section_key("ui", "pc_look"):
			cfg.erase_section_key("ui", "pc_look")
		cfg.save(main.SETTINGS_PATH)
	else:
		main._save_setting("ui", "pc_look", kept)
	main.show_title()
	await _wait(0.4)


func _settings_button(prefix: String) -> Button:
	for b in main.overlay.find_children("*", "Button", true, false):
		if b.text.begins_with(prefix) and b.is_visible_in_tree():
			return b
	push_error("no button " + prefix)
	return Button.new()


func _menus() -> void:
	main.show_title()
	await _wait(0.6)
	await _check("title")
	main.show_play_menu()
	await _wait(0.6)
	await _check("play")
	await _close_overlays()
	main.show_settings()
	await _wait(0.5)
	await _check("settings")
	await _reaction_settings_checks()
	await _close_overlays()
	if phone:
		await _pc_look()
	if not phone:
		main.show_controls()
		await _wait(0.5)
		await _check("controls")
		await _close_overlays()
	main.show_gamepad()
	await _wait(0.5)
	await _check("gamepad")
	await _close_overlays()
	main._pick_background(func(): pass)
	await _wait(0.5)
	await _check("background")
	await _close_overlays()
	main._pick_card_back()
	await _wait(0.5)
	await _check("card_back")
	await _close_overlays()
	main._rules_at = 0
	main.show_rules()
	await _wait(0.5)
	await _check("rules")
	await _close_overlays()
	# English (the «Язык» setting) and the longest section, «Жетоны»: the text scrolls on its sheet.
	var lang = main._load_setting("ui", "lang", "ru")
	main._save_setting("ui", "lang", "en")
	main._rules_at = 5
	main.show_rules()
	await _wait(0.5)
	await _check("rules_en")
	await _close_overlays()
	main._save_setting("ui", "lang", lang)
	main._rules_at = 0
	main.show_replays()
	await _wait(0.5)
	await _check("replays")
	await _close_overlays()
	main.show_login()
	await _wait(0.5)
	await _check("login")
	await _close_overlays()
	if main.account.logged_in():
		main.show_profile()
		await _wait(0.6)
		await _check("profile")
		await _close_overlays()
	main.show_title()
	await _wait(0.4)
	main.social_ui.show_panel()
	await _wait(0.6)
	await _check("social")
	# Rows of friends as the server gives them (no server here): the eye of a friend in a game fits.
	var list: VBoxContainer = main.social_ui._list
	if list != null:
		for ch in list.get_children():
			ch.queue_free()
		for r in [{"nick": "Blitz_29", "st": "menu", "fr": "friend", "rk": 1},
				{"nick": "BrownBubbles", "st": "game", "fr": "friend", "rk": 5},
				{"nick": "MiMiK", "st": "game", "fr": "friend", "rk": 6, "wc": "ABCDEF"},
				{"nick": "Doc", "st": "game", "fr": "", "rk": 3}]:
			list.add_child(main.social_ui._row(r))
		await _wait(0.3)
		await _check("social_friends")
	# A deck sent in a private chat (deck_share.gd): its box with the fan and «Забрать колоду», then
	# «Колода», the list of own decks to send.
	var ids: Array = CardDB.pool_ids()
	var deck := {}
	for i in 14:
		deck[ids[i * 5]] = 3
	var friend := "Очень_длинный_ник"
	main.social.add(friend, {"nick": friend, "text": "Глянь мою колоду", "me": false})
	main.social.add(friend, {"nick": friend, "text": DeckShare.encode({"name": "Ледяной натиск с очень длинным названием",
		"lands": ["ice", "ice", "plain", "plain"], "deck": deck, "hero": CardDB.hero_card_ids()[0]}), "me": false})
	main.social_ui.show_panel("chat", friend)
	await _wait(0.8)
	await _check("chat_deck")
	for b: Button in main.social_ui.find_children("*", "Button", true, false):
		if b.text == "Колода" and b.is_visible_in_tree():
			b.pressed.emit()
			break
	await _wait(0.5)
	await _check("deck_picker")
	main.social.chats.erase(friend)
	main.social_ui.toggle()
	await _wait(0.4)


func _selects() -> void:
	for mode in ["ai", "hotseat", "teams", "three", "run", "aivsai"]:
		main.show_title()
		await _wait(0.3)
		main.show_hero_select(mode)
		await _wait(0.9)
		await _check("select_" + mode)
		if mode == "ai":
			var sw := _button(main.overlay, "С героем")
			if sw != null:
				sw.pressed.emit()
				await _wait(0.3)
				await _check("select_ai_no_hero")
				sw.pressed.emit()
		for btn in main.overlay.find_children("*", "Button", true, false):
			if btn.text == "2  Колода":
				btn.pressed.emit()
		await _wait(0.5)
		await _check("select_%s_deck" % mode)
		await _close_overlays()
	main.show_title()
	await _wait(0.3)


func _builder() -> void:
	main.show_deck_builder("")
	await _wait(1.4)
	await _check("builder")
	await _close_overlays()
	main.show_title()
	await _wait(0.4)


func _train() -> void:
	main.open_run()
	await _wait(0.8)
	await _check("train_menu")
	await _close_overlays()
	var saved = preload("res://scripts/train/train_run.gd").new()
	if saved.restore():
		main.run = saved           # the saved run, only shown
		main.show_run()
		await _wait(1.2)
		await _check("train_map")
		main.show_title()
		main.run = null
	main.show_title()
	await _wait(0.3)


func _online() -> void:
	main.show_net_lobby()
	await _wait(0.7)
	await _check("lobby")
	main.lobby._close_lobby()
	await _close_overlays()
	main.show_title()
	main.ranked.show_rank()
	await _wait(0.7)
	await _check("rank")
	await _leaderboard()
	await _close_overlays()
	await _rank_draft()
	main.show_title()
	main.ranked.show_quick()
	await _wait(0.7)
	await _check("quick")
	await _close_overlays()
	main.show_title()
	main.show_net_lobby("lan")
	await _wait(0.7)
	await _check("lobby_lan")
	main.lobby._close_lobby()
	await _close_overlays()
	main.show_title()
	main.watch.show_watch()
	await _wait(0.7)
	await _check("watch")
	await _close_overlays()
	main.show_title()
	main.sandbox_start.show_tables()
	await _wait(0.6)
	await _check("sandbox_tables")
	await _close_overlays()
	main.show_title()
	await _wait(0.3)


## The «Лидерборд» window (leaderboard.gd) with made-up players: long nicks, a crown row, our own
## row pinned under the list, and the list moving under a finger.
func _leaderboard() -> void:
	var lb = main.ranked.leaderboard
	lb.show()
	await _wait(0.3)
	var players := []
	for i in 20:
		players.append({"nick": "Очень_длинный_ник_%d" % i if i % 4 == 1 else "player%d" % i, "av": "", "st": 11 - i / 2,
			"pts": 3000 - i * 120, "w": 50 - i, "l": 10 + i, "rb": i == 0})
	var nick: String = main.account.nick
	main.account.nick = "gerk"
	lb.fill({"op": "r_top", "players": players, "me": {"nick": "gerk", "st": 3, "pts": 400, "w": 9, "l": 8, "place": 57}})
	main.account.nick = nick
	await _wait(0.5)
	await _check("leaderboard")
	lb.close()


## The bans and the pick of a ranked match (no server: its state is set here), every deck in
## sight and pressed with a finger.
func _rank_draft() -> void:
	main.show_title()
	await _wait(0.3)
	var decks := []
	for d in CardDB.hero_ids():
		if CardDB.has_hero_card(d):
			decks.append(d)
	var r := {"phase": "ban", "decks": decks, "bans": [[], []], "done": [false, false], "left": 30}
	main.net.tour = {"names": ["Финн", "Джейк"], "rank": r}
	main.lobby.show_net_lobby("rank")
	main.ranked.draft_update()
	await _wait(0.7)
	await _check("rank_ban")
	var rk = main.ranked
	if not phone:
		main.lobby._close_lobby()
		await _close_overlays()
		return
	var win := Rect2(Vector2.ZERO, Vector2(DisplayServer.window_get_size()))
	for d in rk._tiles:
		if not win.encloses(_px(rk._tiles[d])):
			print("FAIL rank_ban: deck %s off the screen %s" % [d, _px(rk._tiles[d])])
			fails += 1
	await _finger_tap(rk._tiles[decks[0]])
	await _finger_tap(rk._tiles[decks[1]])
	if rk._sel != [decks[0], decks[1]]:
		print("FAIL rank_ban: a tap does not mark a deck: ", rk._sel)
		fails += 1
	await _finger_tap(rk._ready_btn)
	if rk._ready_btn.visible:
		print("FAIL rank_ban: «Готово» does not answer a tap")
		fails += 1
	r["phase"] = "pick"
	r["bans"] = [[decks[0], decks[1]], [decks[2]]]
	main.ranked.draft_update()
	await _wait(0.3)
	await _check("rank_pick")
	await _finger_tap(rk._tiles[decks[0]])
	if not rk._sel.is_empty():
		print("FAIL rank_pick: a banned deck was picked")
		fails += 1
	await _finger_tap(rk._tiles[decks[5]])
	if rk._sel != [decks[5]]:
		print("FAIL rank_pick: a tap does not pick a deck: ", rk._sel)
		fails += 1
	await _finger_tap(rk._ready_btn)
	if rk._ready_btn.visible:
		print("FAIL rank_pick: «Готово» does not answer a tap")
		fails += 1
	main.net.tour = {}
	main.lobby._close_lobby()
	await _close_overlays()


func _press_curtain() -> void:
	for r in main.overlay.get_children():
		for b in r.find_children("*", "Button", true, false):
			if b.is_visible_in_tree() and not b.disabled:
				b.pressed.emit()
				return


func _game() -> void:
	main.start_new_game()
	await _wait(2.0)
	await _check("coin")
	_press_curtain()
	for i in 2:
		await _wait(0.8)
		_press_curtain()
		await _wait(1.0)
		if i == 0:
			await _check("mulligan")
		main.board._mulligan_done.emit(i == 1)
		await _wait(1.2)
	_press_curtain()
	await _wait(1.5)
	_press_curtain()
	await _wait(1.0)
	await _check("board_start")
	var b = main.board
	await _reaction_checks(b, true)
	# Watchers of our match: their number in the corner, the list under it when pressed.
	b.set_spectators(["gerk", "BrownBubbles", "Длинный_ник_зрителя"])
	b._spec_button.pressed.emit()
	await _check("board_spectators")
	var many := []
	for i in 20:
		many.append("Зритель_%d" % (i + 1))
	b.set_spectators(many)
	await _check("board_spectators_20")
	b.set_spectators([])
	var p: int = main.game.turn_player
	b._open_inspect(main.game.players[p].hand[0].id)
	await _wait(0.5)
	await _check("inspect")
	b._close_inspect()
	var ids := []
	for c in main.game.players[p].deck:
		ids.append(c.id)
	b._show_cards("Колода", ids)
	await _wait(0.6)
	await _check("picker")
	b.picker_layer.visible = false
	main.show_pause()
	await _wait(0.5)
	await _check("pause")
	_press(main.overlay, "Настройки")
	await _wait(0.5)
	await _reaction_settings_checks(b)
	await _close_overlays()
	main._on_game_over(0)
	await _wait(1.6)
	await _check("game_over")
	await _close_overlays()
	main.show_title()
	await _wait(0.5)


func _reaction_checks(b: Control, test_tap := false) -> void:
	var previous_net = b.net
	var previous_agent: Object = b.ai_agent
	var previous_player: int = b.local_player
	var previous_chat_visible: bool = b.chat_button.visible
	var previous_send_ms: int = b._reaction_last_send_ms
	var previous_receive_ms: int = b._reaction_last_receive_ms
	var previous_panel_position: Vector2 = b.hero_ui["bottom"]["panel"].position
	var fake := ReactionTestNet.new()
	b.net = fake
	b.local_player = 0
	b.chat_button.visible = true
	b._refresh_reaction_visibility()

	var panel: Control = b.hero_ui["bottom"]["panel"]
	var info: Label = b.hero_ui["bottom"]["info"]
	var widest := 0.0
	for line in info.text.split("\n"):
		widest = maxf(widest, info.label_settings.font.get_string_size(
			line, HORIZONTAL_ALIGNMENT_LEFT, -1, info.label_settings.font_size).x)
	var icon: Button = b._reaction_button_icon
	var icon_rect := Rect2(b.reaction_button.position + icon.position, icon.size)
	var info_right: float = panel.position.x + info.position.x + widest
	if not b.reaction_button.visible or not panel.position.is_equal_approx(previous_panel_position) \
			or not Rect2(panel.position, panel.size).encloses(icon_rect) or icon_rect.position.x < info_right:
		fails += 1
		problems["reaction_layout"] = ["the button is outside the panel or covers the card counts"]
		print("FAIL reaction_layout: icon=%s info_right=%s" % [icon_rect, info_right])
	else:
		print("OK   reaction_layout")

	b._send_reaction("like")
	b._send_reaction("love")
	b._send_reaction("invalid")
	var send_ok := fake.sent.size() == 1
	if send_ok:
		var sent: Dictionary = fake.sent[0]
		send_ok = sent.get("t") == "reaction" and sent.get("id") == "like"
	if not send_ok:
		fails += 1
		problems["reaction_send"] = ["invalid or cooldown-limited reactions were sent"]
		print("FAIL reaction_send")
	else:
		print("OK   reaction_send")

	b.net_receive({"t": "reaction", "id": "wow"})
	b.net_receive({"t": "reaction", "id": "laugh"})
	var remote_view: Dictionary = b._reaction_views["top"]
	if not remote_view["panel"].visible or remote_view["label"].text != "😮" \
			or remote_view["panel"].size != Vector2(112, 112):
		fails += 1
		problems["reaction_receive"] = ["valid remote reaction was not displayed or cooldown was ignored"]
		print("FAIL reaction_receive")
	else:
		print("OK   reaction_receive")

	b._reaction_last_receive_ms = -1000000
	b.net_receive({"t": "reaction", "id": "sticker_wave"})
	await process_frame
	var safe := (Phone.safe_window_rect() if phone else Rect2(Vector2.ZERO, Vector2(DisplayServer.window_get_size()))).grow(2.0)
	var expected_image_size := Vector2(204, 204) if phone else Vector2(408, 408)
	if remote_view["image"].size != expected_image_size or not safe.encloses(_px(remote_view["image"])):
		fails += 1
		problems["reaction_remote_size"] = ["the remote sticker has the wrong size or leaves the screen"]
		print("FAIL reaction_remote_size: ", _px(remote_view["image"]), " safe=", safe)
	else:
		print("OK   reaction_remote_size")

	b.net = null
	b.ai_agent = RefCounted.new()
	b._reaction_last_send_ms = -1000000
	b._refresh_reaction_visibility()
	b._send_reaction("sad")
	var local_view: Dictionary = b._reaction_views["bottom"]
	if not b.reaction_button.visible or b.reaction_button.disabled or not local_view["panel"].visible \
			or local_view["label"].text != "😢":
		fails += 1
		problems["reaction_vs_bot"] = ["a local reaction could not be used against a bot"]
		print("FAIL reaction_vs_bot")
	else:
		print("OK   reaction_vs_bot")

	b._reaction_last_send_ms = -1000000
	b._send_reaction("sticker_wave")
	if not local_view["panel"].visible or not local_view["image"].visible or b._sticker_frames["sticker_wave"].size() != 24:
		fails += 1
		problems["reaction_sticker"] = ["the animated sticker did not load for a bot match"]
		print("FAIL reaction_sticker")
	else:
		print("OK   reaction_sticker")

	if test_tap:
		await _finger_tap(icon)
		if not b.reaction_picker.visible:
			fails += 1
			problems["reaction_tap"] = ["tapping the button did not open the picker"]
			print("FAIL reaction_tap")
		else:
			print("OK   reaction_tap")
	else:
		b.reaction_button.pressed.emit()
	await _check("reaction_picker")
	if test_tap:
		b._reaction_last_send_ms = -1000000
		await _finger_tap(b._reaction_sticker_icons["sticker_wave"])
		if b.reaction_picker.visible or local_view["sticker"] != "sticker_wave":
			fails += 1
			problems["reaction_sticker_tap"] = ["the new sticker could not be selected"]
			print("FAIL reaction_sticker_tap")
		else:
			print("OK   reaction_sticker_tap")
		if local_view["image"].size != expected_image_size or not safe.encloses(_px(local_view["image"])):
			fails += 1
			problems["reaction_sticker_bounds"] = ["the enlarged sticker leaves the safe screen area"]
			print("FAIL reaction_sticker_bounds: ", _px(local_view["image"]), " safe=", safe)
		else:
			print("OK   reaction_sticker_bounds")
		await _check("reaction_sticker_large")
		b.net = fake
		b.ai_agent = null
		var missed: Array[String] = []
		for i in b._reaction_grid.get_child_count():
			var reaction_id: String = b._reaction_grid.get_child(i).get_meta("reaction_id")
			var previous_sent := fake.sent.size()
			b._reaction_last_send_ms = -1000000
			b.reaction_picker.show()
			b._place_reaction_picker()
			await process_frame
			await _finger_tap(b._reaction_grid.get_child(i))
			if fake.sent.size() != previous_sent + 1 or fake.sent.back().get("id") != reaction_id \
					or b.reaction_picker.visible:
				missed.append(reaction_id)
		if not missed.is_empty():
			fails += 1
			problems["reaction_all_buttons"] = missed
			print("FAIL reaction_all_buttons: ", missed)
		else:
			print("OK   reaction_all_buttons")
		b.net = null
		b.ai_agent = RefCounted.new()
		b._reaction_last_send_ms = -1000000
		b.reaction_picker.show()
		b._place_reaction_picker()
		await process_frame
		await _finger_tap(b._reaction_sticker_icons["sticker_wave"])
		if b.reaction_picker.visible or local_view["sticker"] != "sticker_wave":
			fails += 1
			problems["reaction_wave_tap"] = ["the waving sticker could not be selected"]
			print("FAIL reaction_wave_tap")
		else:
			print("OK   reaction_wave_tap")
		b.set_process(false)
		b._tick_reactions(0.2)
		await _check("reaction_wave")
		b.set_process(true)
		b._reaction_last_send_ms = -1000000
		b.reaction_picker.show()
		b._place_reaction_picker()
		await process_frame
		await _finger_tap(b._reaction_sticker_icons["sticker_scythe"])
		if b.reaction_picker.visible or local_view["sticker"] != "sticker_scythe":
			fails += 1
			problems["reaction_scythe_tap"] = ["the scythe could not be selected"]
			print("FAIL reaction_scythe_tap")
		else:
			print("OK   reaction_scythe_tap")
		b.set_process(false)
		b._tick_reactions(0.2)
		await _check("reaction_scythe_swing")
		b.set_process(true)
	b.reaction_picker.hide()
	for view: Dictionary in b._reaction_views.values():
		view["panel"].hide()
	b.net = previous_net
	b.ai_agent = previous_agent
	b.local_player = previous_player
	b.chat_button.visible = previous_chat_visible
	b._reaction_last_send_ms = previous_send_ms
	b._reaction_last_receive_ms = previous_receive_ms
	b._refresh_reaction_visibility()
	if not b.hero_ui["bottom"]["panel"].position.is_equal_approx(previous_panel_position):
		fails += 1
		problems["reaction_restore"] = ["the player's panel did not return to its original position"]
		print("FAIL reaction_restore")
	else:
		print("OK   reaction_restore")


func _bot_reactions() -> void:
	main.start_ai_game(["finn", "jake"])
	for i in 150:
		if main.board != null and main.board.ai_agent != null:
			break
		await _wait(0.1)
	if main.board == null or main.board.ai_agent == null:
		fails += 1
		print("FAIL bot_start: bot match did not start")
		return
	if not main.board.reaction_button.visible:
		fails += 1
		print("FAIL bot_start: reaction button is hidden")
		return
	print("OK   bot_start")
	await _reaction_checks(main.board)


func _reaction_settings_checks(board = null) -> void:
	var original: Array = main.Board.disabled_reactions()
	var cfg := ConfigFile.new()
	cfg.load(main.Board.REACTION_SETTINGS_PATH)
	var had_setting := cfg.has_section_key("reactions", "disabled")
	_settings_button("Реакции в бою").pressed.emit()
	await _wait(0.5)
	await _check("reaction_settings")
	var buttons := {}
	for b: Button in main.overlay.find_children("*", "Button", true, false):
		if b.is_visible_in_tree() and b.has_meta("reaction_id"):
			buttons[b.get_meta("reaction_id")] = b
	var errors: Array[String] = []
	for b: Button in buttons.values():
		var icon := b.get_node_or_null("StickerIcon") as TextureRect
		if icon != null and not Rect2(Vector2.ZERO, b.size).encloses(Rect2(icon.position, icon.size)):
			errors.append("sticker icon leaves button: " + str(b.get_meta("reaction_id")))
	for id in ["like", "sticker_scythe", "sticker_wave"]:
		if not buttons.has(id):
			errors.append("missing " + id)
			continue
		await _finger_tap(buttons[id])
		var current: Array = main.Board.disabled_reactions()
		if current.has(id) == original.has(id):
			errors.append("tap did not toggle " + id)
		if board != null:
			for b: Button in board._reaction_grid.get_children():
				if b.get_meta("reaction_id") == id and b.visible == current.has(id):
					errors.append("board did not update " + id)
		await _finger_tap(buttons[id])
		if main.Board.disabled_reactions().has(id) != original.has(id):
			errors.append("second tap did not restore " + id)
	if not errors.is_empty():
		fails += 1
		problems["reaction_settings_toggle"] = errors
		print("FAIL reaction_settings_toggle: ", errors)
		if main.Board.save_disabled_reactions(original) != OK:
			print("FAIL could not restore reaction settings")
		if board != null:
			board.refresh_reaction_settings()
	else:
		print("OK   reaction_settings_toggle")
	if not had_setting:
		var restore := ConfigFile.new()
		if restore.load(main.Board.REACTION_SETTINGS_PATH) != OK:
			fails += 1
			print("FAIL could not load reaction settings for restoration")
		else:
			restore.erase_section_key("reactions", "disabled")
			if restore.save(main.Board.REACTION_SETTINGS_PATH) != OK:
				fails += 1
				print("FAIL could not restore reaction settings")
	_settings_button("Назад").pressed.emit()
	await _wait(0.5)
	var returned := false
	for b: Button in main.overlay.find_children("*", "Button", true, false):
		if b.text == "Реакции в бою" and b.is_visible_in_tree() and b.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			returned = true
	if not returned:
		fails += 1
		print("FAIL reaction_settings_back")


## The tables of every mode, filled with cards through the sandbox.
func _tables() -> void:
	for it in [["one", ["magic_man", "jake"]], ["teams", ["finn", "jake", "bmo", "marceline"]], ["three", ["finn", "jake", "bmo"]]]:
		var name: String = it[0]
		main.show_title()
		await _wait(0.3)
		main.sandbox_start.start(it[1])
		await _wait(2.0)
		await _idle()
		var b = main.board
		var g = main.game
		var sb = b.sandbox
		await _check("sb_%s_panel" % name)
		b.sb_panel.visible = false
		var ids := ["cool_dog", "corn_lord", "big_foot", "archer_dan"]
		for p in g.players.size():
			for lane in 4:
				if (lane + p) % 4 != 3:
					await sb.add_card(p, ids[(lane + p) % ids.size()], "creature", lane)
			for i in 2:
				await sb.add_card(p, "cool_dog", "hand")
		await sb.add_card(0, "blood_fortress", "building", 1)
		await sb.add_card(0, "cerebral_bloodstorm", "hand")
		sb.damage(1, 0, 2)
		sb.boost(0, 1, 2, 1)
		var c0 = g.players[0].creatures[0]
		if c0 != null:
			sb.toggle_exhausted(c0.uid)
		b.sync()
		b._update_hud()
		await _wait(1.2)
		await _check("table_%s" % name)
		if phone:
			# The strip of the log stays above the hero panels (a hero's ability button takes a row).
			var lr: Rect2 = b.log_panel.get_global_rect()
			for key in b.hero_ui:
				var pr: Rect2 = b.hero_ui[key]["panel"].get_global_rect()
				if b.log_panel.visible and b.hero_ui[key]["panel"].visible and lr.grow(-1.0).intersects(pr):
					print("FAIL table_%s: the log %s covers the %s panel %s" % [name, lr, key, pr])
					fails += 1
		if phone and name != "one":
			# A tap by an opponent's piles brings their lanes close; a tap on the bare table goes back.
			for side in g.sides():
				if not b.is_bottom(side) and g.is_foe(b.viewer, side):
					ok_zoom(b._phone_seat_zoom(b.deck_pos(side)), "zoom to a seat")
					await _wait(0.6)
					await _check("zoom_%s" % name)
					b._zoom_home()
					await _wait(0.5)
					break
		# A choice of a creature on the table, with the skip.
		var req := {"kind": "creature", "player": b.viewer, "optional": true, "prompt": "Выбери существо соперника",
			"options": [{"p": 1, "lane": 0}, {"p": 1, "lane": 1}]}
		b._local_choice(req)
		await _wait(0.6)
		await _check("choice_%s" % name)
		b._resolve_choice(null)
		await _wait(0.5)
		var opt := {"kind": "option", "player": b.viewer, "optional": false, "prompt": "Что сделать?",
			"options": ["Взять карту", "Нанести 2 урона"]}
		b._local_choice(opt)
		await _wait(0.6)
		await _check("option_%s" % name)
		# Two buttons fit their list whole: no half cut button, no scroll bar.
		ok_zoom(b.picker_scroll.get_v_scroll_bar().max_value <= b.picker_scroll.size.y + 1.0,
			"option_%s: the buttons are cut by their list (%.0f of %.0f)" % [name, b.picker_scroll.size.y, b.picker_scroll.get_v_scroll_bar().max_value])
		b._resolve_choice("Взять карту")
		await _wait(0.5)
		if phone:
			# A real tap on the strip of the log opens it, another closes it.
			await _tap_at(_px(b.log_panel).get_center())
			await _wait(0.4)
			ok_zoom(b._log_big, "a tap opens the log")
			ok_zoom(b.log_box.is_visible_in_tree() and b.log_box.get_parsed_text().strip_edges() != "" \
				and _px(b.log_box).size.y > 200.0, "the open log shows its lines (%s)" % _px(b.log_box))
			await _check("log_%s" % name)
			await _tap_at(_px(b.log_panel).get_center())
			await _wait(0.6)
			ok_zoom(not b._log_big, "a tap closes the log (under it: %s, log %s)" % [root.gui_get_hovered_control(), _px(b.log_panel)])
		main._end_game()
		await _wait(0.4)
	main.show_title()
	await _wait(0.4)
