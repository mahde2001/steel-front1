extends Node3D

const UNIT_SCRIPT = preload("res://scripts/unit.gd")
const PORT := 2456
const SNAPSHOT_INTERVAL := 0.06
const MAP_LIMIT := 95.0

var net := ENetMultiplayerPeer.new()
var is_server := false
var server_mode := false
var players: Dictionary = {}
var units: Dictionary = {}
var next_unit_id := 1
var selected_ids: Array[int] = []
var local_peer_id := 1
var local_name := "Commander"
var local_color := Color(0.2,0.55,0.95)
var room_capacity := 20
var snapshot_timer := 0.0
var camera: Camera3D
var status_label: Label
var lobby_label: Label
var player_name_input: LineEdit
var server_ip_input: LineEdit
var capacity_option: OptionButton
var unit_option: OptionButton
var lobby_panel: PanelContainer
var lobby_list: ItemList
var camera_dragging := false
var last_pointer := Vector2.ZERO
var camera_target := Vector3.ZERO
var camera_height := 75.0
var rng := RandomNumberGenerator.new()
var used_colors: Array[Color] = []

func _ready() -> void:
    rng.randomize()
    _build_world()
    _build_ui()
    multiplayer.peer_connected.connect(_on_peer_connected)
    multiplayer.peer_disconnected.connect(_on_peer_disconnected)
    multiplayer.connected_to_server.connect(_on_connected)
    multiplayer.connection_failed.connect(func(): _set_status("فشل الاتصال بالخادم."))
    multiplayer.server_disconnected.connect(func(): _set_status("انقطع الاتصال بالخادم."))
    if "--server" in OS.get_cmdline_user_args():
        start_dedicated_server()

func _process(delta: float) -> void:
    if is_server:
        for u in units.values():
            u.server_tick(delta)
        snapshot_timer += delta
        if snapshot_timer >= SNAPSHOT_INTERVAL:
            snapshot_timer = 0.0
            _broadcast_state()

func _build_world() -> void:
    var we := WorldEnvironment.new()
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color(0.10,0.14,0.13)
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.75,0.78,0.7)
    env.ambient_light_energy = 0.9
    we.environment = env
    add_child(we)
    var sun := DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-52,-32,0)
    sun.light_energy = 1.5
    add_child(sun)

    # Large tactical map: terrain, road strips, base pads and cover.
    var ground := MeshInstance3D.new()
    var plane := PlaneMesh.new()
    plane.size = Vector2(220,220)
    ground.mesh = plane
    var gm := StandardMaterial3D.new()
    gm.albedo_color = Color(0.26,0.32,0.23)
    ground.material_override = gm
    add_child(ground)

    _add_flat_box(Vector3(10,0.04,190), Vector3(0,0.03,0), Color(0.22,0.23,0.21))
    _add_flat_box(Vector3(190,0.04,8), Vector3(0,0.04,12), Color(0.22,0.23,0.21))
    for i in range(28):
        var prop := MeshInstance3D.new()
        var b := BoxMesh.new()
        b.size = Vector3(rng.randf_range(2,7),rng.randf_range(1,5),rng.randf_range(2,7))
        prop.mesh = b
        prop.position = Vector3(rng.randf_range(-95,95),b.size.y/2,rng.randf_range(-95,95))
        var pm := StandardMaterial3D.new()
        pm.albedo_color = Color(0.33,0.34,0.29)
        prop.material_override = pm
        add_child(prop)
    _add_flat_box(Vector3(28,0.3,18),Vector3(-68,0.15,-72),Color(0.20,0.34,0.24))
    _add_flat_box(Vector3(28,0.3,18),Vector3(68,0.15,72),Color(0.42,0.20,0.17))

    camera := Camera3D.new()
    camera.position = Vector3(0,camera_height,55)
    camera.rotation_degrees = Vector3(-55,0,0)
    camera.current = true
    camera.fov = 55
    add_child(camera)

func _add_flat_box(size: Vector3, at: Vector3, color: Color) -> void:
    var n := MeshInstance3D.new()
    var m := BoxMesh.new()
    m.size = size
    n.mesh = m
    n.position = at
    var mat := StandardMaterial3D.new()
    mat.albedo_color = color
    n.material_override = mat
    add_child(n)

