# 中国象棋（chinesechess）

双人实时对战的中国象棋，接入框架的 `GameBase2D` 生命周期契约。

## 目录

```text
chinesechess/
├── game_meta.tres              # 插件元数据（被 GameRegistry 扫描）
├── entry.tscn                  # 入口场景：棋盘图层 + 光标 + 音频 + 结算层
├── assets/                     # 棋子贴图、棋盘背景、音效、字体
├── scenes/
│   ├── board/cell.tscn         # 棋盘交叉点（可点击）
│   ├── board/marker.tscn       # 当前操作方闪烁光标
│   └── pieces/*.tscn           # 7 种棋子（共用 chess_piece.gd + piece_kind）
└── scripts/
    ├── chinese_chess_game.gd   # 控制器：生命周期 + 流程编排
    ├── core/                   # 纯逻辑，不依赖节点
    │   ├── chess_types.gd      # 常量、棋子编码、九宫/河界判断
    │   ├── chess_rules.gd      # 走法规则与胜负判定
    │   └── chess_game_state.gd # 选子、走子、回合、历史、悔棋
    ├── view/                   # 只负责显示
    │   ├── chess_cell.gd
    │   ├── chess_piece.gd
    │   ├── chess_marker.gd
    │   └── chess_board_view.gd # 坐标换算 / 翻转 / 棋子增删移动
    ├── net/chess_net.gd        # 协议码与收发（含旧 protobuf 兼容）
    └── ui/chess_hud.gd         # 按钮 / 倒计时 / 结算 / 确认弹窗
```

## 约定

- **坐标**：`board[x][y]`，`x=0..8` 左到右，`y=0..9` 上到下；红方底线在 `y=9`。
- **棋子编码**：`color * 10 + kind`（黑 1..7，红 11..17），`0` 表示空。
- **己方在下**：`ChessBoardView.set_own_side(local_color)` 在本地执黑时把棋盘翻转 180°
  （`x -> 8-x`、`y -> 9-y`）。棋子贴图不旋转，所以棋子上的字仍然正向可读。
- **规则与显示分离**：`core/` 里没有节点依赖，测试可以直接 `ChessGameState.new()` 下整局棋。
- **一条事件一条链路**：点击 → 状态机判定 → 视图刷新 → 网络广播 → HUD 提示；
  控制器里不写“边判断边改节点”的混合代码。

## 生命周期

| 钩子 | 职责 |
| --- | --- |
| `on_game_init(room_info, bridge)` | 绑定网络桥、决定本地执子颜色（热座为 -1） |
| `on_game_start()` | 应用朝向、刷新棋盘、启动回合倒计时 |
| `on_network_packet(op, payload)` | 远端走子 / 认输 / 求和 / 悔棋 |
| `on_game_destroy()` | 停音效、释放音频流 |

退出统一走 `bridge.request_exit_game()`，由 `SceneRouter` 决定回到房间列表还是游戏大厅。

## 验证

```powershell
$g = 'C:\Users\po265\Desktop\Godot_v4.7.2-stable_win64.exe'
& $g --headless --path . --script res://tools/test_xiangqi.gd
```

覆盖：走法规则（马腿 / 象眼 / 炮架 / 将帅照面 / 绝杀）、状态机与悔棋、
翻转朝向（含真实棋子节点坐标）、点击走子、远端走子、认输结算。