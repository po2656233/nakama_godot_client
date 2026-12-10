# fishgame 多人联机方案设计

> 调研范围：chinesechess/xiangqi 服务端权威模式（supergame Go + Nakama）作为参照模板；fishgame 客户端现有联机代码缺口。
> 本文档只做设计与规划，不含代码改动。日期：2026-12-09。

---

## 1. 现状分析

### 1.1 参照模板：xiangqi（中国象棋）的联机模式 —— 服务端权威

链路：`客户端 UI → GameHostBridge.send_match_rpc(op, bytes) → Nakama Match Data → supergame Go Handler（校验/裁决）→ broadcast → 各客户端 match_state 回调`。

| 环节 | 位置 | 要点 |
|---|---|---|
| match 注册 | `main.go:47-58` | `matchMap{MatchMatch→matchCore.CreateMatch, MatchRoom→roomCore.CreateRoomMatch, MatchLobby, MatchPool}`，循环 `initializer.RegisterMatch(id, fn)`；匹配器：`RegisterMatchmakerMatched/Override/Processor`（:62-69）、`RegisterBeforeRt("MatchmakerAdd")`（:72） |
| handler 工厂 | `internal/core/factory.go:77` | `CreateMatchHandler(matchState)` switch `GameNameXiangqi`(:79)，default→`DefaultMatchHandler`；调用点 `internal/core/match/manager.go:121`、`internal/core/room/room.go:608` |
| 生命周期回调 | `internal/games/xiangqi/handler.go` | `Waiting:59`（ready 收集，兼容仅 opcode `OpGameReady=1000`；readyCount≥RequiredCount→`GameState=StatusStart`:96）/ `Start:111` / `Playing:178`（switch op 路由+校验+broadcast）/ `Opening:225` / `Over:230` |
| 校验模式 | handler.go Playing | 每个 op 先过 handler 规则校验（错误→`sendError(ruleErr(CodeBadRequest/CodeGameEnded/...))`，如 :410），合法才 `broadcast`；回合制靠 `start_player` 状态机，非法操作服务端拒绝而非客户端自判 |
| 开局分配 | `handler.go startGame:141` | 玩家<2 告警返回；`sort.Strings(ids)` 保证红黑分配稳定；broadcast `OpXiangqiGameStart(2000)+Turn(2014)` |
| 断线/兜底 | handler + op 常量 | `OpXiangqiSyncReq=2017/Sync全量=2016/Timeout=2018/PlayerJoin=2019/Leave=2020`——有全量同步与超时机制 |
| op 注册表 | `constant/op_code.go:35-53` | 2000+iota 连续编号；注释警告：编号发布后不可改（客户端 `chess_net.gd` + `chineseChess.proto` 按数值收发） |
| 部署 | `build.sh` | `CGO_ENABLED=1 go build --mod=vendor --buildmode=plugin -o backend.so` → cp 到 `/home/pitter/nakama/data/modules/`（+user.yml、config.yaml），**重启 Nakama 生效**；仅 Linux/WSL 可编 |

客户端侧对应（chinesechess）：`games/chinesechess/scripts/xiangqi.gd:80-82` `_enter_tree()` 挂 `GameHostBridge.current.connect_match_state(_on_received_match_state)`；`:91-103` 只处理 GameStart(JSON)/Select/Move(protobuf binary_data)，**2003 之后的 op 全部静默丢弃**（见坑 §6.3）。

### 1.2 fishgame 客户端现状 —— host 权威，且核心链路实际不可用

玩法：实时平台对战（Idle/Move/Jump/Fall/Duck/Hurt/Slide/Dead 状态机），武器为可拾取投掷物（Gun/Sword/TimedGenerator），Hitbox Area2D 命中，计分=回合内击杀至只剩一人。

现有联机路径（**全部 host 权威 + Godot MultiplayerAPI 假设**）：