func _build_ui() -> void:
    var layer := CanvasLayer.new()
    add_child(layer)
    lobby_panel = PanelContainer.new()
    lobby_panel.position = Vector2(14,14)
    lobby_panel.custom_minimum_size = Vector2(390,480)
    layer.add_child(lobby_panel)
    var col := VBoxContainer.new()
    lobby_panel.add_child(col)

    var title := Label.new()
    title.text = "STEEL FRONT 3D  |  ONLINE LOBBY"
    title.add_theme_font_size_override("font_size",21)
    col.add_child(title)

    status_label = Label.new()
    status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    col.add_child(status_label)

    player_name_input = LineEdit.new()
    player_name_input.placeholder_text = "اسم اللاعب"
    player_name_input.text = "Commander"
    col.add_child(player_name_input)

    server_ip_input = LineEdit.new()
    server_ip_input.placeholder_text = "IP الخادم"
    server_ip_input.text = "127.0.0.1"
    col.add_child(server_ip_input)

    capacity_option = OptionButton.new()
    for n in [2,4,6,8,10,12,14,16,18,20]:
        capacity_option.add_item("%d لاعبين (%d ضد %d)" % [n,n/2,n/2],n)
    capacity_option.select(9)
    col.add_child(capacity_option)

    var row := HBoxContainer.new()
    col.add_child(row)
    var create := Button.new()
    create.text = "إنشاء غرفة"
    create.pressed.connect(_host_room)
    row.add_child(create)
    var join := Button.new()
    join.text = "انضمام"
    join.pressed.connect(_join_room)
    row.add_child(join)
    var dedicated := Button.new()
    dedicated.text = "خادم مخصص"
    dedicated.pressed.connect(start_dedicated_server)
    row.add_child(dedicated)

    var room_title := Label.new()
    room_title.text = "قائمة الغرف / اللاعبين"
    col.add_child(room_title)
    lobby_list = ItemList.new()
    lobby_list.custom_minimum_size = Vector2(350,110)
    col.add_child(lobby_list)

    var unit_title := Label.new()
    unit_title.text = "اختيار نوع الوحدة"
    col.add_child(unit_title)
    unit_option = OptionButton.new()
    unit_option.add_item("دبابة",0)
    unit_option.add_item("طائرة مقاتلة",1)
    unit_option.add_item("مروحية",2)
    unit_option.add_item("مشاة",3)
    col.add_child(unit_option)

    var buttons := HBoxContainer.new()
    col.add_child(buttons)
    var spawn_btn := Button.new()
    spawn_btn.text = "إضافة وحدة"
    spawn_btn.pressed.connect(_request_spawn)
    buttons.add_child(spawn_btn)
    var hide_btn := Button.new()
    hide_btn.text = "إخفاء القائمة"
    hide_btn.pressed.connect(func(): lobby_panel.visible = false)
    buttons.add_child(hide_btn)

    var controls := Label.new()
    controls.text = "الكاميرا: اسحب لتحريكها • عجلة/أزرار التكبير • المس وحداتك للاختيار ثم الأرض للتحريك"
    controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    col.add_child(controls)

func _set_status(s: String) -> void:
    if status_label: status_label.text = s

func _host_room() -> void:
    room_capacity = capacity_option.get_selected_id()
    local_name = _clean_name(player_name_input.text)
    var err := net.create_server(PORT,room_capacity)
    if err != OK:
        _set_status("تعذر إنشاء الغرفة: "+str(err))
        return
    multiplayer.multiplayer_peer = net
    is_server = true
    local_peer_id = 1
    _register_player(1,local_name)
    _set_status("الغرفة جاهزة على UDP %d. شارك IP مع أصدقائك." % PORT)

func _join_room() -> void:
    local_name = _clean_name(player_name_input.text)
    var err := net.create_client(server_ip_input.text.strip_edges(),PORT)
    if err != OK:
        _set_status("تعذر بدء الاتصال: "+str(err))
        return
    multiplayer.multiplayer_peer = net
    _set_status("جارٍ الاتصال بالغرفة...")

func start_dedicated_server() -> void:
    room_capacity = 20
    var err := net.create_server(PORT,room_capacity)
    if err != OK:
        _set_status("فشل تشغيل الخادم: "+str(err))
        return
    multiplayer.multiplayer_peer = net
    is_server = true
    _set_status("الخادم المخصص يعمل على UDP %d" % PORT)
    print("STEEL FRONT lobby server listening UDP ",PORT)

func _clean_name(s: String) -> String:
    var v := s.strip_edges()
    if v.is_empty(): v = "Commander"
    return v.substr(0,16)

func _on_connected() -> void:
    local_peer_id = multiplayer.get_unique_id()
    submit_login.rpc_id(1,local_name)

func _on_peer_connected(id: int) -> void:
    if is_server:
        _set_status("اتصال لاعب جديد: "+str(id))

func _on_peer_disconnected(id: int) -> void:
    if is_server:
        players.erase(id)
        for uid in units.keys():
            if units[uid].owner_peer == id:
                units[uid].queue_free()
                units.erase(uid)
        _refresh_lobby()
        _broadcast_state()

