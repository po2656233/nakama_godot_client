class_name ChineseChessGame
extends GameBase2D

## 模块：中国象棋控制器（把规则、视图、网络、HUD 串起来）
##
## 只做“流程编排”：
##   点击 -> 规则判定（ChessGameState）-> 视图刷新（ChessBoardView）
##        -> 网络广播（ChessNet）-> HUD 提示（ChessHud）
## 具体逻辑分别在：
##   scripts/core/chess_rules.gd        走法规则
##   scripts/core/chess_game_state.gd   对局状态与胜负
##   scripts/view/chess_board_view.gd   棋盘显示与翻转
##   scripts/net/chess_net.gd           协议收发
##   scripts/ui/chess_hud.gd            按钮 / 倒计时 / 结算

const TURN_SECONDS := 60.0

@onready var _cell_layer: Node2D = $chessposition
@onready var _piece_layer: Node2D = $b_chessposition
@onready var _marker: ChessMarker = $b_chessposition/player_move
@onready var _over_layer: CanvasLayer = %over
@onready var _result_label: Label = $over/Label

@onready var _sfx_place: AudioStreamPlayer = $luozi
@onready var _sfx_capture: AudioStreamPlayer = $chi
@onready var _sfx_error: AudioStreamPlayer = $cuowu
@onready var _sfx_check: AudioStreamPlayer = $jiangjun

var _state := ChessGameState.new()
var _net := ChessNet.new()
var _view: ChessBoardView = null
var _hud: ChessHud = null

## 本地玩家颜色；-1 表示热座（同一台机器轮流下）
var _local_color := -1
var _hotseat := true
var _started := false
var _applying_remote := false
var _turn_time_left := TURN_SECONDS

# ---------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------

func _ready() -> void:
	_build_view()
	_build_hud()
	_apply_orientation()
	_refresh_board()
	_update_status_text()
	_kick_turn_timer()

func on_game_init(p_room_info: Dictionary, p_bridge: GameHostBridge) -> void:
	super.on_game_init(p_room_info, p_bridge)
	_net.attach(p_bridge)
	if p_bridge != null:
		p_bridge.connect_match_state(_on_match_state)
	_hotseat = p_bridge == null or not p_bridge.is_online()
	if _hotseat:
		_local_color = -1
	else:
		var option_color := int(p_room_info.get("my_color", ChessTypes.RED))
		_local_color = option_color if option_color == ChessTypes.BLACK else ChessTypes.RED
	if _view != null:
		_apply_orientation()

func on_game_start() -> void:
	_started = true
	_apply_orientation()
	_refresh_board()
	_kick_turn_timer()
	_update_status_text()

func on_network_packet(op_code: int, payload: Variant) -> void:
	_handle_network(op_code, payload)

func on_game_destroy() -> void:
	_started = false
	for player in [_sfx_place, _sfx_capture, _sfx_error, _sfx_check]:
		if player != null:
			player.stop()
			player.stream = null
	super.on_game_destroy()

func _process(delta: float) -> void:
	if not _started or _state.is_over:
		return
	_turn_time_left -= delta
	if _turn_time_left <= 0.0:
		_turn_time_left = TURN_SECONDS
		_toast("本回合超时")
	_update_timer_text()

# ---------------------------------------------------------------------
# 构建
# ---------------------------------------------------------------------

func _build_view() -> void:
	_view = ChessBoardView.new()
	_view.name = "BoardView"
	add_child(_view)
	_view.setup(_cell_layer, _piece_layer, _marker)
	_view.build()
	_view.cell_pressed.connect(_on_cell_pressed)

func _build_hud() -> void:
	_hud = ChessHud.new()
	_hud.name = "ChessHud"
	add_child(_hud)
	_hud.bind_result(_over_layer, _result_label)
	_hud.surrender_pressed.connect(_on_surrender_pressed)
	_hud.draw_pressed.connect(_on_draw_pressed)
	_hud.undo_pressed.connect(_on_undo_pressed)

## 己方棋子始终在下方：本地执黑时把棋盘翻 180°。
func _apply_orientation() -> void:
	if _view == null:
		return
	_view.set_own_side(_local_color if _local_color >= 0 else ChessTypes.RED)

func _refresh_board() -> void:
	if _view == null:
		return
	_view.sync_pieces(_state.board)
	_refresh_marker()

func _refresh_marker() -> void:
	if _view == null:
		return
	if _state.selected.x >= 0:
		_view.show_selection(_state.selected, _state.turn)
	elif not _state.last_move.is_empty():
		_view.show_selection(_state.last_move["to"], _state.turn)
	else:
		_view.hide_selection()

