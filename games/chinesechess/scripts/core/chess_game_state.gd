class_name ChessGameState
extends RefCounted

## 模块：一局棋的状态机（棋盘数据 + 选子 + 走子 + 悔棋 + 胜负）
##
## 只依赖 ChessRules / ChessTypes，不碰任何节点，方便单测与网络同步复用。
## 调用方（控制器）负责把结果画到界面、发到网络、播声音。

const REASON_EMPTY := "该位置没有棋子"
const REASON_NOT_YOUR_TURN := "还没轮到你走棋"
const REASON_ILLEGAL := "这个棋子不能这样走"
const REASON_KINGS_FACING := "将帅不能面对面"
const REASON_SELF_CHECK := "走完后己方会被将军"
const REASON_GAME_OVER := "对局已经结束"

## board[x][y] = 棋子编码（0 为空）
var board: Array = []
## 轮到哪一方走棋
var turn: int = ChessTypes.RED
## 当前选中的格子；(-1, -1) 表示未选中
var selected := Vector2i(-1, -1)
## 对局是否结束
var is_over := false
## 赢家：ChessTypes.RED / BLACK / DRAW / NO_WINNER
var winner: int = ChessTypes.NO_WINNER
## 最近一次走子后的状态："", "check", "checkmate", "stalemate"
var status := ""
## 走子历史，用于悔棋与网络补偿
var history: Array[Dictionary] = []

func _init() -> void:
	reset()

func reset() -> void:
	board = ChessRules.initial_board()
	turn = ChessTypes.RED
	selected = Vector2i(-1, -1)
	is_over = false
	winner = ChessTypes.NO_WINNER
	status = ""
	history.clear()

func piece_at(cell: Vector2i) -> int:
	return ChessRules.piece_at(board, cell)

## 选中己方棋子；成功返回 true。
func select(cell: Vector2i) -> bool:
	if is_over:
		return false
	var piece := piece_at(cell)
	if piece == 0:
		return false
	if ChessTypes.color_of(piece) != turn:
		return false
	selected = cell
	return true

func clear_selection() -> void:
	selected = Vector2i(-1, -1)

## 尝试走子。返回值：
##   ok(bool)      是否成功
##   reason(String) 失败原因（可直接提示给玩家）
##   captured(int) 被吃掉的棋子编码（0 表示没吃子）
##   status(String) 走完后的局面状态
func try_move(from: Vector2i, to: Vector2i) -> Dictionary:
	if is_over:
		return _fail(REASON_GAME_OVER)
	var piece := piece_at(from)
	if piece == 0:
		return _fail(REASON_EMPTY)
	if ChessTypes.color_of(piece) != turn:
		return _fail(REASON_NOT_YOUR_TURN)
	if not ChessRules.is_pseudo_legal(board, from, to):
		return _fail(REASON_ILLEGAL)

	var color := ChessTypes.color_of(piece)
	var captured := ChessRules.apply(board, from, to)
	if ChessRules.kings_facing(board):
		ChessRules.revert(board, from, to, captured)
		return _fail(REASON_KINGS_FACING)
	if ChessRules.is_in_check(board, color):
		ChessRules.revert(board, from, to, captured)
		return _fail(REASON_SELF_CHECK)

	history.append({
		"from": from,
		"to": to,
		"piece": piece,
		"captured": captured,
		"color": color,
	})
	selected = Vector2i(-1, -1)
	turn = ChessTypes.opposite(color)
	_refresh_status()
	return {
		"ok": true,
		"reason": "",
		"captured": captured,
		"status": status,
	}

## 悔棋一步；没有历史时返回 false。
func undo() -> bool:
	if history.is_empty():
		return false
	var record: Dictionary = history.pop_back()
	ChessRules.revert(board, record["from"], record["to"], int(record["captured"]))
	turn = int(record["color"])
	selected = Vector2i(-1, -1)
	is_over = false
	winner = ChessTypes.NO_WINNER
	status = ""
	return true

## 认输 / 和棋等外部结算入口。
func end_game(p_winner: int) -> void:
	is_over = true
	winner = p_winner
	status = ""

func _refresh_status() -> void:
	var opponent := turn
	if ChessRules.is_checkmate(board, opponent):
		is_over = true
		winner = ChessTypes.opposite(opponent)
		status = "checkmate"
	elif ChessRules.is_stalemate(board, opponent):
		# 象棋规则：困毙判负
		is_over = true
		winner = ChessTypes.opposite(opponent)
		status = "stalemate"
	elif ChessRules.is_in_check(board, opponent):
		status = "check"
	else:
		status = ""

func _fail(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason, "captured": 0, "status": status}

## 结算文案，供结算层直接显示。
func result_text() -> String:
	if not is_over:
		return ""
	if winner == ChessTypes.DRAW:
		return "和棋"
	var side := ChessTypes.color_name(winner)
	match status:
		"checkmate":
			return "%s获胜（将死）" % side
		"stalemate":
			return "%s获胜（困毙）" % side
		_:
			return "%s获胜" % side