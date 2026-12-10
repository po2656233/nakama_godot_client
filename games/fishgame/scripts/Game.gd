extends GameBase2D

## 捕鱼游戏（服务端权威模式）。
## 数据流：
##   上行：本地输入 → OpFishMove/OpFishJump/OpFishAttack JSON（经 GameHostBridge.send_match_data）。
##   下行：服务端广播 BeginNotice@4 / MoveNotice@3000 / AttackNotice@3002 / HitNotice@3005 /
##         DeathNotice@3006 / RespawnNotice@3007 / MatchEndNotice@3012 / ErrorNotice@1001。
## 裁决：HP / 命中 / 死亡 / 胜负 / 排行榜全部在服务端（supergame/internal/games/fish）。
## 本脚本只做：解析下行 → 驱动本地表现；采集本地输入 → 上行。

const FishNet = preload("res://games/fishgame/scripts/fish_net.gd")

var Player = preload("res://games/fishgame/scenes/actors/Player.tscn")

@export var map_scene: PackedScene = preload("res://games/fishgame/scenes/maps/Map1.tscn")

@onready var map: Node2D = $Map
@onready var players_node := $Players
@onready var camera := $Camera2D
@onready var original_camera_position: Vector2 = camera.global_position

var game_playing := false
var game_over := false
var players_alive := {}
var players_setup := {}
var sitters := {} # sit -> userID
var my_user_id := "" # 服务端按 Nakama userID 索引玩家；本地模式用 "local"

# 移动上行节流（服务端 tickRate 下限 20，这里 10Hz 足够）
const MOVE_SEND_INTERVAL := 0.1
var _move_send_accum := 0.0
var _last_sent_position := Vector2.INF

signal game_started ()
signal player_dead (player_id)
signal game_stopped (player_id)

# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

func _enter_tree():
	GameHostBridge.current.connect_match_state(_on_received_match_state)

func on_game_destroy() -> void:
	super()
	# 桥没有 disconnect_match_state API；信号在 GameHostBridge._exit_tree 统一断开。
	pass

## 框架在场景进入树、HUD 就绪后调用；联机模式下服务端已就绪。
func on_game_start() -> void:
	# 联机模式：等待服务端 BeginNotice@4 驱动 game_start；本地模式直接开始。
	if not GameHostBridge.current.online_play:
		game_start({1: "Player1", 2: "Player2"})
	# 联机模式：9999（地图加载完成）由 GameLauncher._notify_map_loaded 统一上报，
	# 此处不再重复发送，避免服务端 Waiting 收到重复包。

# ---------------------------------------------------------------------------
# 下行：服务端广播解析与分发
# ---------------------------------------------------------------------------

func _on_received_match_state(data: NakamaRTAPI.MatchData) -> void:
	if data == null or typeof(data.data) != TYPE_STRING or data.data.is_empty():
		return
	var json_conv := JSON.new()
	if json_conv.parse(data.data) != OK:
		# 非 JSON 负载（如 lifecycle 的状态包 nil data），忽略。
		return
	var parsed = json_conv.get_data()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var json_data: Dictionary = parsed

	match int(data.op_code):
		FishNet.STATUS_PLAYING:  # 4: BeginNotice（对局开始，含玩家名单）
			_on_begin_notice(json_data)
		FishNet.OP_FISH_MOVE:  # 3000: MoveNotice
			_on_move_notice(json_data)
		FishNet.OP_FISH_ATTACK:  # 3002: AttackNotice
			_on_attack_notice(json_data)
		FishNet.OP_FISH_HIT:  # 3005: HitNotice
			_on_hit_notice(json_data)
		FishNet.OP_FISH_DEATH:  # 3006: DeathNotice
			_on_death_notice(json_data)
		FishNet.OP_FISH_RESPAWN:  # 3007: RespawnNotice
			_on_respawn_notice(json_data)
		FishNet.OP_FISH_MATCH_END:  # 3012: MatchEndNotice
			_on_match_end_notice(json_data)
		FishNet.OP_GAME_READY_CANCEL:  # 1001: 错误/玩家离开/准备取消（按 t 字段区分）
			_on_error_or_leave_notice(json_data)
		_:
			pass

## 服务端 BeginNotice@4：对局开始，携带 userID→name 名单。
func _on_begin_notice(data: Dictionary) -> void:
	var notice := FishNet.parse_begin_notice(data)
	var players: Dictionary = notice["players"]
	if players.is_empty():
		return
	print("FishGame: 收到 BeginNotice，玩家数=%d" % players.size())
	# 记录自己的 userID（服务端以 Nakama userID 为键；本地模式用 "local"）。
	my_user_id = str(GameHostBridge.current.get_my_session_id()) if GameHostBridge.current.is_online() else "local"
	game_start(players)