- `games/fishgame/scripts/Game.gd:34` `_on_received_match_state(data)`：**JSON 解析 `data.data`**（非 protobuf）。`GameStatus.Start`→`game_start(players)`；`Playing`→`str_to_var(json_data.args)` + `get_node_or_null(node_path)` 对目标节点调任意方法——host 广播式命令通道。
- `Game.gd:75-138` host setup 链：`custom_rpc_sync(self,"_do_game_setup")`→分配 sit 座位→`set_multiplayer_authority(sit)`→`_do_game_start`（map.map_start + set_pause(false)）。
- `Game.gd:175-192` `kill_player`/`_on_player_dead`：客户端判最后存活者→胜负。**无服务端结算**。
- `Main.gd:30-33` custom rpc 仅 `['player_ready','show_winner']`；`:120-124` host `is_server()` 判定玩家齐→计分（players_score≥5 为赛制）；`:179` host `custom_rpc_sync(self,"show_winner")` 广播胜负；`:186` 客户端自写 leaderboard `fish_game_wins`。
- `actors/Player.gd:154-169`：投掷=`custom_rpc _do_throw`（全员物理模拟）；拾取=`custom_rpc_id _try_pickup`（**仅 host 判定**）→`_do_pickup` 广播。
- `components/Hitbox.gd:20`：`if not online_play or body.is_multiplayer_authority()` —— **命中判定依赖 Godot MultiplayerAPI authority**。

架构文档自认现状：`docs/ARCHITECTURE.md:308`「fishgame 的多人同步仍以 Nakama match 状态为主，通过 GameHostBridge 转发」。

### 1.3 缺口清单（为什么现在不能玩）

1. **authority 语义失效**（致命）：Nakama match data 是可靠消息中继，不是 Godot MultiplayerAPI 传输；各客户端的 `is_multiplayer_authority()` 各自为政，Hitbox/Pickup 门控必然失败——fishgame 联机实际从未打通。
2. **无服务端校验**：位置/命中/伤害/胜负全由客户端定，零反作弊；host 掉线=全局崩。
3. **协议是 ad-hoc JSON 命令转发**（`str_to_var`+任意节点方法调用），脆弱且是安全洞。
4. 服务端 `OpFishMove/Jump/Attack/Fight/Finish = 3000+iota` 常量已预留（`constant/op_code.go:56-61`），但**全仓无任何 handler 引用**；若只注册 GameName 而无 handler，会落入 DefaultMatchHandler 静默吞包。
5. fishgame 无专属 proto（`protocol/game/` 只有 chineseChess/game/landLords.proto）。

---

## 2. 方案选型

**候选 A：服务端权威（supergame Go handler，仿 xiangqi）／候选 B：host 权威（修现有 Nakama custom rpc relay）**

| 维度 | 分析 |
|---|---|
| 游戏类型 | fishgame 是**实时动作类**（非回合制）。xiangqi 式「每 op 请求-应答」不能照搬，但「服务端裁决关键事件 + 客户端上报状态」的混合模式完全适用：移动快照客户端高频上报，服务端只做广播+命中/死亡/结算校验，不做物理模拟——成本可控。 |
| 反作弊 | B 方案零防护且 host 即裁判，host 外挂=全场作弊；A 方案命中/伤害/结算收归服务端即可挡住绝大多数。 |
| 现有代码复用 | B 看似复用度高，但其核心（authority 门控、host setup 链）建立在错误的传输假设上，**实际是重写而非复用**；A 方案客户端 UI/玩法/动画全部保留，只替换判定来源，且 supergame 侧有 xiangqi+landLords 两套先例可抄。 |
| 实现成本 | A：新增 `internal/games/fish/` handler（仿 xiangqi ~400 行）+ 客户端 Game.gd/Player.gd 改造中等；B：要解决 Nakama relay 下 authority 替代方案（自建 peer 映射），反而更绕。 |
| 断线重连 | A 天然有 SyncReq/全量同步模板（xiangqi 2016/2017）；B host 掉线无解。 |

**推荐：方案 A，服务端权威混合模式**——服务端持轻量对局状态（HP、存活、回合比分），裁决攻击命中/死亡/胜负；移动位置由客户端 ~10Hz 上报快照、服务端透传广播（可加简单越界校验）。理由：fishgame 虽实时但无需帧同步精度，服务端只做事件裁判成本最低；OpFish* 常量已预留、xiangqi 模板成熟；现有 host 权威代码本来就没跑通，「复用」是伪命题。

