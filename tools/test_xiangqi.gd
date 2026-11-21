extends SceneTree

## 中国象棋验收测试（真实链路，不是“节点存在”检查）
##
## 覆盖：
##   1. 规则内核：各棋子走法、马腿/象眼/炮架、将帅照面、绝杀/困毙
##   2. 状态机：选子、走子、回合切换、悔棋、吃子恢复
##   3. 棋盘视图：己方棋子始终在下方（红/黑两种视角的翻转）
##   4. 场景集成：entry.tscn 实例化后可点击走子、认输结算
##
## 用法：godot --headless --path . --script res://tools/test_xiangqi.gd

const ENTRY_SCENE := "res://games/chinesechess/entry.tscn"
const RULES := preload("res://games/chinesechess/scripts/core/chess_rules.gd")
const TYPES := preload("res://games/chinesechess/scripts/core/chess_types.gd")
const STATE := preload("res://games/chinesechess/scripts/core/chess_game_state.gd")

var _passed := 0
var _failed := 0
var _done := false

func _init() -> void:
	_run.call_deferred()
	_guard.call_deferred()

func _run() -> void:
	await process_frame
	await process_frame
	_test_rules()
	_test_state()
	_test_view_orientation()
	await _test_scene()
	_finish()

# ---------------------------------------------------------------------
# 1. 规则内核
# ---------------------------------------------------------------------

func _test_rules() -> void:
	var board := RULES.initial_board()
	_check(_count_pieces(board) == 32, "初始局面 32 枚棋子（实际 %d）" % _count_pieces(board))

	# 红兵（4,6）前进一步合法，后退非法
	_check(RULES.is_pseudo_legal(board, Vector2i(4, 6), Vector2i(4, 5)), "兵可以向前一步")
	_check(not RULES.is_pseudo_legal(board, Vector2i(4, 6), Vector2i(4, 7)), "兵不能后退")
	_check(not RULES.is_pseudo_legal(board, Vector2i(4, 6), Vector2i(5, 6)), "兵过河前不能横走")

	# 红兵过河后可横走
	var crossed := RULES.initial_board()
	crossed[4][4] = TYPES.make_piece(TYPES.RED, TYPES.Kind.PAWN)
	crossed[4][6] = 0
	_check(RULES.is_pseudo_legal(crossed, Vector2i(4, 4), Vector2i(5, 4)), "兵过河后可以横走")
	_check(not RULES.is_pseudo_legal(crossed, Vector2i(4, 4), Vector2i(4, 5)), "兵过河后仍不能后退")

	# 马腿：在 (1,1) 放一个子挡住马腿，则 (1,0)->(2,2) 不成立
	_check(RULES.is_pseudo_legal(board, Vector2i(1, 0), Vector2i(2, 2)), "马腿空出时可以走日")
	var horse_blocked := RULES.initial_board()
	horse_blocked[1][1] = TYPES.make_piece(TYPES.RED, TYPES.Kind.PAWN)
	_check(not RULES.is_pseudo_legal(horse_blocked, Vector2i(1, 0), Vector2i(2, 2)), "马腿被挡时不能走")

	# 象眼：初始 (2,0)->(4,2) 合法；堵住象眼后非法
	_check(RULES.is_pseudo_legal(board, Vector2i(2, 0), Vector2i(4, 2)), "象走田合法")
	var blocked := RULES.initial_board()
	blocked[3][1] = TYPES.make_piece(TYPES.RED, TYPES.Kind.PAWN)
	_check(not RULES.is_pseudo_legal(blocked, Vector2i(2, 0), Vector2i(4, 2)), "象眼被堵后不能走")
	_check(not RULES.is_pseudo_legal(board, Vector2i(2, 0), Vector2i(4, 4)), "象不能过河")

	# 炮：无炮架不能吃，隔一子可以吃
	var cannon_board := _empty_board()
	cannon_board[4][0] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.KING)
	cannon_board[4][9] = TYPES.make_piece(TYPES.RED, TYPES.Kind.KING)
	cannon_board[0][7] = TYPES.make_piece(TYPES.RED, TYPES.Kind.CANNON)
	cannon_board[0][0] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.ROOK)
	_check(not RULES.is_pseudo_legal(cannon_board, Vector2i(0, 7), Vector2i(0, 0)), "炮无炮架不能吃子")
	cannon_board[0][4] = TYPES.make_piece(TYPES.RED, TYPES.Kind.PAWN)
	_check(RULES.is_pseudo_legal(cannon_board, Vector2i(0, 7), Vector2i(0, 0)), "炮隔一子可以吃")

	# 车：直线中间不能有子
	_check(RULES.is_pseudo_legal(board, Vector2i(0, 0), Vector2i(0, 2)), "车走直线无阻挡合法")
	var rook_blocked := RULES.initial_board()
	rook_blocked[0][1] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.PAWN)
	_check(not RULES.is_pseudo_legal(rook_blocked, Vector2i(0, 0), Vector2i(0, 2)), "车前方有子不能走")

	# 士：九宫斜走，不能出宫
	var advisor_board := RULES.initial_board()
	advisor_board[4][1] = 0
	_check(RULES.is_pseudo_legal(advisor_board, Vector2i(3, 0), Vector2i(4, 1)), "士在九宫内斜走合法")
	_check(not RULES.is_pseudo_legal(advisor_board, Vector2i(5, 0), Vector2i(6, 1)), "士不能走出九宫")

	# 将帅照面：清空中间后同列即照面
	var facing := RULES.initial_board()
	for y in range(1, 9):
		facing[4][y] = 0
	_check(RULES.kings_facing(facing), "同列无子时判定将帅照面")

	# 不许送将：红帅移到黑车控制的列
	var check_board := _empty_board()
	check_board[4][9] = TYPES.make_piece(TYPES.RED, TYPES.Kind.KING)
	check_board[4][0] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.KING)
	check_board[3][0] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.ROOK)
	_check(not RULES.is_legal(check_board, Vector2i(4, 9), Vector2i(3, 9)), "不能走到被将军的位置")

	# 绝杀：黑方仅剩将，红车封锁
	var mate := _empty_board()
	mate[4][0] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.KING)
	mate[4][9] = TYPES.make_piece(TYPES.RED, TYPES.Kind.KING)
	mate[3][7] = TYPES.make_piece(TYPES.RED, TYPES.Kind.ROOK)
	mate[0][0] = TYPES.make_piece(TYPES.RED, TYPES.Kind.ROOK)
	_check(RULES.is_checkmate(mate, TYPES.BLACK) or RULES.is_stalemate(mate, TYPES.BLACK),
		"黑方无路可走时判定绝杀/困毙")