## 服务端中转 MoveNotice@3000：其他玩家移动快照（服务端已校验/夹取）。
func _on_move_notice(data: Dictionary) -> void:
	var notice := FishNet.parse_move_notice(data)
	var player := _get_player_by_user_id(notice["user_id"])
	if player == null:
		return
	player.global_position = Vector2(notice["x"], notice["y"])
	player.set_flip_h(notice["facing"] < 0)

## 服务端广播 AttackNotice@3002：其他玩家开火（服务端已做冷却/范围裁决）。
func _on_attack_notice(data: Dictionary) -> void:
	var notice := FishNet.parse_attack_notice(data)
	var player := _get_player_by_user_id(notice["user_id"])
	if player == null:
		return
	# 表现层：朝瞄准方向播放攻击/开火状态（服务端权威，这里只做视觉）。
	if player.has_method("try_use"):
		player.try_use()

## 服务端裁决 HitNotice@3005：攻击命中目标（hp 由服务端管理）。
func _on_hit_notice(data: Dictionary) -> void:
	var notice := FishNet.parse_hit_notice(data)
	var target_player := _get_player_by_user_id(notice["target"])
	if target_player == null:
		return
	# 表现层：受击硬直/击退（hurt 需要攻击方节点位置；用攻击者坐标构造临时节点不现实，
	# 这里直接进 Hurt 状态，击退向量用攻击者方向近似）。
	if target_player.has_method("hurt"):
		var attacker_pos := _get_user_position(notice["attacker"])
		var fake_attacker := Node2D.new()
		fake_attacker.global_position = attacker_pos
		get_tree().root.add_child.call_deferred(fake_attacker)
		target_player.hurt(fake_attacker)
		fake_attacker.queue_free.call_deferred()
	if notice["dead"]:
		# 死亡以 DeathNotice@3006 为准，这里只标记。
		players_alive[notice["target"]] = false

## 服务端广播 DeathNotice@3006：玩家死亡。
func _on_death_notice(data: Dictionary) -> void:
	var notice := FishNet.parse_death_notice(data)
	var user_id: String = notice["user_id"]
	print("FishGame: 玩家 %s 死亡" % user_id)
	players_alive[user_id] = false
	if user_id == my_user_id:
		emit_signal("player_dead", user_id)

## 服务端广播 RespawnNotice@3007：玩家重生（hp 已回满）。
func _on_respawn_notice(data: Dictionary) -> void:
	var notice := FishNet.parse_respawn_notice(data)
	var player := _get_player_by_user_id(notice["user_id"])
	if player == null:
		return
	player.global_position = Vector2(notice["x"], notice["y"])
	player.reset_state()
	players_alive[notice["user_id"]] = true

## 服务端广播 MatchEndNotice@3012：整局结束（含 winner，排行榜已由服务端 INCREMENT）。
func _on_match_end_notice(data: Dictionary) -> void:
	var notice := FishNet.parse_match_end_notice(data)
	var winner: String = notice["winner"]
	game_over = true
	game_playing = false
	print("FishGame: 整局结束，胜者=%s" % winner)
	emit_signal("game_stopped", winner)

## op 1001 三重碰撞：ready-cancel / player_leave / error，按 t 字段区分。
func _on_error_or_leave_notice(data: Dictionary) -> void:
	var t: String = str(data.get("t", ""))
	match t:
		FishNet.WIRE_ERROR:
			var err_notice := FishNet.parse_error_notice(data)
			push_error("FishGame: 服务端错误 code=%d msg=%s" % [err_notice["code"], err_notice["message"]])
		FishNet.WIRE_PLAYER_LEAVE:
			var leave := FishNet.parse_player_notice(data)
			print("FishGame: 玩家 %s 离开" % leave["user_id"])
		_:
			# ready-cancel 等，等待期内忽略（准备状态由服务端 Waiting() 管理）。
			pass

# ---------------------------------------------------------------------------
# 上行：本地输入 → 服务端
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not game_playing or not GameHostBridge.current.online_play:
		return
	var my_player := _get_my_player()
	if my_player == null:
		return
	_move_send_accum += delta
	if _move_send_accum < MOVE_SEND_INTERVAL:
		return
	_move_send_accum = 0.0
	var pos: Vector2 = my_player.global_position
	# 位置无明显变化就不发（减少无谓包）。
	if pos.distance_squared_to(_last_sent_position) < 1.0:
		return
	_last_sent_position = pos
	var facing := 1 if my_player.flip_h == false else -1
	var payload := FishNet.make_move_request(pos.x, pos.y, facing, "", -1)
	GameHostBridge.current.send_match_data(FishNet.OP_FISH_MOVE, payload)

