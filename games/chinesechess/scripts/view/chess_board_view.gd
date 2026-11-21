class_name ChessBoardView
extends Node

## 模块：棋盘的可视层（格子、棋子、光标、翻转）
##
## 职责边界：
##   - 逻辑坐标 <-> 屏幕坐标的唯一换算处（含“己方在下”的翻转）；
##   - 按棋盘数据增删/移动棋子节点；
##   - 把点击事件翻译成逻辑坐标抛给控制器。
## 不判断走法，也不管回合与网络。

signal cell_pressed(cell: Vector2i)

const CELL_SCENE := preload("res://games/chinesechess/scenes/board/cell.tscn")
const PIECE_SCENES := {
	ChessTypes.Kind.ROOK: preload("res://games/chinesechess/scenes/pieces/rook.tscn"),
	ChessTypes.Kind.KING: preload("res://games/chinesechess/scenes/pieces/king.tscn"),
	ChessTypes.Kind.HORSE: preload("res://games/chinesechess/scenes/pieces/horse.tscn"),
	ChessTypes.Kind.CANNON: preload("res://games/chinesechess/scenes/pieces/cannon.tscn"),
	ChessTypes.Kind.ADVISOR: preload("res://games/chinesechess/scenes/pieces/advisor.tscn"),
	ChessTypes.Kind.ELEPHANT: preload("res://games/chinesechess/scenes/pieces/elephant.tscn"),
	ChessTypes.Kind.PAWN: preload("res://games/chinesechess/scenes/pieces/pawn.tscn"),
}

const MOVE_TWEEN_TIME := 0.18

var _cell_layer: Node2D = null
var _piece_layer: Node2D = null
var _marker: ChessMarker = null

## [x][y] -> ChessCell
var _cells: Array = []
## [x][y] -> ChessPiece（空位为 null）
var _pieces: Array = []

var _flipped := false
var _selected := Vector2i(-1, -1)

## 绑定三个图层节点（格子层、棋子层、光标）。
func setup(cell_layer: Node2D, piece_layer: Node2D, marker: ChessMarker) -> void:
	_cell_layer = cell_layer
	_piece_layer = piece_layer
	_marker = marker

## 创建 9x10 的格子；重复调用会先清空。
func build() -> void:
	if _cell_layer == null:
		return
	_clear_children(_cell_layer)
	_cells.clear()
	for x in ChessTypes.BOARD_WIDTH:
		var column: Array = []
		for y in ChessTypes.BOARD_HEIGHT:
			var cell: ChessCell = CELL_SCENE.instantiate()
			_cell_layer.add_child(cell)
			cell.setup(Vector2i(x, y), _side_color_of(y))
			cell.position = cell_position(cell.cell)
			cell.pressed.connect(_on_cell_pressed)
			column.append(cell)
		_cells.append(column)
	_pieces = []
	for x in ChessTypes.BOARD_WIDTH:
		var column_pieces: Array = []
		for _y in ChessTypes.BOARD_HEIGHT:
			column_pieces.append(null)
		_pieces.append(column_pieces)
	hide_selection()

## 该行属于哪一方的半场：上半场归黑，下半场归红。
func _side_color_of(y: int) -> int:
	return ChessTypes.RED if y >= 5 else ChessTypes.BLACK

# ---------------------------------------------------------------------
# 坐标 / 翻转
# ---------------------------------------------------------------------

## 是否已翻转（true 时黑方在下）。
func is_flipped() -> bool:
	return _flipped

## 设置朝向：own_side 为本地玩家颜色，黑方时把棋盘转 180°。
func set_own_side(own_side: int) -> void:
	set_flipped(own_side == ChessTypes.BLACK)

func set_flipped(flipped: bool) -> void:
	if _flipped == flipped:
		return
	_flipped = flipped
	_apply_layout()

## 逻辑坐标 -> 屏幕坐标。翻转时 x、y 同时取反，保证己方始终在下方。
func cell_position(cell: Vector2i) -> Vector2:
	var view_x := cell.x
	var view_y := cell.y
	if _flipped:
		view_x = ChessTypes.BOARD_WIDTH - 1 - view_x
		view_y = ChessTypes.BOARD_HEIGHT - 1 - view_y
	return Vector2(view_x * ChessTypes.CELL_SIZE, view_y * ChessTypes.CELL_SIZE)

