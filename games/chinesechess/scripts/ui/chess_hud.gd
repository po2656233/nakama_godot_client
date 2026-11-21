class_name ChessHud
extends CanvasLayer

## 模块：棋局 HUD（操作按钮、回合/倒计时、结算层、确认弹窗）
##
## 只发出按钮信号，具体行为由控制器决定；结算层沿用场景里的 over 节点。

signal surrender_pressed
signal draw_pressed
signal undo_pressed

const LAYER_INDEX := 5

var _status_label: Label = null
var _timer_label: Label = null
var _result_layer: CanvasLayer = null
var _result_label: Label = null
var _dialog: ConfirmationDialog = null
var _built := false

func _ready() -> void:
	layer = LAYER_INDEX
	_build()

## 绑定场景里的结算层（over CanvasLayer + 文本）。
func bind_result(result_layer: CanvasLayer, result_label: Label) -> void:
	_result_layer = result_layer
	_result_label = result_label
	if _result_layer != null:
		_result_layer.visible = false

func set_status_text(text: String) -> void:
	if _status_label != null:
		_status_label.text = text

func set_timer_text(text: String) -> void:
	if _timer_label != null:
		_timer_label.text = text

func show_result(text: String) -> void:
	if _result_label != null:
		_result_label.text = text
	if _result_layer != null:
		_result_layer.visible = true

func hide_result() -> void:
	if _result_layer != null:
		_result_layer.visible = false

## 弹一个“是/否”确认框，回调参数为是否同意。
func ask_confirm(text: String, callback: Callable) -> void:
	_close_dialog()
	_dialog = ConfirmationDialog.new()
	_dialog.title = "对局确认"
	_dialog.dialog_text = text
	add_child(_dialog)
	_dialog.confirmed.connect(func() -> void:
		_close_dialog()
		callback.call(true))
	_dialog.canceled.connect(func() -> void:
		_close_dialog()
		callback.call(false))
	_dialog.popup_centered()

func _close_dialog() -> void:
	if _dialog != null and is_instance_valid(_dialog):
		_dialog.queue_free()
	_dialog = null

# ---------------------------------------------------------------------
# 构建
# ---------------------------------------------------------------------

func _build() -> void:
	if _built:
		return
	_built = true

	var root_control := Control.new()
	root_control.name = "HudRoot"
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root_control)

	var panel := PanelContainer.new()
	panel.name = "HudPanel"
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.position = Vector2(16, 16)
	root_control.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	column.add_child(buttons)
	buttons.add_child(_make_button("认输", func() -> void: surrender_pressed.emit()))
	buttons.add_child(_make_button("求和", func() -> void: draw_pressed.emit()))
	buttons.add_child(_make_button("悔棋", func() -> void: undo_pressed.emit()))

	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	column.add_child(_status_label)

	_timer_label = Label.new()
	_timer_label.name = "TimerLabel"
	_timer_label.add_theme_font_size_override("font_size", 20)
	column.add_child(_timer_label)

func _make_button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(76, 34)
	button.pressed.connect(callback)
	return button