---

## 3. 协议设计（草案）

### 3.1 编码选择

沿用 xiangqi 双通道惯例：**控制/结算消息用 protobuf `binary_data`**（新建 `protocol/game/fishGame.proto` + 客户端 `gdprotobuf/fishGame.gd`），**高频移动快照可先用 JSON `data.data`**（快速迭代，后续可切 protobuf）。op 码沿用 `constant/op_code.go` 数值注册制。

### 3.2 op 码规划

复用已预留段（`constant/op_code.go:56-61`），新增不冲突编号：

| op | 值 | 方向 | 内容 |
|---|---|---|---|
| OpGameReady / Cancel | 1000/1001 | C→S | 复用现有 ready 流程（Waiting handler 已兼容纯 opcode） |
| GameStatus.Start/Open/Over | 1002/1004/1005 | S→C | 复用通用状态机广播（含 players 名单 JSON） |
| OpFishMove | 3000 | C→S / S→C | 移动快照 `{player_id, pos, facing, anim_state, tick}`，~10Hz；服务端校验边界后广播给其他人 |
| OpFishAttack | 3002 | C→S | 攻击/开火事件 `{player_id, aim_vector, weapon_id, tick}`；服务端校验冷却/距离/存活 |
| OpFishHit | 3005(新) | S→C | 命中通知 `{attacker_id, victim_id, damage}`；受害者客户端播 hurt |
| OpFishDeath | 3006(新) | S→C | `{victim_id, killer_id}`；触发淘汰/回合逻辑 |
| OpFishRespawn | 3007(新) | C→S/S→C | 回合内复活或重进（含全量状态） |
| OpFishStateSync | 3010(新) | S→C | 全量快照 `{players:[{id,hp,alive,pos,score}], round, match_score}`——join/重连/回合开始用（仿 xiangqi 2016） |
| OpFishRoundEnd / OpFishMatchEnd | 3011/3012(新) | S→C | 回合/场结算 `{winner_id, scores}`；场结算时服务端写 leaderboard `fish_game_wins` |
| OpFishError | 3013(新) | S→C | 统一错误包（仿 xiangqi 2013 Error 统一包，避免每 op 一个错误码） |

proto 消息草案（`protocol/game/fishGame.proto`）：

```protobuf
syntax = "proto3";
package fish;
message FishStateSnapshot { repeated FishPlayerState players = 1; int32 round = 2; }
message FishPlayerState { string player_id = 1; int32 hp = 2; bool alive = 3; float x = 4; float y = 5; int32 score = 6; }
message FishMoveNotice { string player_id = 1; float x = 2; float y = 3; int32 facing = 4; string anim = 5; int64 tick = 6; }
message FishAttackReq { string player_id = 1; float aim_x = 2; float aim_y = 3; string weapon_id = 4; int64 tick = 5; }
message FishHitNotice { string attacker_id = 1; string victim_id = 2; int32 damage = 3; }
message FishDeathNotice { string victim_id = 1; string killer_id = 2; int32 round = 3; }
message FishEndNotice { string winner_id = 1; repeated int32 scores = 2; bool is_match_end = 3; }
message FishErrorNotice { int32 code = 1; string message = 2; }
```

### 3.3 房间/匹配流程

1. 客户端 `OnlineMatch.start_matchmaking(min_players=2, max_players=4, query_properties)`（现参数即 min=2/max=4，见 `core/network/OnlineMatch.gd`），query properties 带 fish 游戏标识（与 xiangqi 现有属性键一致的模式），服务端 `matchCore.MatchmakerProcessor` 按属性把 matched 对局路由到 `GameNameFish="FishGame"` 的 match。
2. `constant/base.go` 新增 `GameNameFish`；`factory.go:77` CreateMatchHandler 加 case→`fish.NewFishHandler`。
3. 进入 match→Waiting：ready 流程复用 OpGameReady(1000)；齐员→StatusStart→广播 GameStart + FishStateSync 全量；Playing：事件裁决循环；Over：结算广播 + leaderboard。
4. 断线：OnPlayerLeave 标记离开；重连客户端发 SyncReq→服务端回 FishStateSync 全量（仿 xiangqi 2016/2017）。

