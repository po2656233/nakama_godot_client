# 折纸屋客户端架构说明

> 本文描述重构后的代码分层、服务职责、子游戏插件契约与校验方式。
> 目标：**页面与子游戏解耦、路由与业务解耦、公共能力只保留一份、子游戏可整目录插拔**。

## 1. 目录拓扑

```text
res://
├── core/                        平台底层
│   ├── bootstrap/               Global / Util / Errors（autoload）+ global_config.cfg
│   ├── network/                 Online / OnlineLogin / OnlineChat / OnlineGame / OnlineMatch / MessageQueue
│   ├── scene/                   SceneMgr + 路由表 + 转场 + 叠加页
│   ├── navigation/              SceneRouter + NavigationContext（上下文感知回退）
│   ├── rtc/                     RtcSignaling / RtcMedia / RtcProtocol（音视频信令与采集）
│   ├── services/                SignalMgr / SettingsMgr / DataMgr / MailMgr
│   ├── window/                  无边框拖动、消息框
│   └── framework/               插件契约：GameMetadata / GameBase* / GameHostBridge /
│                                GameRegistry / GameLauncher / GameProtocol /
│                                GameContext / GameResult / GameDescriptor
├── shared/                      跨模块共享（无业务语义）
│   ├── ui/                      通用 UI（设置、排行榜、加载、弹窗、列表、返回按钮…）
│   │   ├── controls/ loading/ popup/ gridanimation/
│   ├── avatar/                  原生骨骼动画门面 NativeCharacterAvatar（DragonBones 平替）
│   ├── ui/rtc/                  通话面板 CallModal / 视频网格 RtcVideoGrid
│   ├── utils/                   无状态工具
│   └── styles/                  主题、样式、字体、Shader
├── lobby/                       大厅与社交（脚本与场景同目录）
│   ├── home/ chat/ club/ room/ match/ gamelist/ email/ approval/ announcement/
│   └── club/list/               俱乐部详情（与成员管理分目录）
├── app/                         应用外壳页：login/ register/
├── games/                       ★ 完全隔离的子游戏插件目录
│   ├── chinesechess/            game_meta.tres + entry.tscn + scripts/ + scenes/ + assets/
│   ├── tetris/  mahjong_matching/  fishgame/
│   └── template/                复制用模板（注册表扫描时跳过）
├── assets/                      共享美术/音频/字体（子游戏私有资源放在各自 games/<key>/assets 下）
├── addons/ gdprotobuf/          第三方与生成代码（默认不改）
├── docs/                        架构、接入指南、重构记录
└── tools/                       headless 校验与迁移工具
```

> 目录名 `app/` 存放登录/注册这类“应用外壳”页面，不属于大厅，也不算平台底层。

## 2. 启动与全局服务

`project.godot` 只注册 4 个 autoload：

| 顺序 | 名称 | 作用 |
| --- | --- | --- |
| 1 | `Nakama` | Nakama 官方插件入口 |
| 2 | `Global` | 服务注册表（懒加载 `Global.Xxx`） |
| 3 | `Util` | 异步调用、排序、时间、图片、可靠消息队列 |
| 4 | `Errors` | 错误中文化、网络错误识别 |

`Global` 已按阶段 3 拆解为三个小模块：`ServiceCatalog`（只读配置 + 内置兜底）、
`ServiceContainer`（懒加载/缓存/挂载）、`global.gd`（薄门面）。
启动时读取 `core/bootstrap/global_config.cfg`，第一次访问 `Global.Xxx` 时才实例化并挂到
`Global` 节点下；配置缺项用 `ServiceCatalog.DEFAULT_SERVICES` 补齐，且**不读取 `user://` 缓存**，
避免旧路径覆盖新配置。

### 服务一览

