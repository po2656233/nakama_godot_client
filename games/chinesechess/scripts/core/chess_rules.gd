class_name ChessRules
extends RefCounted

## 模块：中国象棋规则内核（纯函数，不依赖任何节点）
##
## 所有函数都只读写 board[x][y]（int 编码，见 ChessTypes），便于单测与复用。
## 分层：
##   is_pseudo_legal  —— 只看棋子走法几何与阻挡（不含“不可送将”）
##   is_legal         —— 伪合法 + 走完后自己不被将军、将帅不照面
##   is_in_check / kings_facing / has_any_legal_move —— 供状态判定使用

## 空格棋盘（board[x][y] = 0）。
static func empty_board() -> Array:
	var board: Array = []
	for x in ChessTypes.BOARD_WIDTH:
		var column: Array = []
		column.resize(ChessTypes.BOARD_HEIGHT)
		column.fill(0)
		board.append(column)
	return board

## 初始局面：黑方在上（y=0..4），红方在下（y=7..9）。
static func initial_board() -> Array:
	var board: Array = empty_board()

	var back_rank := [
		ChessTypes.Kind.ROOK, ChessTypes.Kind.HORSE, ChessTypes.Kind.ELEPHANT,
		ChessTypes.Kind.ADVISOR, ChessTypes.Kind.KING, ChessTypes.Kind.ADVISOR,
		ChessTypes.Kind.ELEPHANT, ChessTypes.Kind.HORSE, ChessTypes.Kind.ROOK,
	]
	for x in back_rank.size():
		_place(board, Vector2i(x, 0), ChessTypes.BLACK, back_rank[x])
		_place(board, Vector2i(x, 9), ChessTypes.RED, back_rank[x])

	for x in [1, 7]:
		_place(board, Vector2i(x, 2), ChessTypes.BLACK, ChessTypes.Kind.CANNON)
		_place(board, Vector2i(x, 7), ChessTypes.RED, ChessTypes.Kind.CANNON)

	for x in [0, 2, 4, 6, 8]:
		_place(board, Vector2i(x, 3), ChessTypes.BLACK, ChessTypes.Kind.PAWN)
		_place(board, Vector2i(x, 6), ChessTypes.RED, ChessTypes.Kind.PAWN)

	return board

static func _place(board: Array, cell: Vector2i, color: int, kind: int) -> void:
	board[cell.x][cell.y] = ChessTypes.make_piece(color, kind)

static func piece_at(board: Array, cell: Vector2i) -> int:
	if not ChessTypes.in_bounds(cell):
		return 0
	return int(board[cell.x][cell.y])

## 只判断走法本身是否成立（不检查走完后是否被将军）。
static func is_pseudo_legal(board: Array, from: Vector2i, to: Vector2i) -> bool:
	if not ChessTypes.in_bounds(from) or not ChessTypes.in_bounds(to):
		return false
	if from == to:
		return false
	var piece := piece_at(board, from)
	if piece == 0:
		return false
	var color := ChessTypes.color_of(piece)
	var target := piece_at(board, to)
	if target != 0 and ChessTypes.color_of(target) == color:
		return false   # 不能吃自己的棋子

	match ChessTypes.kind_of(piece):
		ChessTypes.Kind.ROOK:
			return _is_straight_clear(board, from, to)
		ChessTypes.Kind.HORSE:
			return _has_horse_leg(board, from, to)
		ChessTypes.Kind.CANNON:
			return _is_cannon_path_ok(board, from, to, target)
		ChessTypes.Kind.ADVISOR:
			return _is_advisor_move(color, from, to)
		ChessTypes.Kind.ELEPHANT:
			return _is_elephant_move(board, color, from, to)
		ChessTypes.Kind.PAWN:
			return _is_pawn_move(color, from, to)
		ChessTypes.Kind.KING:
			return _is_king_move(color, from, to)
	return false

## 完整合法性：走完后己方不被将军，且将帅不照面。
static func is_legal(board: Array, from: Vector2i, to: Vector2i) -> bool:
	if not is_pseudo_legal(board, from, to):
		return false
	var color := ChessTypes.color_of(piece_at(board, from))
	var captured := apply(board, from, to)
	var ok := not is_in_check(board, color) and not kings_facing(board)
	revert(board, from, to, captured)
	return ok

## from 上棋子的全部合法落点（已过滤送将/照面），用于本地高亮与服务端提示兜底。
static func legal_moves(board: Array, from: Vector2i) -> Array:
	var result: Array = []
	if piece_at(board, from) == 0:
		return result
	for x in ChessTypes.BOARD_WIDTH:
		for y in ChessTypes.BOARD_HEIGHT:
			var to := Vector2i(x, y)
			if to == from:
				continue
			if is_legal(board, from, to):
				result.append(to)
	return result

## 走子：返回被吃掉的棋子（0 表示空格）。
static func apply(board: Array, from: Vector2i, to: Vector2i) -> int:
	var captured := int(board[to.x][to.y])
	board[to.x][to.y] = board[from.x][from.y]
	board[from.x][from.y] = 0
	return captured

## 悔子：把棋子放回并恢复被吃棋子。
static func revert(board: Array, from: Vector2i, to: Vector2i, captured: int) -> void:
	board[from.x][from.y] = board[to.x][to.y]
	board[to.x][to.y] = captured

## 找到某方将/帅；找不到返回 (-1, -1)。
static func find_king(board: Array, color: int) -> Vector2i:
	for x in ChessTypes.BOARD_WIDTH:
		for y in ChessTypes.BOARD_HEIGHT:
			var piece := int(board[x][y])
			if ChessTypes.kind_of(piece) == ChessTypes.Kind.KING and ChessTypes.color_of(piece) == color:
				return Vector2i(x, y)
	return Vector2i(-1, -1)