---

## 4. 实施步骤清单（每步一小步、可独立验证）

| # | 步骤 | 改动文件 | 验证方式 |
|---|---|---|---|
| **1** | **最小增量：服务端 handler 骨架 + 客户端收包**。`internal/games/fish/{handler.go,messages.go}`（Waiting/Start/Playing-echo/Over）；`constant/base.go` 加 `GameNameFish`；`factory.go:79` 旁加 case；客户端 `Game.gd` `_on_received_match_state` 加 OpFish* 分支（先只打印/弹 toast）。**不部署也能用本地 Nakama 跑通 ready→Start。** | supergame：`internal/games/fish/handler.go`(新)、`messages.go`(新)、`constant/base.go`、`internal/core/factory.go`；客户端：`games/fishgame/scripts/Game.gd` | 两客户端匹配进入同一 match，都点 ready 后各自收到 GameStart(1002) 广播与 players 名单 |
| 2 | 部署冒烟：WSL `build.sh` 编译 backend.so→nakama modules，重启 Nakama；按 ARCHITECTURE.md:315 跑登录/匹配/房间/对局四链路冒烟 | supergame：`build.sh`(已有)；无代码改动 | 真实服务端下步骤 1 仍通过 |
| 3 | 移动同步：客户端 Player 以 ~10Hz 上报 OpFishMove(3000)，服务端透传广播；远端玩家应用快照插值；本地玩家照常操作（预测） | 客户端：`actors/Player.gd`、`Game.gd`；服务端：fish handler Playing 分支 | 两客户端互相看到对方移动，无橡皮筋严重抖动 |
| 4 | 命中/死亡裁决：OpFishAttack(3002)→服务端校验（冷却/存活/简单距离）→广播 OpFishHit(3005)/Death(3006)；客户端**移除 `Hitbox.gd:20` 与 Pickup 的 `is_multiplayer_authority()` 门控**，改为收服务端通知触发 hurt/die | 客户端：`components/Hitbox.gd`、`actors/Player.gd`、`pickups/*`；服务端：fish handler + 服务端 HP 状态 | A 攻击 B：B 客户端播 hurt→死亡，双方 UI 一致；非法攻击（冷却中）被拒 |
| 5 | 回合与场次结算：服务端判回合胜者（最后存活）→OpFishRoundEnd/MatchEnd(3011/3012)；**服务端**写 leaderboard `fish_game_wins`；客户端 `Main.gd` show_winner 改为响应服务端广播，删除 host `is_server()` 计分 | 客户端：`Main.gd`、`Game.gd`；服务端：fish handler | 完整打完一场（先得5回合）比分正确、 leaderboard 落库 |
| 6 | 断线/重连/全量同步：FishStateSync(3010) + SyncReq；OnPlayerLeave/Timeout 处理；托管或判负策略 | 服务端 fish handler；客户端 `Game.gd` | 中途杀掉一个客户端→重进后状态恢复，对局继续或正确判负 |
| 7 | 清理收尾：删 host 权威残留（`Game.gd` str_to_var 命令通道、`_do_game_setup` 链、`Player._try_pickup` host-only 路径）；保留 local 单机模式回归 | 客户端 fishgame scripts | 单机模式不受影响；联机模式无残留 rpc |

第 1 步刻意不含协议编解码复杂度与部署依赖（可先用 JSON + 本地 Nakama 验证），是独立可验的最小增量。

---

## 5. 关键代码位置索引

