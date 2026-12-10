class_name FishNet
extends RefCounted

## 捕鱼游戏网络协议：操作码常量 + 消息类型常量 + 编解码辅助。
## 与服务端 supergame/internal/games/fish/ 和 constant/ 保持一致。

# ---------------------------------------------------------------------------
# 操作码（与 constant/op_code.go 一致，编号已发布不可改）
# ---------------------------------------------------------------------------

## 生命周期操作码
const OP_GAME_READY = 1000
const OP_GAME_READY_CANCEL = 1001
const OP_GAME_START = 1002
const OP_GAME_PLAYING = 1003
const OP_GAME_OPEN = 1004
const OP_GAME_OVER = 1005
const OP_GAME_END = 1006
const OP_LOADING_MAP_FINISH = 9999

## 捕鱼游戏操作码
const OP_FISH_MOVE = 3000
const OP_FISH_JUMP = 3001
const OP_FISH_ATTACK = 3002
const OP_FISH_FIGHT = 3003
const OP_FISH_FINISH = 3004
const OP_FISH_HIT = 3005
const OP_FISH_DEATH = 3006
const OP_FISH_RESPAWN = 3007
const OP_FISH_STATE_SYNC = 3010
const OP_FISH_ROUND_END = 3011
const OP_FISH_MATCH_END = 3012
const OP_FISH_ERROR = 3013

## 状态码（与 constant/base.go STATUS 一致）
const STATUS_WAITING = 1
const STATUS_LOADING = 2
const STATUS_START = 3
const STATUS_PLAYING = 4
const STATUS_OPENING = 5
const STATUS_OVER = 6
const STATUS_STOP = 7

# ---------------------------------------------------------------------------
# 消息类型（wire type，与 messages.go 的 Wire* 常量一致）
# ---------------------------------------------------------------------------

const WIRE_READY = "ready"
const WIRE_BEGIN = "begin"
const WIRE_ERROR = "error"
const WIRE_PLAYER_JOIN = "player_join"
const WIRE_PLAYER_LEAVE = "player_leave"
const WIRE_MOVE = "move"
const WIRE_ATTACK = "attack"
const WIRE_HIT = "hit"
const WIRE_DEATH = "death"
const WIRE_RESPAWN = "respawn"
const WIRE_SYNC = "sync"
const WIRE_ROUND_END = "round_end"
const WIRE_MATCH_END = "match_end"

# ---------------------------------------------------------------------------
# 客户端 → 服务端请求
# ---------------------------------------------------------------------------

## 准备请求（服务端 Waiting() 解析）
## 格式: {"t": "ready", "v": true/false} 或 {"ready": true/false} 或 {"isReady": true/false}
static func make_ready_request(is_ready: bool) -> Dictionary:
	return {"t": WIRE_READY, "v": is_ready}

## 移动请求（服务端 Playing() 解析，x/y 必填，facing 可选）
## 格式: {"x": float, "y": float, "facing": int, "anim": string?, "tick": int?}
static func make_move_request(x: float, y: float, facing: int = 1, anim: String = "", tick: int = -1) -> Dictionary:
	var req := {"x": x, "y": y, "facing": facing}
	if not anim.is_empty():
		req["anim"] = anim
	if tick >= 0:
		req["tick"] = tick
	return req

## 攻击请求（服务端 Playing() 解析，x/y/aimX/aimY 必填）
## 格式: {"x": float, "y": float, "aimX": float, "aimY": float, "weapon": string?, "tick": int?}
static func make_attack_request(x: float, y: float, aim_x: float, aim_y: float, weapon: String = "", tick: int = -1) -> Dictionary:
	var req := {"x": x, "y": y, "aimX": aim_x, "aimY": aim_y}
	if not weapon.is_empty():
		req["weapon"] = weapon
	if tick >= 0:
		req["tick"] = tick
	return req

# ---------------------------------------------------------------------------
# 服务端 → 客户端通知（解析）
# ---------------------------------------------------------------------------

## BeginNotice: 对局开始（包含玩家名单）
## 格式: {"t": "begin", "game": string, "required": int, "playerCount": int, "players": {userID: name}}
static func parse_begin_notice(data: Dictionary) -> Dictionary:
	return {
		"game": data.get("game", ""),
		"required": int(data.get("required", 0)),
		"player_count": int(data.get("playerCount", 0)),
		"players": data.get("players", {})
	}

