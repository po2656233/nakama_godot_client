class_name ChessPiece
extends Sprite2D

## 模块：棋盘上的一个棋子（只负责外观）
##
## 棋子种类由场景里的 piece_kind 决定，红/黑贴图由 apply_color() 切换；
## 走法规则在 ChessRules 里，这个脚本不参与规则判断。

## 棋子种类（ChessTypes.Kind）
@export var piece_kind: int = ChessTypes.Kind.NONE
## 红方贴图
@export var red: Texture2D = null
## 黑方贴图
@export var black: Texture2D = null

## 当前归属方，-1 表示未设置
var piece_color: int = -1

func _ready() -> void:
	scale = Vector2(1.5, 1.5)

## 按红/黑切换贴图。
func apply_color(color: int) -> void:
	piece_color = color
	texture = red if color == ChessTypes.RED else black

## 从棋盘编码（color * 10 + kind）同步外观。
func apply_piece(piece: int) -> void:
	piece_kind = ChessTypes.kind_of(piece)
	apply_color(ChessTypes.color_of(piece))