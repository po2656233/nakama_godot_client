class_name ChessTypes
extends RefCounted

## 模块：中国象棋的常量与棋子编码（纯数据，不依赖场景树）
##
## 棋盘坐标约定：
##   x: 0..8   从左到右
##   y: 0..9   从上到下（y=0 是黑方底线，y=9 是红方底线）
##   棋盘数据用 board[x][y] 存一个 int，0 表示空。
##
## 棋子编码：color * 10 + kind
##   黑方：1..7    红方：11..17
## 这样既能一眼看出归属，又不用额外字典。

const BOARD_WIDTH := 9
const BOARD_HEIGHT := 10
const CELL_SIZE := 58

const BLACK := 0
const RED := 1

## 和局标记（winner 使用）
const NO_WINNER := -1
const DRAW := 2

enum Kind {
	NONE,
	ROOK,      # 车
	KING,      # 将 / 帅
	HORSE,     # 马
	CANNON,    # 炮
	ADVISOR,   # 士 / 仕
	ELEPHANT,  # 象 / 相
	PAWN,      # 兵 / 卒
}

const KIND_NAMES := {
	Kind.NONE: "空",
	Kind.ROOK: "车",
	Kind.KING: "将/帅",
	Kind.HORSE: "马",
	Kind.CANNON: "炮",
	Kind.ADVISOR: "士",
	Kind.ELEPHANT: "象",
	Kind.PAWN: "兵/卒",
}

## 组装一个棋子编码。
static func make_piece(color: int, kind: int) -> int:
	return color * 10 + kind

## 取棋子归属方；空格返回 -1。
static func color_of(piece: int) -> int:
	if piece == 0:
		return -1
	return piece / 10

## 取棋子种类；空格返回 Kind.NONE。
static func kind_of(piece: int) -> int:
	return piece % 10

static func is_empty(piece: int) -> bool:
	return piece == 0

## 对方颜色。
static func opposite(color: int) -> int:
	return BLACK if color == RED else RED

## 落点在棋盘内。
static func in_bounds(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.x < BOARD_WIDTH and cell.y >= 0 and cell.y < BOARD_HEIGHT

## 是否在己方九宫内。
static func in_palace(color: int, cell: Vector2i) -> bool:
	if cell.x < 3 or cell.x > 5:
		return false
	if color == RED:
		return cell.y >= 7 and cell.y <= 9
	return cell.y >= 0 and cell.y <= 2

## 是否已过河（进入对方半场）。
static func crossed_river(color: int, y: int) -> bool:
	if color == RED:
		return y <= 4
	return y >= 5

## 该颜色棋子的前进方向（y 轴增量）。
static func forward_step(color: int) -> int:
	return -1 if color == RED else 1

static func kind_name(kind: int) -> String:
	return str(KIND_NAMES.get(kind, "未知"))

static func piece_name(piece: int) -> String:
	if piece == 0:
		return "空"
	return kind_name(kind_of(piece))

## 棋子的阵营称呼，用于提示文案。
static func color_name(color: int) -> String:
	if color == RED:
		return "红方"
	if color == BLACK:
		return "黑方"
	return "双方"

# ---------------------------------------------------------------------
# 网络协议映射（与服务端 protocol/game/chineseChess.proto 对齐）
#
# 服务端 ChineseChessPiece 枚举：
#   0 空；1..7 红方（帅 仕 相 马 车 炮 兵）；8..14 黑方（将 士 象 马 车 炮 卒）
# 本地编码是 color * 10 + kind，两者不能混用，统一在这里转换。
# ---------------------------------------------------------------------

## 服务端棋子编码 -> 本地编码（0 或非法值返回 0）。
static func from_proto_piece(proto: int) -> int:
	match proto:
		1:
			return make_piece(RED, Kind.KING)
		2:
			return make_piece(RED, Kind.ADVISOR)
		3:
			return make_piece(RED, Kind.ELEPHANT)
		4:
			return make_piece(RED, Kind.HORSE)
		5:
			return make_piece(RED, Kind.ROOK)
		6:
			return make_piece(RED, Kind.CANNON)
		7:
			return make_piece(RED, Kind.PAWN)
		8:
			return make_piece(BLACK, Kind.KING)
		9:
			return make_piece(BLACK, Kind.ADVISOR)
		10:
			return make_piece(BLACK, Kind.ELEPHANT)
		11:
			return make_piece(BLACK, Kind.HORSE)
		12:
			return make_piece(BLACK, Kind.ROOK)
		13:
			return make_piece(BLACK, Kind.CANNON)
		14:
			return make_piece(BLACK, Kind.PAWN)
	return 0

## 本地编码 -> 服务端棋子编码（0 或非法值返回 0）。
static func to_proto_piece(piece: int) -> int:
	if piece == 0:
		return 0
	var color := color_of(piece)
	var kind := kind_of(piece)
	if color < 0 or kind <= Kind.NONE:
		return 0
	return kind + (0 if color == RED else 7)

## 阵营 -> 协议字符串（"red" / "black"）。
static func color_tag(color: int) -> String:
	if color == RED:
		return "red"
	if color == BLACK:
		return "black"
	return ""

## 协议字符串 -> 阵营（无法识别返回 -1）。
static func color_from_tag(tag: Variant) -> int:
	var text := str(tag).to_lower()
	if text == "red":
		return RED
	if text == "black":
		return BLACK
	return -1