| 服务 | 文件 | 职责 |
| --- | --- | --- |
| `SignalMgr` | `core/services/signal_manager.gd` | 跨模块信号总线 |
| `SceneMgr` | `core/scene/scene_manager.gd` | 场景路由、切换/返回、转场、叠加页 |
| `SceneRouter` | `core/navigation/scene_router.gd` | 子游戏进入/退出、导航栈、按来源上下文回退 |
| `SettingsMgr` | `core/services/settings_manager.gd` | 设置面板与背景音乐 |
| `DataMgr` | `core/services/data_manager.gd` | 本地存档、聊天记录、好友/俱乐部缓存 |
| `MailMgr` | `core/services/mail_manager.gd` | 邮件列表（本地 mock） |
| `WindowDrag` | `core/window/drag.gd` | 无边框窗口拖动 / 全屏 |
| `WindowPopup` | `core/window/popup.gd` | 消息框、确认框、飘字 |
| `Online` | `core/network/Online.gd` | Client / Session / Socket / 心跳 / RPC |
| `OnlineLogin` | `core/network/OnlineLogin.gd` | 登录、注册、玩家资料 |
| `OnlineChat` | `core/network/OnlineChat.gd` | 频道、消息、好友、俱乐部 |
| `OnlineGame` | `core/network/OnlineGame.gd` | 游戏列表、房间 RPC、对局消息 |
| `OnlineMatch` | `core/network/OnlineMatch.gd` | 对局创建/加入/匹配、自定义 RPC |
| `GameRegistry` | `core/framework/game_registry.gd` | 插件发现与 key/别名索引 |
| `GameLauncher` | `core/framework/game_launcher.gd` | 插件启动、桥注入、退出/重开/结算 |
| `RtcSignaling` | `core/rtc/rtc_signaling.gd` | 通话状态机 + Nakama 信令（invite/accept/reject/hangup/offer/answer/ice） |
| `RtcMedia` | `core/rtc/rtc_media.gd` | 麦克风采集/回放、摄像头 CameraTexture |

`SceneMgr` 内部由三个小模块组成：`scene_registry.gd`（路由表）、`scene_transition.gd`（转场）、
`scene_overlay.gd`（叠加页）。

## 3. 分层与依赖方向

```
页面 / UI（lobby、app、shared/ui）
        │  只通过 Global.Xxx 调用框架服务
        ▼
全局服务层（SceneMgr / SettingsMgr / DataMgr / GameRegistry / GameLauncher）
        │
        ├── 子游戏插件（games/<key>，只通过 GameHostBridge / GameProtocol 访问框架）
        │
        ▼
网络层（Online / OnlineLogin / OnlineChat / OnlineGame / OnlineMatch）
        │
        ▼
Nakama 插件（addons/com.heroiclabs.nakama）+ 服务端
```

约束：

- UI 不直接操作 `NakamaClient`，统一走 `Global.Online*`；
- 跨模块事件走 `SignalMgr`，避免 UI 之间直接连线；
- 页面切换统一走 `SceneMgr`，不在业务里手动 `change_scene_to_file()`；
- 子游戏启动/退出/重开统一走 `GameLauncher`，游戏内只通过 `GameHostBridge` 回调；
- 本地持久化统一走 `DataMgr`，UI 不直接读写 `user://`。

## 4. 子游戏插件框架

```
games/<key>/game_meta.tres（GameMetadata 自描述）
      │  GameRegistry 扫描 res://games/* + user://games/*
      ▼
GameDescriptor（key/别名/入口/人数/联机/音视频能力）
      │
      ▼
SceneRouter.enter_game(game_id, room_info, NavigationContext)   ← UI 唯一入口
      │  （下载游戏的加载页用 enter_pending_game() 消费 pending 上下文）
      ▼
GameLauncher.start_game(key, options)
      ├─ 创建 GameHostBridge（唯一对外通道，写入 GameHostBridge.current）
      ├─ 实例化 entry.tscn
      ├─ 注入 on_game_init(room_info, bridge) / on_game_context(context)
      ├─ SceneMgr 切换场景 + 挂 __GameHUD（可配置）
      ├─ on_game_launched → on_game_start
      └─ 联机时通知服务端 LOADING_MAP_FINISH
退出：SceneRouter.exit_game()
      ├─ 调子游戏 on_game_destroy()（断信号/停 Timer/Tween，只一次）
      ├─ 通知服务端离开房间（leave_table，best-effort）
      ├─ GameLauncher.exit_game(result, navigate_back=false)（on_game_result/on_game_exit/LeaveMatch）
      └─ 按 NavigationContext.source 回退：
            GAME_LIST → gamelist；ROOM_LIST → roomlist；CLUB_ROOM_LIST → clubhome；CHAT_INVITE → home
           并广播 SignalMgr.GameReturnedSIG(source, gameId, roomId) 供页面刷新
重开：restart_game()（保留 match/room 上下文，先 on_game_destroy 旧实例）
结算：finish_game(result)
```

