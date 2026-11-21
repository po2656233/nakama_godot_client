class_name ChessCell
extends Area2D

## 模块：棋盘上的一个交叉点（可点击）
##
## 只负责“我在棋盘的第几格”和“被点了”这两件事，
## 不关心棋盘怎么翻转、上面有没有棋子（由 ChessBoardView 处理）。

signal pressed(cell: ChessCell)

## 逻辑坐标（棋盘坐标系，不随翻转变化）
var cell := Vector2i.ZERO
## 该点所属半场：ChessTypes.BLACK / ChessTypes.RED，仅用于初始摆子
var side_color := ChessTypes.BLACK

func setup(p_cell: Vector2i, p_side_color: int) -> void:
	cell = p_cell
	side_color = p_side_color

func _input_event(_viewport: Node, event: InputEvent, _shape_idx: int) -> void:
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_LEFT:
			pressed.emit(self)