## 重新摆放所有格子和棋子（翻转后调用）。
func _apply_layout() -> void:
	for x in _cells.size():
		for y in (_cells[x] as Array).size():
			var cell: ChessCell = _cells[x][y]
			cell.position = cell_position(cell.cell)
	for x in _pieces.size():
		for y in (_pieces[x] as Array).size():
			var piece: ChessPiece = _pieces[x][y]
			if piece != null and is_instance_valid(piece):
				piece.position = cell_position(Vector2i(x, y))
	if _selected.x >= 0 and _marker != null:
		_marker.show_at(cell_position(_selected))

# ---------------------------------------------------------------------
# 棋子同步
# ---------------------------------------------------------------------

## 按棋盘数据重建棋子外观（用于初始化、悔棋、远端同步后的纠偏）。
## board[x][y] = 本地编码
func sync_pieces(board: Array) -> void:
	if _piece_layer == null:
		return
	for x in ChessTypes.BOARD_WIDTH:
		for y in ChessTypes.BOARD_HEIGHT:
			var piece_code := int(board[x][y])
			var node: ChessPiece = _pieces[x][y]
			if piece_code == 0:
				if node != null and is_instance_valid(node):
					node.queue_free()
				_pieces[x][y] = null
				continue
			if node == null or not is_instance_valid(node):
				node = _create_piece(piece_code)
				_piece_layer.add_child(node)
				_pieces[x][y] = node
			node.apply_piece(piece_code)
			node.position = cell_position(Vector2i(x, y))

## 服务端下发的全量同步：cells 为 [{"x":int,"y":int,"p":int}]（p 为 ChineseChessPiece 枚举）。
func apply_server_snapshot(cells: Array) -> void:
	if _piece_layer == null:
		return
	# 先清空
	for x in _pieces.size():
		for y in (_pieces[x] as Array).size():
			var node: ChessPiece = _pieces[x][y]
			if node != null and is_instance_valid(node):
				node.queue_free()
			_pieces[x][y] = null
	# 再重建
	for item in cells:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var x := int(item.get("x", -1))
		var y := int(item.get("y", -1))
		if x < 0 or x >= ChessTypes.BOARD_WIDTH or y < 0 or y >= ChessTypes.BOARD_HEIGHT:
			continue
		var proto_piece := int(item.get("p", 0))
		if proto_piece == 0:
			continue
		var local_piece := ChessTypes.from_proto_piece(proto_piece)
		var node: ChessPiece = _create_piece(local_piece)
		_piece_layer.add_child(node)
		_pieces[x][y] = node
		node.apply_piece(local_piece)
		node.position = cell_position(Vector2i(x, y))

## 走子动画：把棋子从 from 移到 to，并移除被吃掉的棋子。
func move_piece(from: Vector2i, to: Vector2i, animate: bool = true) -> void:
	var moving: ChessPiece = _pieces[from.x][from.y]
	if moving == null or not is_instance_valid(moving):
		return
	var captured: ChessPiece = _pieces[to.x][to.y]
	if captured != null and is_instance_valid(captured):
		captured.queue_free()
	_pieces[to.x][to.y] = moving
	_pieces[from.x][from.y] = null
	var target := cell_position(to)
	if animate and is_inside_tree():
		var tween := create_tween()
		tween.tween_property(moving, "position", target, MOVE_TWEEN_TIME) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	else:
		moving.position = target

func _create_piece(piece_code: int) -> ChessPiece:
	var kind := ChessTypes.kind_of(piece_code)
	var scene: PackedScene = PIECE_SCENES.get(kind, null)
	var node: ChessPiece = scene.instantiate() as ChessPiece
	node.apply_piece(piece_code)
	return node

# ---------------------------------------------------------------------
# 选中光标
# ---------------------------------------------------------------------

func show_selection(cell: Vector2i, color: int) -> void:
	_selected = cell
	if _marker == null:
		return
	_marker.set_marker_color(color)
	_marker.show_at(cell_position(cell))

func hide_selection() -> void:
	_selected = Vector2i(-1, -1)
	if _marker != null:
		_marker.hide_marker()

# ---------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------

func _on_cell_pressed(cell: ChessCell) -> void:
	cell_pressed.emit(cell.cell)

func _clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()