## MoveNotice: 移动快照（服务端中转其他玩家的移动）
## 格式: {"t": "move", "userID": string, "name": string?, "x": float, "y": float, "facing": int, "anim": string?, "tick": int?}
static func parse_move_notice(data: Dictionary) -> Dictionary:
	return {
		"user_id": data.get("userID", ""),
		"name": data.get("name", ""),
		"x": float(data.get("x", 0.0)),
		"y": float(data.get("y", 0.0)),
		"facing": int(data.get("facing", 1)),
		"anim": data.get("anim", ""),
		"tick": int(data.get("tick", -1))
	}

## AttackNotice: 攻击请求（服务端广播）
## 格式: {"t": "attack", "userID": string, "name": string?, "x": float, "y": float, "aimX": float, "aimY": float, "weapon": string?, "tick": int?}
static func parse_attack_notice(data: Dictionary) -> Dictionary:
	return {
		"user_id": data.get("userID", ""),
		"name": data.get("name", ""),
		"x": float(data.get("x", 0.0)),
		"y": float(data.get("y", 0.0)),
		"aim_x": float(data.get("aimX", 0.0)),
		"aim_y": float(data.get("aimY", 0.0)),
		"weapon": data.get("weapon", ""),
		"tick": int(data.get("tick", -1))
	}

## HitNotice: 命中判定（服务端裁决后下发）
## 格式: {"t": "hit", "attacker": string, "target": string, "damage": int, "hp": int, "dead": bool}
static func parse_hit_notice(data: Dictionary) -> Dictionary:
	return {
		"attacker": data.get("attacker", ""),
		"target": data.get("target", ""),
		"damage": int(data.get("damage", 0)),
		"hp": int(data.get("hp", 0)),
		"dead": bool(data.get("dead", false))
	}

## DeathNotice: 玩家死亡
## 格式: {"t": "death", "userID": string, "name": string?, "killer": string?}
static func parse_death_notice(data: Dictionary) -> Dictionary:
	return {
		"user_id": data.get("userID", ""),
		"name": data.get("name", ""),
		"killer": data.get("killer", "")
	}

## RespawnNotice: 玩家重生
## 格式: {"t": "respawn", "userID": string, "x": float, "y": float, "hp": int}
static func parse_respawn_notice(data: Dictionary) -> Dictionary:
	return {
		"user_id": data.get("userID", ""),
		"x": float(data.get("x", 0.0)),
		"y": float(data.get("y", 0.0)),
		"hp": int(data.get("hp", 0))
	}

## SyncNotice: 全量状态同步（重连/纠偏）
## 格式: {"t": "sync", "round": int, "scoreToWin": int, "players": [{userID, name?, hp, alive, x, y, facing, score, kills}]}
static func parse_sync_notice(data: Dictionary) -> Dictionary:
	var players := []
	for p in data.get("players", []):
		players.append({
			"user_id": p.get("userID", ""),
			"name": p.get("name", ""),
			"hp": int(p.get("hp", 0)),
			"alive": bool(p.get("alive", true)),
			"x": float(p.get("x", 0.0)),
			"y": float(p.get("y", 0.0)),
			"facing": int(p.get("facing", 1)),
			"score": int(p.get("score", 0)),
			"kills": int(p.get("kills", 0))
		})
	return {
		"round": int(data.get("round", 0)),
		"score_to_win": int(data.get("scoreToWin", 0)),
		"players": players
	}

## RoundEndNotice: 回合结束
## 格式: {"t": "round_end", "winner": string?, "reason": string?, "scores": {userID: score}}
static func parse_round_end_notice(data: Dictionary) -> Dictionary:
	return {
		"winner": data.get("winner", ""),
		"reason": data.get("reason", ""),
		"scores": data.get("scores", {})
	}

## MatchEndNotice: 整局结束（含排行榜结算）
## 格式: {"t": "match_end", "winner": string?, "scores": {userID: score}, "players": {userID: name}}
static func parse_match_end_notice(data: Dictionary) -> Dictionary:
	return {
		"winner": data.get("winner", ""),
		"scores": data.get("scores", {}),
		"players": data.get("players", {})
	}

## ErrorNotice: 错误包
## 格式: {"t": "error", "code": int, "message": string}
static func parse_error_notice(data: Dictionary) -> Dictionary:
	return {
		"code": int(data.get("code", -1)),
		"message": data.get("message", "")
	}

## PlayerNotice: 玩家加入/离开
## 格式: {"t": "player_join"/"player_leave", "userID": string, "name": string}
static func parse_player_notice(data: Dictionary) -> Dictionary:
	return {
		"user_id": data.get("userID", ""),
		"name": data.get("name", "")
	}