func _test_state() -> void:
	var state = STATE.new()
	_check(state.turn == TYPES.RED, "开局红先")
	_check(state.select(Vector2i(0, 6)), "可以选中己方棋子")
	_check(not state.select(Vector2i(0, 3)), "不能选中对方棋子")

	var result: Dictionary = state.try_move(Vector2i(0, 6), Vector2i(0, 7))
	_check(not bool(result["ok"]), "非法走子被拒绝")

	result = state.try_move(Vector2i(0, 6), Vector2i(0, 5))
	_check(bool(result["ok"]), "合法走子成功")
	_check(state.turn == TYPES.BLACK, "走子后换对方")
	_check(state.piece_at(Vector2i(0, 5)) != 0 and state.piece_at(Vector2i(0, 6)) == 0, "棋盘数据已更新")
	_check(state.history.size() == 1, "历史记录 1 步")

	# 悔棋
	_check(state.undo(), "悔棋成功")
	_check(state.turn == TYPES.RED and state.piece_at(Vector2i(0, 6)) != 0, "悔棋恢复棋盘与回合")

	# 吃子 + 悔棋恢复被吃子
	var capture_state = STATE.new()
	capture_state.board = _empty_board()
	capture_state.board[4][0] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.KING)
	capture_state.board[4][9] = TYPES.make_piece(TYPES.RED, TYPES.Kind.KING)
	capture_state.board[0][9] = TYPES.make_piece(TYPES.RED, TYPES.Kind.ROOK)
	capture_state.board[0][0] = TYPES.make_piece(TYPES.BLACK, TYPES.Kind.ROOK)
	# 两将之间放一个子，避免“将帅照面”干扰吃子判定
	capture_state.board[4][5] = TYPES.make_piece(TYPES.RED, TYPES.Kind.PAWN)
	capture_state.turn = TYPES.RED
	var capture: Dictionary = capture_state.try_move(Vector2i(0, 9), Vector2i(0, 0))
	_check(bool(capture["ok"]) and int(capture["captured"]) != 0, "可以吃子")
	_check(capture_state.undo(), "吃子后可以悔棋")
	_check(capture_state.piece_at(Vector2i(0, 0)) == TYPES.make_piece(TYPES.BLACK, TYPES.Kind.ROOK),
		"悔棋恢复被吃棋子")