# ---------------------------------------------------------------------
# 本地操作
# ---------------------------------------------------------------------

func _on_cell_pressed(cell: Vector2i) -> void:
	if not _started or _state.is_over:
		return
	if not _can_control():
		_toast("等待对方走棋")
		_play_error()
		return

	var piece := _state.piece_at(cell)
	if _state.selected.x < 0:
		if piece != 0 and ChessTypes.color_of(piece) == _state.turn:
			_select(cell)
		else:
			_toast("请先选择己方棋子")
		return

	if cell == _state.selected:
		_state.clear_selection()
		_refresh_marker()
		return

	# 点自己另一个子 = 换选
	if piece != 0 and ChessTypes.color_of(piece) == _state.turn:
		_select(cell)
		return

	_try_move(_state.selected, cell)

func _select(cell: Vector2i) -> void:
	if not _state.select(cell):
		return
	_view.show_selection(cell, _state.turn)
	_net.send_select(cell)

func _try_move(from: Vector2i, to: Vector2i) -> void:
	var result := _state.try_move(from, to)
	if not bool(result["ok"]):
		_toast(str(result["reason"]))
		_play_error()
		return
	_after_move(from, to, int(result["captured"]), str(result["status"]), true)

## 走子后的统一收尾（本地与远端共用）。
func _after_move(from: Vector2i, to: Vector2i, captured: int, status: String, is_local: bool) -> void:
	_view.move_piece(from, to, true)
	_view.hide_selection()
	_play_move_sound(captured)
	if is_local and not _applying_remote:
		_net.send_move(from, to)
	if is_local:
		_turn_time_left = TURN_SECONDS
	_handle_status(status, is_local)
	_update_status_text()
	_refresh_marker_after_move(to)

func _refresh_marker_after_move(to: Vector2i) -> void:
	if _state.is_over:
		_view.hide_selection()
		return
	_view.show_selection(to, _state.turn)

func _handle_status(status: String, is_local: bool) -> void:
	match status:
		"check":
			_play(_sfx_check)
			_toast("将军！")
		"checkmate":
			_show_result(is_local)
		"stalemate":
			_show_result(is_local)
		_:
			pass

func _show_result(is_local: bool) -> void:
	if not _state.is_over:
		return
	_hud.show_result(_state.result_text())
	if is_local and _net.is_online():
		_net.send_game_end(_state.winner, _state.result_text())

func _play_move_sound(captured: int) -> void:
	_play(_sfx_capture if captured != 0 else _sfx_place)

func _play_error() -> void:
	_play(_sfx_error)

func _play(player: AudioStreamPlayer) -> void:
	if player != null:
		player.play()

func _can_control() -> bool:
	if _hotseat:
		return true
	return _local_color == _state.turn

# ---------------------------------------------------------------------
# HUD 动作
# ---------------------------------------------------------------------

func _on_surrender_pressed() -> void:
	if _state.is_over:
		return
	var loser := _local_color if _local_color >= 0 else _state.turn
	if _net.is_online():
		_net.send_surrender(loser)
	_finish_game(ChessTypes.opposite(loser), "%s认输" % ChessTypes.color_name(loser))

func _on_draw_pressed() -> void:
	if _state.is_over:
		return
	if _net.is_online():
		_net.send_draw()
		_toast("已发送求和请求")
		return
	_finish_game(ChessTypes.DRAW, "和棋")

func _on_undo_pressed() -> void:
	if _state.is_over:
		return
	if _net.is_online():
		_net.send_undo()
		_toast("已发送悔棋请求")
		return
	_perform_undo()

func _perform_undo() -> void:
	if not _state.undo():
		_toast("没有可悔的棋")
		return
	_refresh_board()
	_hud.hide_result()
	_kick_turn_timer()
	_update_status_text()

func _finish_game(winner: int, reason: String) -> void:
	if _state.is_over:
		return
	# 非红非黑（含 -1）一律按和棋处理，避免出现“双方获胜”这类文案
	var normalized := winner if winner == ChessTypes.RED or winner == ChessTypes.BLACK else ChessTypes.DRAW
	_state.end_game(normalized)
	_hud.show_result("%s（%s）" % [_state.result_text(), reason])
	_update_status_text()

# ---------------------------------------------------------------------
# 网络
# ---------------------------------------------------------------------

