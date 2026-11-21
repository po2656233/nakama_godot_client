class_name ChessMarker
extends Sprite2D

## 模块：当前操作方的光标（闪烁方框）
##
## 只负责“显示在哪个点、用红框还是黑框”，位置由 ChessBoardView 计算。

@onready var _animation: AnimationPlayer = $movePlayer

## 红方光标贴图
@export var red: Texture2D = null
## 黑方光标贴图
@export var black: Texture2D = null

var _marker_color := -1

func _ready() -> void:
	if _animation != null:
		_animation.play("blink")

## 切换到指定颜色的光标。
func set_marker_color(color: int) -> void:
	if _marker_color == color:
		return
	_marker_color = color
	texture = red if color == ChessTypes.RED else black

## 移动到棋盘坐标对应的屏幕位置。
func show_at(pos: Vector2) -> void:
	position = pos
	visible = true

func hide_marker() -> void:
	visible = false