关键文件：

- `core/navigation/navigation_context.gd`：`NavigationContext`（来源枚举 + game_id/room_id/extra_data）；
- `core/navigation/scene_router.gd`：`SceneRouter`（进入/退出、导航栈、按来源回退、资源释放）；
- `core/framework/game_metadata.gd`：`GameMetadata`（game_id/display_name/icon/min_players/max_players/
  entry_scene/support_voice/support_video/online/别名/顺序/版本）；
- `core/framework/game_registry.gd`：扫描 `res://games/*/game_meta.tres` 与 `user://games/*`，建立索引；
- `core/framework/game_launcher.gd`：启动、上下文与桥注入、on_game_init/on_game_start、HUD、退出/重开/结算；
- `core/framework/game_host_bridge.gd`：`GameHostBridge`（唯一框架入口：UI/生命周期/网络/对局/
  send_match_data/request_exit_game/set_ready_status）；
- `core/framework/game_base.gd`、`game_base_2d.gd`、`game_base_control.gd`：
  生命周期契约 `on_game_init/on_game_start/on_network_packet/on_game_pause/on_game_resume/on_game_destroy`；
- `core/framework/game_protocol.gd`：`MatchState` / `MatchMode` / `PlayerStatus` / `GameStatus` 唯一来源；
- `games/template/`：复制用模板。

接入步骤见 [GAME_DEVELOPMENT.md](GAME_DEVELOPMENT.md)。

### 4.1 沙盒规则

`tools/validate_plugins.gd --strict-sandbox` 会强制以下约束：

1. `games/**/*.gd` 不得出现任何 `Global.` 访问（唯一入口是 `GameHostBridge.current`）；
2. 子游戏之间不得互相引用 `res://games/<other>/`；
3. 每个 `games/<key>/` 必须含 `game_meta.tres` + `entry.tscn`，`entry_scene` 指向本目录 `entry.tscn`；
4. `game_meta.game_id` == 目录名，且 game_id 全局唯一；
5. `entry.tscn` 必须可加载并实例化；
6. 场景根节点必须实现生命周期契约（`GameBase` / `GameBase2D` / `GameBaseControl`），
   并在 `on_game_destroy()` 中断信号、停 Timer/Tween；参考实现：`games/tetris/scripts/tetris_game.gd`。

### 4.2 原生骨骼动画（DragonBones 平替，阶段 2）

`addons/gddragonbones` 是 GDExtension，已替换为 Godot 原生 `Skeleton2D + Bone2D + AnimationPlayer`。

结构：`AvatarRoot -> Skeleton2D -> Bone2D... -> slot_<name>(Node2D) -> d<idx>(Sprite2D)`。

转换器 `tools/dragonbones_converter.gd` 的关键算法（v2，2026-11 修复）：

| 问题 | 处理 |
| --- | --- |
| 图集裁剪偏移 | `Sprite2D.offset = regionSize/2 - frameXY - pivot * frameSize`，支持 `pivot` |
| 插槽变换 | 独立 `slot_<name>` 层承载 slot transform，display 变换相对 slot |
| 绘制顺序 | 每个 slot 设 `z_as_relative=false`、`z_index=slot 序号`，不再按骨骼树递归顺序绘制 |
| 骨骼动画语义 | 帧值是相对 base pose 的增量：位移相加、旋转相加（度）、缩放相乘（对照原 gddragonbones 渲染验证） |
| 缓动 | `curve` 三次贝塞尔 / `tweenEasing` 烘焙为中间关键帧；无缓动段按 DragonBones 语义做 step |
| 插槽显隐/透明度 | `displayFrame.value` 缺省 0、`colorFrame.aM` 缺省 100（绝对语义） |
| 图集改名容错 | `imagePath` 与 png 不一致时回退同目录 `*_tex.png` |

```powershell
$g = 'C:\Users\po265\Desktop\Godot_v4.7.2-stable_win64.exe'
& $g --headless --path . --script res://tools/dragonbones_converter.gd -- `
    --ske=res://sprites/jiangbei/jiangbei_ske.json `
    --tex=res://sprites/jiangbei/jiangbei_tex.json `
    --out=res://sprites/jiangbei/jiangbei_avatar.tscn