@rpc("any_peer","reliable")
func submit_login(player_name: String) -> void:
    if not is_server: return
    var sender := multiplayer.get_remote_sender_id()
    if players.has(sender): return
    if players.size() >= room_capacity: return
    _register_player(sender,_clean_name(player_name))

func _register_player(id: int, pname: String) -> void:
    if players.has(id) or players.size() >= room_capacity: return
    var team := 0 if players.size() < room_capacity/2 else 1
    var color := _pick_unique_color()
    players[id] = {"name":pname,"team":team,"color":color,"units":[]}
    _spawn_unit_for(id,team,color,"tank")
    if id != 1:
        login_accepted.rpc_id(id,id,pname,team,color.to_html())
    _refresh_lobby()
    _broadcast_state()

func _pick_unique_color() -> Color:
    # Random palette with distance check to keep player colors distinguishable.
    var palette: Array[Color] = [
        Color("#e74c3c"),Color("#3498db"),Color("#2ecc71"),Color("#f1c40f"),
        Color("#9b59b6"),Color("#e67e22"),Color("#1abc9c"),Color("#ecf0f1"),
        Color("#e84393"),Color("#95a5a6"),Color("#7f8c8d"),Color("#d35400"),
        Color("#16a085"),Color("#6c5ce7"),Color("#badc58"),Color("#ff7979"),
        Color("#22a6b3"),Color("#be2edd"),Color("#f0932b"),Color("#686de0")
    ]
    var available: Array[Color] = []
    for c in palette:
        var found := false
        for used in used_colors:
            if c.distance_to(used) < 0.45: found = true
        if not found: available.append(c)
    var chosen: Color
    if available.is_empty():
        chosen = Color.from_hsv(rng.randf(),0.85,0.95)
    else:
        chosen = available[rng.randi_range(0,available.size()-1)]
    used_colors.append(chosen)
    return chosen

@rpc("authority","reliable")
func login_accepted(id: int, pname: String, team: int, color_hex: String) -> void:
    local_peer_id = id
    local_color = Color(color_hex)
    _set_status("مرحباً %s — فريقك %d ولونك مميز." % [pname,team+1])

func _spawn_unit_for(owner_id: int, team: int, color: Color, kind: String) -> void:
    var u := Node3D.new()
    u.set_script(UNIT_SCRIPT)
    u.unit_id = next_unit_id
    u.owner_peer = owner_id
    u.owner_name = str(players[owner_id]["name"])
    u.team_color = color
    u.kind = kind
    var idx := int(players[owner_id]["units"].size())
    var side := -1.0 if team == 0 else 1.0
    u.position = Vector3(side*70.0 + rng.randf_range(-8,8),0,side*70.0 + idx*4.0)
    add_child(u)
    units[next_unit_id] = u
    players[owner_id]["units"].append(next_unit_id)
    next_unit_id += 1

@rpc("any_peer","reliable")
func request_spawn(kind_index: int) -> void:
    if not is_server: return
    var sender := multiplayer.get_remote_sender_id()
    if not players.has(sender): return
    if players[sender]["units"].size() >= 6: return
    var kinds := ["tank","fighter","helicopter","infantry"]
    var kind: String = kinds[clampi(kind_index,0,3)]
    _spawn_unit_for(sender,int(players[sender]["team"]),players[sender]["color"],kind)
    _refresh_lobby()
    _broadcast_state()

func _request_spawn() -> void:
    var idx := unit_option.get_selected_id()
    if is_server:
        if players.has(1):
            if players[1]["units"].size() < 6:
                _spawn_unit_for(1,int(players[1]["team"]),players[1]["color"],["tank","fighter","helicopter","infantry"][clampi(idx,0,3)])
                _broadcast_state()
    else:
        request_spawn.rpc_id(1,idx)

@rpc("any_peer","reliable")
func request_move(unit_id: int, target: Vector3) -> void:
    if not is_server: return
    var sender := multiplayer.get_remote_sender_id()
    if not units.has(unit_id): return
    var u: SFUnit = units[unit_id]
    if u.owner_peer != sender: return
    if absf(target.x)>MAP_LIMIT or absf(target.z)>MAP_LIMIT: return
    u.set_destination(target)

func _send_move(uid: int, target: Vector3) -> void:
    if is_server:
        if units.has(uid) and units[uid].owner_peer == 1:
            units[uid].set_destination(target)
    else:
        request_move.rpc_id(1,uid,target)