### 服务端（WSL `/home/pitter/go_prj/supergame`）
- `main.go:47-58` matchMap/RegisterMatch；`:62-72` Matchmaker 注册；`:72` BeforeRt MatchmakerAdd
- `internal/core/factory.go:77` CreateMatchHandler；`:79` GameNameXiangqi case；`:113` default Game；`:170` xiangqi tickRate 下限
- `internal/core/match/manager.go:121`、`internal/core/room/room.go:608` handler 装配点
- `constant/op_code.go:24` OpGameReady=1000+iota；`:35-53` xiangqi 2000 段；`:56-61` **OpFish* 3000-3004（已预留未实现）**
- `constant/base.go:68` StatusWaiting=1+iota（Start/Playing/Over/Stop）；`:139-140` GameNameDefault/GameNameXiangqi
- `internal/games/xiangqi/handler.go:50` NewXiangQiHandler；`:59/:111/:178/:225/:230` 生命周期；`:96` ready→Start；`:141` startGame（sort 分配红黑）；`:410` sendError 示例
- `internal/games/xiangqi/messages.go:21` const 块；`:445/:475/:498/:523/:544` Build*Notice 构造器
- `protocol/game/chineseChess.proto`、`game.proto`（EnterGameReq:15、JoinGameReadyQueueReq:32、GameOverReq:122）、`landLords.proto`（第二游戏先例：CallReq:89/OutCardReq:119）
- `build.sh`：backend.so→`/home/pitter/nakama/data/modules/`，需重启 Nakama

### 客户端（`C:\Users\po265\Documents\GitHub\nakama_godot_client_deepseek`）
- `core/framework/game_host_bridge.gd`：send_match_rpc / connect_match_state / custom_rpc(_sync/_id) / is_server / get_my_id / my_peer_id / online_play
- `core/network/OnlineMatch.gd`（548 行）：match 生命周期、op_code 路由、start_matchmaking(min=2,max=4,client_version='dev')
- `core/framework/game_protocol.gd`：MatchState{Waiting=1..Stop=7} / GameStatus / MatchMode
- `games/chinesechess/scripts/xiangqi.gd:26-39` OpCode 2000 段；`:80-103` 挂接+收包（**只处理 2000/2001/2002**）；`:105-127` gameStart（颜色/消息反转 bug）
- `games/fishgame/scripts/Game.gd:34` JSON 收包；`:45-53` str_to_var 命令通道（待删）；`:75-138` host setup 链；`:175-192` 客户端胜负判定（待移服务端）
- `games/fishgame/scripts/Main.gd:30-33` rpc 白名单；`:120-124` host ready 判定；`:179` show_winner；`:186` leaderboard fish_game_wins
- `games/fishgame/scripts/actors/Player.gd:154-169` 投掷/拾取 rpc；`:171` _try_pickup(host-only)；`:223` _do_throw；`:246` hurt
- `games/fishgame/scripts/components/Hitbox.gd:20` **is_multiplayer_authority() 门控（致命缺口）**
- `docs/ARCHITECTURE.md:77/:149-153/:308/:315`：OnlineMatch 职责、GameHostBridge 唯一入口约定、fishgame 现状自述、四链路冒烟要求

---

## 6. 重要坑（调研中发现）

1. **Hitbox/Pickup authority 门控**：Nakama relay 下 `is_multiplayer_authority()` 无意义，fishgame 联机命中实际从未工作——这是选服务端裁决而非修 host 方案的直接原因。
2. **`Game.gd:45-53` str_to_var + get_node_or_null(node_path) 任意方法调用**：host 可对任意客户端节点执行任意方法，安全洞，步骤 7 必须删除。
3. **xiangqi 客户端只处理 2000/2001/2002**（`xiangqi.gd:91-103`），2003+ 全静默丢弃——fishgame 接新 op 时务必确认客户端分支齐全，避免「服务端发了没人收」。
4. **xiangqi gameStart 颜色/消息反转 bug**（`xiangqi.gd:105-127`：uid==redPlayer 却提示「执黑子」）——模板自身缺陷，抄结构别抄这段。
5. **OpFish* 3000 段常量已存在但零实现**：只加 GameNameFish 不加 handler 会落入 DefaultMatchHandler 静默吞包；且 op 编号发布后不可改（op_code.go 注释明确警告）。
6. **build.sh 仅 Linux/WSL 可用**（CGO plugin 模式），产物必须拷到 `/home/pitter/nakama/data/modules/` 并重启 Nakama；Windows 侧无法编译。
7. **fishgame 现用 JSON `data.data`，xiangqi 控制消息用 protobuf `binary_data`**——两种编码在同一 MatchData 里并存是既有惯例（GameStart 走 JSON、Select/Move 走 proto），新协议按 §3.1 分通道使用即可，不要统一成一种而破坏现网兼容。