class_name ChessNet
extends RefCounted

## 模块：象棋的网络收发（把 bridge 的细节收在一处）
##
## 控制器只需要调用 send_move / send_surrender 等方法，
## 离线（单机/热座）时所有发送都会安全地变成空操作。

## 线格式包类型（t 字段），与服务端 messages.go / chineseChess.proto 完全对齐。
const WIRE_START := "start"
const WIRE_TURN := "turn"
const WIRE_MOVE := "move"
const WIRE_SELECT := "select"
const WIRE_CHECK := "check"
const WIRE_ERROR := "error"
const WIRE_SYNC := "sync"
const WIRE_END := "end"
const WIRE_READY := "ready"
const WIRE_BEGIN := "begin"
const WIRE_DRAW_REQUEST := "draw_request"
const WIRE_DRAW_ACCEPT := "draw_accept"
const WIRE_DRAW_REJECT := "draw_reject"
const WIRE_UNDO_REQUEST := "undo_request"
const WIRE_UNDO_ACCEPT := "undo_accept"
const WIRE_UNDO_REJECT := "undo_reject"
const WIRE_TIMEOUT_WARNING := "timeout_warning"
const WIRE_PLAYER_JOIN := "player_join"
const WIRE_PLAYER_LEAVE := "player_leave"

## 服务端操作码（constant/op_code.go 的 OpXiangqi*）
enum Op {
	GAME_START = 2000,
	SELECT,
	MOVE,
	GAME_END,
	SURRENDER,
	DRAW,
	DRAW_ACCEPT,
	DRAW_REJECT,
	UNDO,
	UNDO_ACCEPT,
	UNDO_REJECT,
	MOVE_ERROR,
	SELECT_ERROR,
	ERROR,
	TURN,
	CHECK,
	SYNC,
	SYNC_REQ,
	TIMEOUT,
	PLAYER_JOIN,
	PLAYER_LEAVE,
	RESTART,
}

## 旧版 protobuf 协议（保留兼容：服务端仍可能推 binary_data）
const LEGACY_PROTO := preload("res://gdprotobuf/chineseChess.gd")

var _bridge: GameHostBridge = null

## 绑定宿主桥；传 null 表示离线对局。
func attach(bridge: GameHostBridge) -> void:
	_bridge = bridge

func is_online() -> bool:
	return _bridge != null and _bridge.is_online()

func my_id() -> String:
	return _bridge.get_my_id() if _bridge != null else ""

## 发送任意协议包；离线时静默忽略。
func send(op_code: int, payload: Dictionary) -> void:
	if not is_online():
		return
	_bridge.send_match_data(op_code, payload)

func send_select(cell: Vector2i) -> void:
	send(Op.SELECT, {"t": "select", "from": _to_array(cell)})

func send_move(from: Vector2i, to: Vector2i) -> void:
	send(Op.MOVE, {"t": "move", "from": _to_array(from), "to": _to_array(to)})

func send_surrender(color: int) -> void:
	send(Op.SURRENDER, {"t": "surrender", "color": ChessTypes.color_tag(color)})

func send_draw() -> void:
	send(Op.DRAW, {"t": "draw_request"})

func send_draw_accept() -> void:
	send(Op.DRAW_ACCEPT, {"t": "draw_accept"})

func send_draw_reject() -> void:
	send(Op.DRAW_REJECT, {"t": "draw_reject"})

func send_undo() -> void:
	send(Op.UNDO, {"t": "undo_request"})

func send_undo_accept() -> void:
	send(Op.UNDO_ACCEPT, {"t": "undo_accept"})

func send_undo_reject() -> void:
	send(Op.UNDO_REJECT, {"t": "undo_reject"})

func send_game_end(winner: int, reason: String) -> void:
	send(Op.GAME_END, {"t": "end", "winner": winner, "reason": reason})

func send_sync_req() -> void:
	send(Op.SYNC_REQ, {"t": "sync"})

## 把包里的坐标字段解析成 Vector2i；非法返回 (-1, -1)。
static func read_cell(payload: Dictionary, key: String) -> Vector2i:
	return parse_cell(payload.get(key, null))

static func parse_cell(value: Variant) -> Vector2i:
	if value is Array and (value as Array).size() >= 2:
		var array_value := value as Array
		return Vector2i(int(array_value[0]), int(array_value[1]))
	if value is Dictionary:
		var dict := value as Dictionary
		if dict.has("x") and dict.has("y"):
			return Vector2i(int(dict["x"]), int(dict["y"]))
		if dict.has("row") and dict.has("col"):
			return Vector2i(int(dict["col"]), int(dict["row"]))
	if value is Vector2i:
		return value
	return Vector2i(-1, -1)

static func _to_array(cell: Vector2i) -> Array:
	return [cell.x, cell.y]

# ---------------------------------------------------------------------
# 旧版 protobuf 兼容解码
# ---------------------------------------------------------------------

## 解析旧版 Select 包，返回被选中的格子；失败返回 (-1, -1)。
static func decode_legacy_select(binary_data: PackedByteArray) -> Vector2i:
	if binary_data.is_empty():
		return Vector2i(-1, -1)
	var response = LEGACY_PROTO.ChineseChessSelectResp.new()
	response.from_bytes(binary_data)
	var cell = response.get_cell()
	if cell == null:
		return Vector2i(-1, -1)
	var pos = cell.get_pos()
	return Vector2i(int(pos.get_row()), int(pos.get_col()))

## 解析旧版 Move 包，返回 {from, to}；失败返回空字典。
static func decode_legacy_move(binary_data: PackedByteArray) -> Dictionary:
	if binary_data.is_empty():
		return {}
	var response = LEGACY_PROTO.ChineseChessMoveResp.new()
	response.from_bytes(binary_data)
	var cell = response.get_cell()
	var to_pos = response.get_toPos()
	if cell == null or to_pos == null:
		return {}
	var from_pos = cell.get_pos()
	return {
		"from": Vector2i(int(from_pos.get_row()), int(from_pos.get_col())),
		"to": Vector2i(int(to_pos.get_row()), int(to_pos.get_col())),
	}