```

验证工具（不是“节点存在”式假测试）：

- `tools/test_avatar_geometry.gd`：对 10 套资产独立重算骨骼/插槽/display 矩阵、裁剪 offset、
  z_index，并采样动画检查“每插槽最多 1 个可见 Sprite”，共 4600+ 项断言；
- `tools/preview_avatar.gd`：真实渲染截图（`--scene/--out/--time/--anim/--scale/--delay`），
  用于人工比对姿态与图层：

```powershell
& $g --path . --rendering-driver opengl3 --windowed --resolution 900x900 `
    --script res://tools/preview_avatar.gd -- `
    --scene=res://sprites/jiangbei/jiangbei_avatar.tscn --out=res://preview.png --time=2.0
```

- `shared/avatar/native_character_avatar.gd`：统一门面（`play_animation/stop_animation/
  set_skin/has_animation`），由 `avatar_scene` 指向生成的原生场景。

当前状态：

| 资产 | 原生场景 | 是否已替换使用方 |
| --- | --- | --- |
| 倒计时 `daojishi` | `sprites/daojishi/daojishitongyong_avatar.tscn` | ✅ `shared/ui/countdown_timer.tscn` 已改用 `NativeCharacterAvatar` |
| 游戏卡片 7 套（dibeichang/jiangbei/puke/baoxiang1-4） | `sprites/<name>/<name>_avatar.tscn` | ✅ `lobby/gamelist/game_card.tscn` 已替换 |
| shaibao / startgame | `sprites/<name>/<name>_avatar.tscn` | 备用资产，已转换 |

`addons/gddragonbones`（约 278 MB）与全部 `*.dbfactory` / `*_dragon_bones_factory.tres` 已删除，项目不再包含 GDExtension。

限制：带 `weights` 的网格（shaibao 26 处、puke 3 处）无法用 Sprite2D 表现蒙皮变形，
当前按贴图矩形近似；jiangbei 的 7 处无权重网格也按矩形近似。姿态/图层已正确，网格形变待后续支持。
### 4.3 实时语音/视频（RTC，阶段 3）

```text
Global.RtcSignaling（信令状态机 + Nakama match state）
  ├─ invite/accept/reject/hang_up，状态 IDLE -> OUTGOING/INCOMING -> IN_CALL
  ├─ OFFER / ANSWER / ICE：协商载荷透传（sdp/candidate 字符串）
  └─ AUDIO / VIDEO：base64 内联帧（调用方控制帧率/体积）
        ▲                                   ▲
        │                                   │
Global.RtcMedia（本地媒体管道）        shared/ui/rtc/CallModal、RtcVideoGrid
  ├─ AudioStreamMicrophone -> AudioEffectCapture -> audio_frame 信号
  ├─ push_remote_audio() -> AudioStreamGeneratorPlayback
  └─ CameraServer/CameraFeed -> CameraTexture -> TextureRect