func _on_match_state(data: NakamaRTAPI.MatchData) -> void:
	if data == null:
		return
	# 优先当作 JSON 包解析（本项目自己发的格式）；
	# 老服务端仍可能推 protobuf 的 binary_data，这里再回退一次。
	var packet := _as_dictionary(data.data)
	if packet.has("from") or packet.has("color") or packet.has("winner"):
		on_network_packet(data.op_code, packet)
		return
	match data.op_code:
		ChessNet.Op.SELECT:
			var cell := ChessNet.decode_legacy_select(data.binary_data)
			if cell.x >= 0:
				on_network_packet(ChessNet.Op.SELECT, {"from": [cell.x, cell.y]})
		ChessNet.Op.MOVE:
			var cells := ChessNet.decode_legacy_move(data.binary_data)
			if not cells.is_empty():
				on_network_packet(ChessNet.Op.MOVE, {
					"from": [cells["from"].x, cells["from"].y],
					"to": [cells["to"].x, cells["to"].y],
				})
		_:
			on_network_packet(data.op_code, data.data)

func _handle_network(op_code: int, payload: Variant) -> void:
	match op_code:
		ChessNet.Op.MOVE:
			var packet := _as_dictionary(payload)
			var from := ChessNet.read_cell(packet, "from")
			var to := ChessNet.read_cell(packet, "to")
			if from.x >= 0 and to.x >= 0:
				_apply_remote_move(from, to)
		ChessNet.Op.SELECT:
			var select_packet := _as_dictionary(payload)
			var cell := ChessNet.read_cell(select_packet, "from")
			if cell.x >= 0 and not _state.is_over:
				_view.show_selection(cell, _state.turn)
		ChessNet.Op.SURRENDER:
			var packet2 := _as_dictionary(payload)
			var color := int(packet2.get("color", ChessTypes.opposite(_local_color)))
			_finish_game(ChessTypes.opposite(color), "%s认输" % ChessTypes.color_name(color))
		ChessNet.Op.DRAW:
			_hud.ask_confirm("对方请求和棋，是否同意？", _on_draw_answered)
		ChessNet.Op.DRAW_ACCEPT:
			_finish_game(ChessTypes.DRAW, "双方和棋")
		ChessNet.Op.DRAW_REJECT:
			_toast("对方拒绝和棋")
		ChessNet.Op.UNDO:
			_hud.ask_confirm("对方请求悔棋，是否同意？", _on_undo_answered)
		ChessNet.Op.UNDO_ACCEPT:
			_perform_undo()
			_toast("对方同意悔棋")
		ChessNet.Op.UNDO_REJECT:
			_toast("对方拒绝悔棋")
		ChessNet.Op.GAME_END:
			var end_packet := _as_dictionary(payload)
			_finish_game(int(end_packet.get("winner", ChessTypes.NO_WINNER)),
				str(end_packet.get("reason", "对局结束")))
		ChessNet.Op.GAME_START:
			_apply_game_start(payload)
		ChessNet.Op.TURN:
			_apply_turn_notice(payload)
		ChessNet.Op.CHECK:
			_apply_check_notice(payload)
		ChessNet.Op.SYNC:
			_apply_sync(payload)
		ChessNet.Op.PLAYER_JOIN:
			_toast("%s 加入对局" % str(payload.get("name", payload.get("userID", "玩家"))))
		ChessNet.Op.PLAYER_LEAVE:
			_toast("%s 离开对局" % str(payload.get("name", payload.get("userID", "玩家"))))
		ChessNet.Op.ERROR:
			var err := _as_dictionary(payload)
			_toast(str(err.get("message", "未知错误")))
		_:
			pass

func _apply_remote_move(from: Vector2i, to: Vector2i) -> void:
	if _state.is_over:
		return
	if not ChessRules.is_pseudo_legal(_state.board, from, to):
		push_warning("[xiangqi] 收到不合法的远端走子: %s -> %s" % [from, to])
		return
	_applying_remote = true
	var result := _state.try_move(from, to)
	_applying_remote = false
	if not bool(result["ok"]):
		push_warning("[xiangqi] 远端走子应用失败: %s" % result["reason"])
		return
	_after_move(from, to, int(result["captured"]), str(result["status"]), false)

func _on_draw_answered(accepted: bool) -> void:
	if accepted:
		_net.send_draw_accept()
		_finish_game(ChessTypes.DRAW, "双方和棋")
	else:
		_net.send_draw_reject()

func _on_undo_answered(accepted: bool) -> void:
	if accepted:
		_perform_undo()
		_net.send_undo_accept()
	else:
		_net.send_undo_reject()