# ---------------------------------------------------------------------
# 2. 视图朝向
# ---------------------------------------------------------------------

func _test_view_orientation() -> void:
	var view = load("res://games/chinesechess/scripts/view/chess_board_view.gd").new()
	root.add_child(view)
	view.set_own_side(TYPES.RED)
	_check(not view.is_flipped(), "执红时不翻转")
	var red_home: Vector2 = view.cell_position(Vector2i(0, 9))
	_check(red_home.y > view.cell_position(Vector2i(0, 0)).y, "红方底线在下方")

	view.set_own_side(TYPES.BLACK)
	_check(view.is_flipped(), "执黑时翻转棋盘")
	var black_home: Vector2 = view.cell_position(Vector2i(0, 0))
	var red_home_flipped: Vector2 = view.cell_position(Vector2i(0, 9))
	_check(black_home.y > red_home_flipped.y, "翻转后黑方底线在下方")
	_check(view.cell_position(Vector2i(0, 0)) == Vector2(
		(TYPES.BOARD_WIDTH - 1) * TYPES.CELL_SIZE,
		(TYPES.BOARD_HEIGHT - 1) * TYPES.CELL_SIZE).round(), "翻转是 180° 映射（黑方底线到右下）")
	_check(view.cell_position(Vector2i(8, 9)) == Vector2.ZERO, "翻转后红方底线到左上")

	view.set_own_side(TYPES.RED)
	_check(not view.is_flipped(), "切回红方恢复不翻转")
	view.free()

# ---------------------------------------------------------------------
# 3. 场景集成
# ---------------------------------------------------------------------

func _test_scene() -> void:
	var packed := ResourceLoader.load(ENTRY_SCENE) as PackedScene
	_check(packed != null, "entry.tscn 可加载")
	if packed == null:
		return
	var game := packed.instantiate()
	root.add_child(game)
	await process_frame
	await process_frame
	game.on_game_start()
	# 测试里不播放音效：避免退出时 AudioServer 仍持有 MP3 播放对象
	for sound_name in ["luozi", "chi", "cuowu", "jiangjun"]:
		var player := game.get_node_or_null(sound_name) as AudioStreamPlayer
		if player != null:
			player.stream = null
	await process_frame

	var view = game.get("_view")
	var state = game.get("_state")
	_check(view != null and state != null, "控制器已构建视图与状态")
	_check(game.get("_hud") != null, "控制器已构建 HUD")

	# 热座模式下可以连续走双方
	_check(bool(game.get("_hotseat")), "离线默认热座模式")
	game._on_cell_pressed(Vector2i(0, 6))
	await process_frame
	_check(state.selected == Vector2i(0, 6), "点击选中棋子")
	game._on_cell_pressed(Vector2i(0, 5))
	await process_frame
	_check(state.piece_at(Vector2i(0, 5)) != 0, "点击目标格完成走子")
	_check(state.turn == TYPES.BLACK, "走子后轮到黑方")

	# 远端走子（黑方回一步）
	# 运行时 load：chess_net 依赖 GameHostBridge，而后者引用 Global 自动加载
	var net_script := load("res://games/chinesechess/scripts/net/chess_net.gd")
	game._handle_network(net_script.Op.MOVE, {"from": [0, 3], "to": [0, 4]})
	await process_frame
	_check(state.piece_at(Vector2i(0, 4)) != 0, "接收远端 MOVE 包并落子")
	_check(state.turn == TYPES.RED, "远端走子后回合交回红方")

	# 悔棋两步，回到开局
	game._on_undo_pressed()
	await process_frame
	_check(state.piece_at(Vector2i(0, 3)) != 0, "第一次悔棋撤销黑方走子")
	game._on_undo_pressed()
	await process_frame
	_check(state.piece_at(Vector2i(0, 6)) != 0 and state.turn == TYPES.RED, "第二次悔棋撤销红方走子")

	await _check_orientation(game, state, view)

	# 棋子外观与数据一致（红方棋子用红贴图）
	var red_king_cell: Vector2i = RULES.find_king(state.board, TYPES.RED)
	var red_king_node: ChessPiece = view.get("_pieces")[red_king_cell.x][red_king_cell.y]
	_check(red_king_node != null and red_king_node.piece_color == TYPES.RED, "红帅棋子外观为红色")

	# 认输结算
	game._on_surrender_pressed()
	await process_frame
	_check(state.is_over, "认输后对局结束")
	_check(game.get_node("over").visible, "结算层显示")

	game.on_game_destroy()
	_check(bool(game.is_destroyed()), "on_game_destroy 生效")
	game.queue_free()
	# 多等几帧，让 AudioServer 释放正在播放的音效
	for _i in range(3):
		await process_frame