```

- 信令 op_code = `RtcProtocol.OP_BASE + Kind`（7301…7309），通过 `OnlineGame.sendToMatch` 发送；
  收到对局数据时由 `SignalMgr.MatchStateEventSIG` 转给 `RtcSignaling.handle_packet()`；
- 无 socket（单机/headless）时 `_send` 只告警并返回 false，状态机仍可本地演练；
- 无麦克风/摄像头时 `RtcMedia` 优雅降级（返回 false/null），不会崩溃；
- UI：`CallModal.tscn` 负责来电/呼叫面板，`RtcVideoGrid.tscn` 负责对端视频格、麦克风/摄像头/挂断按钮。

> 说明：Godot 桌面端没有内置 WebRTC peer connection，当前实现是
> “Nakama 信令 + 应用层媒体帧转发”；生产环境建议服务端增加 SFU/转发节点。
### 4.4 聊天与 RTC 的真实 UI 缝合（阶段 2）

世界频道：

- `OnlineChat.load_world_channel()` 优先加入服务器上的 **world 群组频道**（持久化、有历史），
  群组不存在时回退到同名 **Room** 频道（在线可发言，历史不持久）；
- `chat.gd` 发送前显式 `set_current_channel()`，收消息后 `ensure_scroll_to()` 自动滚到底部；
- `chat_system.ensure_scroll_to()` 改为按 `ScrollContainer.size.y / v_scroll_bar.max_value` 计算，
  等两帧布局后再滚，修复“发完消息看不到/滚不到底”。

RTC 入口：

- 聊天页输入栏新增 `[语音] [视频]` 按钮（`chat.gd._install_call_buttons`），
  私聊取好友 `user.id`、俱乐部取 `owner_id`，调用 `RtcSignaling.start_call(uid, video)`；
- `Global` 启动时懒加载 `RtcUi`（`core/rtc/rtc_ui_host.gd`，CanvasLayer）：
  常驻 `CallModal` 监听 `call_invited/call_incoming`，来电自动弹出；
- 通话接通后自动开启麦克风采集/回放，`RtcMedia.audio_frame -> RtcSignaling.send_audio`；
  视频通话显示可最小化的悬浮窗，`RtcVideoGrid` 处理本机摄像头与对端 JPEG 帧；
- 信令传输改用 **DirectMessage 频道**（`OnlineChat.send_rtc_signal`），
  大厅/房间/对局内都可呼，不依赖对局 match；
- 等待房间 `waiting_room.gd` 增加 `[开麦/静音]` 与 `[开摄像头]` 快捷按钮。
### 4.5 中国象棋的分层结构（复杂子游戏的参考写法）

`games/chinesechess/` 不再把所有逻辑塞进一个 `xiangqi.gd`（原 1200 行），按职责拆成四层：

```text
entry.tscn                          # 场景：棋盘图层 + 光标 + 音频 + 结算层
scripts/
├── chinese_chess_game.gd           # 控制器（~380 行，class_name ChineseChessGame）：只做流程编排
├── core/
│   ├── chess_types.gd              # 常量、棋子编码（color*10+kind）、九宫/河界等判断
│   ├── chess_rules.gd              # 纯规则内核：走法、蹩马腿、塞象眼、炮架、将帅照面、绝杀/困毙
│   └── chess_game_state.gd         # 对局状态：选子、走子、回合、历史、悔棋、胜负
├── view/
│   ├── chess_cell.gd               # 交叉点（可点击）
│   ├── chess_piece.gd              # 棋子外观（一个脚本 + piece_kind 覆盖 7 种棋子）
│   ├── chess_marker.gd             # 当前操作方光标
│   └── chess_board_view.gd         # 棋盘视图：坐标换算、翻转、增删/移动棋子
├── net/chess_net.gd                # 协议码与收发（含旧版 protobuf 兼容解码）
└── ui/chess_hud.gd                 # 认输/求和/悔棋按钮、回合与倒计时、结算层、确认弹窗
```

关键约定：

- **己方棋子始终在下方**：`ChessBoardView.cell_position()` 是唯一的坐标换算处，
  `set_own_side(local_color)` 在本地执黑时把棋盘映射 180°（`x -> 8-x`、`y -> 9-y`），
  棋子贴图本身不旋转，所以棋子文字仍然正向可读；红方视角不翻转。
- **规则与显示分离**：`core/` 里没有任何节点依赖，单测可以只 `new()` 状态机就跑完整对局。
- **一个事件只走一条链路**：点击 → 状态机判定 → 视图刷新 → 网络广播 → HUD 提示，
  控制器里不出现“边判断边改节点”的混合代码。

验证：`godot --headless --path . --script res://tools/test_xiangqi.gd`
（60 项：规则、状态机、翻转朝向、真实棋子节点位置、场景集成）。

实际渲染（632x563 窗口，左侧执红、右侧执黑，双方将帅始终位于己方底部）：

![执红视角](images/chess_red.png)
![执黑视角](images/chess_black.png)
## 5. 异步调用规范

Godot 4.7 中，动态调用异步函数必须等待返回值本身：

```gdscript
var result = await caller.callv("method_name", args)
```

不能写成“先取返回值、再 `await result.completed`”（会直接运行时报错）。

统一入口：

```gdscript
await Util.Asyn_Call(
    Global.Online.nakama_client,
    "authenticate_email_async",
    [email, password, null, false],
    on_success,   # 参数：NakamaAsyncResult / NakamaSession
    on_failure    # 参数：中文错误文本
)
```