## 服务端开局包：{"t":"start","redPlayer":id,"blackPlayer":id,"turn":"red",...}
func _apply_game_start(payload: Variant) -> void:
	var packet := _as_dictionary(payload)
	if packet.is_empty():
		return
	var red_player := str(packet.get("redPlayer", ""))
	if not red_player.is_empty() and _local_color >= 0:
		_local_color = ChessTypes.RED if _net.my_id() == red_player else ChessTypes.BLACK
		_hotseat = false
	var game_state: Variant = packet.get("gameState", null)
	if game_state is Dictionary:
		var current_turn := int((game_state as Dictionary).get("current_turn", ChessTypes.RED))
		if current_turn == ChessTypes.BLACK or current_turn == ChessTypes.RED:
			_state.turn = current_turn
	_apply_orientation()
	_refresh_marker()
	_update_status_text()
	if not _hotseat:
		_toast("我方执%s" % ChessTypes.color_name(_local_color))

## 回合切换通知：{"t":"turn","turn":"black","turnUserID":"...","prevTurn":"red",...}
func _apply_turn_notice(payload: Variant) -> void:
	var packet := _as_dictionary(payload)
	if packet.is_empty():
		return
	var turn_str := str(packet.get("turn", ""))
	var new_turn := ChessTypes.color_from_tag(turn_str)
	if new_turn == -1:
		return
	_state.turn = new_turn
	# 服务端还会发走子包 + 回合包，最后一步在走子包里处理了棋盘变化
	# 这里只需同步回合与 UI
	_kick_turn_timer()
	_update_status_text()
	_refresh_marker()

## 将军提示：{"t":"check","side":"black",...}
func _apply_check_notice(payload: Variant) -> void:
	var packet := _as_dictionary(payload)
	if packet.is_empty():
		return
	var side_str := str(packet.get("side", ""))
	var side := ChessTypes.color_from_tag(side_str)
	if side == -1:
		return
	_play(_sfx_check)
	_toast("%s被将军" % ChessTypes.color_name(side))

## 全量同步：重连 / 悔棋成功后整盘纠偏
## payload: {"t":"sync","board":[{"x":0,"y":0,"p":5},...],"turn":"red",...}
func _apply_sync(payload: Variant) -> void:
	var packet := _as_dictionary(payload)
	if packet.is_empty():
		return
	var cells: Array = packet.get("board", [])
	var turn_str := str(packet.get("turn", ""))
	var status := str(packet.get("status", "playing"))
	var last_move_dict: Dictionary = packet.get("lastMove", {})
	var from_cell := Vector2i(-1, -1)
	var to_cell := Vector2i(-1, -1)
	if last_move_dict is Dictionary:
		var from_dict: Dictionary = last_move_dict.get("from", {})
		var to_dict: Dictionary = last_move_dict.get("to", {})
		from_cell = ChessNet.parse_cell(from_dict)
		to_cell = ChessNet.parse_cell(to_dict)
	_state.apply_snapshot(cells, ChessTypes.color_from_tag(turn_str), status)
	if from_cell.x >= 0 and to_cell.x >= 0:
		_state.set_last_move(from_cell, to_cell)
	_apply_orientation()
	_refresh_board()
	_update_status_text()
	_kick_turn_timer()

func _as_dictionary(payload: Variant) -> Dictionary:
	if payload is Dictionary:
		return payload
	if payload is String and not str(payload).is_empty():
		var parsed: Variant = JSON.parse_string(str(payload))
		if parsed is Dictionary:
			return parsed
	return {}

# ---------------------------------------------------------------------
# HUD 文本 / 场景按钮
# ---------------------------------------------------------------------

func _update_status_text() -> void:
	if _hud == null:
		return
	if _state.is_over:
		_hud.set_status_text(_state.result_text())
	elif _state.status == "check":
		_hud.set_status_text("%s被将军" % ChessTypes.color_name(_state.turn))
	else:
		_hud.set_status_text("%s走棋" % ChessTypes.color_name(_state.turn))

func _update_timer_text() -> void:
	if _hud != null:
		_hud.set_timer_text("倒计时 %02d 秒" % int(maxf(0.0, _turn_time_left)))

func _kick_turn_timer() -> void:
	_turn_time_left = TURN_SECONDS
	_update_timer_text()

func _toast(text: String, speed: float = 100.0) -> void:
	if bridge != null:
		bridge.toast(text, speed)

# entry.tscn 里的场景按钮（保持方法名，避免改场景连线）
func _on_button_button_down() -> void:
	if not restart_game():
		get_tree().reload_current_scene()

func _on_reback_btn_pressed() -> void:
	if bridge != null:
		bridge.request_exit_game()
	else:
		await exit_game()