# ---------------------------------------------------------------------
# 工具
# ---------------------------------------------------------------------

## 验证“己方棋子始终在下方”：分别以红/黑视角比较双方将帅的屏幕 y 坐标。
func _check_orientation(game, state, view) -> void:
	var red_king: Vector2i = RULES.find_king(state.board, TYPES.RED)
	var black_king: Vector2i = RULES.find_king(state.board, TYPES.BLACK)

	game.set("_local_color", TYPES.RED)
	game.set("_hotseat", false)
	game.call("_apply_orientation")
	await process_frame
	var red_view: Vector2 = view.cell_position(red_king)
	var black_view: Vector2 = view.cell_position(black_king)
	_check(red_view.y > black_view.y, "执红时红方棋子在下")

	# 直接查真实棋子节点，确认它们跟着翻转，而不只是坐标函数正确
	var red_node: ChessPiece = _find_king_node(game.get_node("b_chessposition"), TYPES.RED)
	var black_node: ChessPiece = _find_king_node(game.get_node("b_chessposition"), TYPES.BLACK)
	_check(red_node != null and black_node != null, "棋盘上有双方将帅节点")
	if red_node != null and black_node != null:
		_check(red_node.position.y > black_node.position.y, "执红时红帅节点在下")

		game.set("_local_color", TYPES.BLACK)
		game.call("_apply_orientation")
		await process_frame
		_check(black_node.position.y > red_node.position.y, "执黑时黑将节点在下（已翻转）")
		_check(black_node.position == view.cell_position(black_king), "翻转后棋子节点位置与坐标换算一致")

	game.set("_local_color", TYPES.RED)
	game.set("_hotseat", true)
	game.call("_apply_orientation")
	await process_frame
func _find_king_node(piece_layer: Node, color: int) -> ChessPiece:
	for child in piece_layer.get_children():
		if child is ChessPiece:
			var piece := child as ChessPiece
			if piece.piece_kind == TYPES.Kind.KING and piece.piece_color == color:
				return piece
	return null
func _empty_board() -> Array:
	var board: Array = []
	for x in TYPES.BOARD_WIDTH:
		var column: Array = []
		column.resize(TYPES.BOARD_HEIGHT)
		column.fill(0)
		board.append(column)
	return board

func _count_pieces(board: Array) -> int:
	var total := 0
	for x in board.size():
		for y in board[x].size():
			if int(board[x][y]) != 0:
				total += 1
	return total

func _check(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: ", label)

func _finish() -> void:
	if _done:
		return
	_done = true
	print("\n===== 中国象棋验收：通过 %d 项，失败 %d 项 =====" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)

func _guard() -> void:
	await create_timer(40.0).timeout
	if _done:
		return
	_done = true
	print("FAIL: 中国象棋验收超时（40s）")
	quit(1)