- 返回 `NakamaAsyncResult` 且 `is_exception()` 为真时视为失败；
- 失败文本先经 `Errors.humanize()` 中文化；
- 仅 `Errors.is_network_error()` 为真的错误进入 `MessageQueue`，业务错误不重试；
- 登录/注册类接口不重试（见 `Errors.Non_Retry_API`）。

## 6. 数据与存档

`DataMgr` 使用 `user://game_data.save` 保存一个字典：

| 键 | 内容 |
| --- | --- |
| `chat_history_<uid>` | `{channel_id: [消息字典]}` |
| `uid_friend_<uid>` | 好友数组 |
| `uid_club_<uid>` | 俱乐部数组 |
| `uid_approval_<uid>` | 审批数组 |
| `cur_game` | 上一次对局 `{mode,gid,rid,mid,gname}` |
| `world_channel_id` | 世界频道 ID |

写入采用“临时文件 + 重命名”，避免写一半崩溃损坏存档。

## 7. 校验方式

```powershell
$g = 'C:\Users\po265\Desktop\Godot_v4.7.2-stable_win64.exe'

# 1. 全项目导入/脚本编译检查
& $g --headless --path . --editor --quit

# 2. 引用完整性（对比 refs_baseline.json，只报新增悬空）
& $g --headless --path . --script res://tools/validate_refs.gd

# 3. 场景可加载性（逐个 ResourceLoader.load）
& $g --headless --path . --script res://tools/validate_scenes.gd

# 4. 业务脚本加载
& $g --headless --path . --script res://tools/validate_scripts.gd

# 5. 插件契约 + 沙盒
& $g --headless --path . --script res://tools/validate_plugins.gd -- --strict-sandbox

# 6. 框架与生命周期
& $g --headless --path . --script res://tools/validate_game_framework.gd
& $g --headless --path . --script res://tools/test_plugin_lifecycle.gd

# 7. 基础层 / 异步封装测试
& $g --headless --path . --script res://tools/test_foundation.gd
& $g --headless --path . --script res://tools/test_async_call.gd
```

> 无服务端时 `test_plugin_lifecycle` 退出阶段会打印若干网络错误（返回大厅后聊天页会请求
> 俱乐部列表），属预期噪声，判定看最后的 `通过 N 项，失败 0 项`。

## 8. 已知边界

- `addons/`、`gdprotobuf/` 为第三方/生成代码，未重构；仓库只保留实际使用的 6 个插件
  （Nakama、protobuf、snopek-state-machine、transitions、virtual_joystick、gddragonbones）。
- 子游戏内部玩法（fishgame / tetris / mahjong_matching）只保证入口与桥接兼容，
  内部玩法未逐行重写；fishgame 的多人同步仍以 Nakama match 状态为主，通过 `GameHostBridge` 转发。
  chinesechess 已完成分层重构（见 4.5），可作为“复杂子游戏拆分”的参考实现。
- 下载游戏目前仍解压到 `res://games/<key>/`，导出包中 `res://` 只读，正式发布前应迁移到
  `user://` + PCK（`GameRegistry` 已支持扫描 `user://games`）。
- `refs_baseline.json` 里有 8 处历史悬空引用（`res://icons/*.png`、`res://scenes/main_game.tscn`、
  两张 currency svg、joystick `mark.bmp`），不属于本轮范围，后续清理。
- 部分 `.tscn` 的 `ext_resource uid` 与本机 `.uid`/`.import` 不一致时，Godot 会回退到路径加载（仅警告）。
- `.uid` / `.import` 被 `.gitignore` 忽略（机器本地缓存），因此场景里的 `uid://` 引用在不同机器上会回退到路径加载并打印 warning，属正常现象；如需彻底消除，应把这两类文件纳入版本管理。
- 端到端联调需要真实 Nakama 服务端，建议在登录、聊天、房间、匹配四条链路各过一次冒烟。
- 按 PROMPT_REFACTOR 的阶段计划：阶段 1（插件底座 + 上下文导航）、阶段 2（DragonBones 原生平替）、
  阶段 3（Global 拆解 + RTC 音视频）、阶段 4（tetris 迁移到 GameBase 并完成导航/释放验收）均已完成；
  其余子游戏（chinesechess / mahjong_matching / fishgame）仍以 `GameHostBridge.current` 方式接入，
  可参照 tetris 逐步迁移到 `GameBase*` 生命周期契约。