## 某方是否正被将军。
static func is_in_check(board: Array, color: int) -> bool:
	var king := find_king(board, color)
	if king.x < 0:
		return true   # 将已不在盘上，视为被将死
	var attacker := ChessTypes.opposite(color)
	for x in ChessTypes.BOARD_WIDTH:
		for y in ChessTypes.BOARD_HEIGHT:
			var piece := int(board[x][y])
			if piece == 0 or ChessTypes.color_of(piece) != attacker:
				continue
			if is_pseudo_legal(board, Vector2i(x, y), king):
				return true
	return false

## 将帅是否在同一列且中间无子（照面）。
static func kings_facing(board: Array) -> bool:
	var red_king := find_king(board, ChessTypes.RED)
	var black_king := find_king(board, ChessTypes.BLACK)
	if red_king.x < 0 or black_king.x < 0:
		return false
	if red_king.x != black_king.x:
		return false
	var start_y: int = mini(red_king.y, black_king.y) + 1
	var end_y: int = maxi(red_king.y, black_king.y)
	for y in range(start_y, end_y):
		if int(board[red_king.x][y]) != 0:
			return false
	return true

## 该方是否还有任何合法走法。
static func has_any_legal_move(board: Array, color: int) -> bool:
	for x in ChessTypes.BOARD_WIDTH:
		for y in ChessTypes.BOARD_HEIGHT:
			var piece := int(board[x][y])
			if piece == 0 or ChessTypes.color_of(piece) != color:
				continue
			var from := Vector2i(x, y)
			for tx in ChessTypes.BOARD_WIDTH:
				for ty in ChessTypes.BOARD_HEIGHT:
					var to := Vector2i(tx, ty)
					if from == to:
						continue
					if is_legal(board, from, to):
						return true
	return false

static func is_checkmate(board: Array, color: int) -> bool:
	return is_in_check(board, color) and not has_any_legal_move(board, color)

static func is_stalemate(board: Array, color: int) -> bool:
	return not is_in_check(board, color) and not has_any_legal_move(board, color)

# ---------------------------------------------------------------------
# 各棋子的几何判断
# ---------------------------------------------------------------------

## 车：同行或同列且中间无子。
static func _is_straight_clear(board: Array, from: Vector2i, to: Vector2i) -> bool:
	if from.x != to.x and from.y != to.y:
		return false
	return _count_between(board, from, to) == 0

## 炮：同行同列；不吃子时中间无子，吃子时中间恰好一个炮架。
static func _is_cannon_path_ok(board: Array, from: Vector2i, to: Vector2i, target: int) -> bool:
	if from.x != to.x and from.y != to.y:
		return false
	var blockers := _count_between(board, from, to)
	if target == 0:
		return blockers == 0
	return blockers == 1

## 马：走“日”，且马腿位置必须为空。
static func _has_horse_leg(board: Array, from: Vector2i, to: Vector2i) -> bool:
	var dx := to.x - from.x
	var dy := to.y - from.y
	if absi(dx) == 2 and absi(dy) == 1:
		return piece_at(board, Vector2i(from.x + dx / 2, from.y)) == 0
	if absi(dx) == 1 and absi(dy) == 2:
		return piece_at(board, Vector2i(from.x, from.y + dy / 2)) == 0
	return false

## 士：九宫格内斜走一步。
static func _is_advisor_move(color: int, from: Vector2i, to: Vector2i) -> bool:
	if not ChessTypes.in_palace(color, to):
		return false
	return absi(to.x - from.x) == 1 and absi(to.y - from.y) == 1

## 象：走“田”，象眼必须为空，且不能过河。
static func _is_elephant_move(board: Array, color: int, from: Vector2i, to: Vector2i) -> bool:
	if absi(to.x - from.x) != 2 or absi(to.y - from.y) != 2:
		return false
	if ChessTypes.crossed_river(color, to.y):
		return false
	var eye := Vector2i((from.x + to.x) / 2, (from.y + to.y) / 2)
	return piece_at(board, eye) == 0

## 兵/卒：只能向前；过河后可左右横走，永不后退。
static func _is_pawn_move(color: int, from: Vector2i, to: Vector2i) -> bool:
	var dx := to.x - from.x
	var dy := to.y - from.y
	var forward := ChessTypes.forward_step(color)
	if dx == 0 and dy == forward:
		return true
	if ChessTypes.crossed_river(color, from.y) and dy == 0 and absi(dx) == 1:
		return true
	return false

## 将/帅：九宫内横竖一步（“将帅照面”由 kings_facing 单独约束）。
static func _is_king_move(color: int, from: Vector2i, to: Vector2i) -> bool:
	if not ChessTypes.in_palace(color, to):
		return false
	return absi(to.x - from.x) + absi(to.y - from.y) == 1

## 统计 from 与 to 之间（不含两端）的棋子数量。
static func _count_between(board: Array, from: Vector2i, to: Vector2i) -> int:
	var count := 0
	if from.x == to.x:
		var step := 1 if to.y > from.y else -1
		var y := from.y + step
		while y != to.y:
			if int(board[from.x][y]) != 0:
				count += 1
			y += step
		return count
	var step_x := 1 if to.x > from.x else -1
	var x := from.x + step_x
	while x != to.x:
		if int(board[x][from.y]) != 0:
			count += 1
		x += step_x
	return count