## 攻击上行：由武器/技能调用（服务端做冷却与命中裁决）。
func send_attack_uplink(aim_x: float, aim_y: float) -> void:
	if not game_playing or not GameHostBridge.current.online_play:
		return
	var my_player := _get_my_player()
	if my_player == null:
		return
	var pos: Vector2 = my_player.global_position
	var payload := FishNet.make_attack_request(pos.x, pos.y, aim_x, aim_y, "", -1)
	GameHostBridge.current.send_match_data(FishNet.OP_FISH_ATTACK, payload)

# ---------------------------------------------------------------------------
# 游戏流程
# ---------------------------------------------------------------------------

func game_start(players: Dictionary) -> void:
	if game_playing:
		return
	players_alive = {}
	players_setup = {}
	for user_id in players.keys():
		players_alive[user_id] = true
		players_setup[user_id] = false
	game_playing = true
	game_over = false
	_do_game_setup(players)

## 准备/取消准备上行（op 1000，{"t":"ready","v":bool}）。
## 由 HUD/ReadyScreen 调用；桥的 set_ready_status 也发同格式，二者等价。
func send_ready_uplink(is_ready: bool) -> void:
	if not GameHostBridge.current.is_online():
		return
	GameHostBridge.current.send_match_data(FishNet.OP_GAME_READY, FishNet.make_ready_request(is_ready))

func _do_game_setup(players: Dictionary) -> void:
	get_tree().paused = true
	game_stop()
	players_alive = {}
	for user_id in players.keys():
		players_alive[user_id] = true

	reload_map()

	# sit 与 GameHostBridge.get_player_names_by_peer_id() 的 peer_id 对齐：
	# players 键（Nakama userID）→ sit 用同一张表反查，保证各客户端一致。
	var sit_by_user := {}
	if GameHostBridge.current.online_play:
		for sit in sitters.keys():
			sit_by_user[sitters[sit]] = int(sit)

	var sit := 0
	for player_id in players.keys():
		sit += 1
		if GameHostBridge.current.online_play:
			sit = int(sit_by_user.get(str(player_id), sit))
		else:
			sit = players.keys().find(player_id) + 1
		sitters[sit] = str(player_id)

		var player := Player.instantiate()
		player.name = str(sit)
		players_node.add_child(player)
		player.set_player_skin((sit - 1) % 4)
		player.set_nickname(str(player_id))
		player.player_dead.connect(_on_player_dead.bind(str(player_id)))

		var start_pos_node = map.get_node_or_null("PlayerStartPositions/Player" + str(sit))
		if start_pos_node:
			player.global_position = start_pos_node.global_position
			player.rotation = start_pos_node.rotation

		players_setup[str(player_id)] = true

	if not GameHostBridge.current.online_play:
		# 本地模式：第一个玩家受控。
		var first := players_node.get_child(0)
		if first:
			first.player_controlled = true
			first.input_prefix = "player1_"
	else:
		# 联机：受控玩家 = 我的 sit（my_peer_id 由 OnlineMatch 按 presence 顺序分配）。
		var my_sit := int(GameHostBridge.current.my_peer_id)
		var my_player_node := players_node.get_node_or_null(str(my_sit))
		if my_player_node:
			my_player_node.player_controlled = true
			my_player_node.input_prefix = "player" + str(my_sit) + "_"

	get_tree().paused = false
	camera.update_position_and_zoom(false)
	_do_game_start()

func _do_game_start() -> void:
	if map.has_method("map_start"):
		map.map_start()
	emit_signal("game_started")

func game_stop() -> void:
	get_tree().paused = true
	for child in players_node.get_children():
		child.queue_free()
	sitters.clear()
	players_alive.clear()
	players_setup.clear()
	my_user_id = ""
	_last_sent_position = Vector2.INF
	get_tree().paused = false

func reload_map() -> void:
	if map.get_child_count() > 0:
		return
	var new_map := map_scene.instantiate()
	map.add_child(new_map)

func _get_my_player() -> Node2D:
	if not GameHostBridge.current.online_play:
		return players_node.get_child(0) if players_node.get_child_count() > 0 else null
	var my_sit := int(GameHostBridge.current.my_peer_id)
	return players_node.get_node_or_null(str(my_sit))

func _get_player_by_user_id(user_id: String) -> Node2D:
	## 通过 userID（即 nickname）查找玩家节点。
	for child in players_node.get_children():
		if child.nickname == user_id:
			return child
	return null

func _get_user_position(user_id: String) -> Vector2:
	var player := _get_player_by_user_id(user_id)
	return player.global_position if player != null else Vector2.ZERO

func _on_player_dead(player_id) -> void:
	players_alive.erase(player_id)
	emit_signal("player_dead", player_id)