@rpc("authority","unreliable")
func receive_snapshot(snapshot: Array, lobby: Array) -> void:
    if is_server: return
    var seen := {}
    for d in snapshot:
        var id := int(d["id"])
        seen[id] = true
        if not units.has(id):
            var u := Node3D.new()
            u.set_script(UNIT_SCRIPT)
            u.unit_id = id
            u.owner_peer = int(d["owner"])
            u.owner_name = str(d["name"])
            u.team_color = Color(str(d["color"]))
            u.kind = str(d["kind"])
            add_child(u)
            units[id] = u
        var unit: SFUnit = units[id]
        var target := Vector3(float(d["x"]),float(d["y"]),float(d["z"]))
        unit.position = unit.position.lerp(target,0.65)
        unit.destination = Vector3(float(d["dx"]),float(d["y"]),float(d["dz"]))
        unit.hp = float(d["hp"])
    for old in units.keys():
        if not seen.has(old):
            units[old].queue_free()
            units.erase(old)
    _show_lobby_data(lobby)

func _broadcast_state() -> void:
    if not is_server: return
    var snapshot: Array = []
    for u in units.values(): snapshot.append(u.state_dict())
    var lobby: Array = []
    for id in players.keys():
        lobby.append({"id":id,"name":players[id]["name"],"team":players[id]["team"],"color":players[id]["color"].to_html(),"count":players[id]["units"].size()})
    receive_snapshot.rpc(snapshot,lobby)

func _refresh_lobby() -> void:
    var data: Array = []
    for id in players.keys():
        data.append({"id":id,"name":players[id]["name"],"team":players[id]["team"],"color":players[id]["color"].to_html(),"count":players[id]["units"].size()})
    _show_lobby_data(data)
    _broadcast_state()

func _show_lobby_data(data: Array) -> void:
    if not lobby_list: return
    lobby_list.clear()
    for p in data:
        var side := "أزرق" if int(p["team"]) == 0 else "أحمر"
        lobby_list.add_item("%s | %s | %s | وحدات %d" % [str(p["name"]),side,str(p["color"]),int(p["count"])])

func _request_snapshot() -> void:
    if not is_server:
        ask_snapshot.rpc_id(1)

@rpc("any_peer","reliable")
func ask_snapshot() -> void:
    if is_server: _broadcast_state()

func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseButton:
        if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
            _zoom_camera(-6)
        elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
            _zoom_camera(6)
        elif event.button_index == MOUSE_BUTTON_RIGHT:
            camera_dragging = event.pressed
            last_pointer = event.position
        elif event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
            _handle_world_tap(event.position)
    elif event is InputEventMouseMotion and camera_dragging:
        _pan_camera(event.position-last_pointer)
        last_pointer = event.position
    elif event is InputEventScreenTouch:
        if event.pressed:
            last_pointer = event.position
        else:
            var delta := event.position-last_pointer
            if delta.length() > 30:
                _pan_camera(delta)
            else:
                _handle_world_tap(event.position)
    elif event is InputEventScreenDrag:
        _pan_camera(event.relative)

func _zoom_camera(amount: float) -> void:
    camera_height = clampf(camera_height+amount,28,125)
    camera.position.y = camera_height
    camera.position.z = camera_height*0.78

func _pan_camera(delta: Vector2) -> void:
    var factor := camera_height*0.012
    camera_target.x -= delta.x*factor
    camera_target.z -= delta.y*factor
    camera_target.x = clampf(camera_target.x,-MAP_LIMIT,MAP_LIMIT)
    camera_target.z = clampf(camera_target.z,-MAP_LIMIT,MAP_LIMIT)
    camera.position.x = camera_target.x
    camera.position.z = camera_target.z + camera_height*0.78

func _handle_world_tap(screen_pos: Vector2) -> void:
    var origin := camera.project_ray_origin(screen_pos)
    var dir := camera.project_ray_normal(screen_pos)
    var point = Plane(Vector3.UP,0).intersects_ray(origin,dir)
    if point == null: return
    var found := -1
    var best := 5.0
    for uid in units.keys():
        var u: SFUnit = units[uid]
        if u.owner_peer == local_peer_id:
            var d := Vector2(u.position.x,u.position.z).distance_to(Vector2(point.x,point.z))
            if d < best:
                best = d
                found = uid
    if found != -1:
        for uid in selected_ids:
            if units.has(uid): units[uid].set_selected(false)
        selected_ids.clear()
        selected_ids.append(found)
        units[found].set_selected(true)
        _set_status("تم تحديد الوحدة %d — المس الأرض لتحديد وجهة الحركة." % found)
    elif not selected_ids.is_empty():
        for uid in selected_ids: _send_move(uid,point)
        _set_status("تم إرسال أمر الحركة إلى الخادم.")

func _refresh_player_count() -> void:
    pass
