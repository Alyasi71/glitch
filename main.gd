extends Node3D

const PORT := 7777
const MAX_PLAYERS := 6

const RECORD_SECONDS := 0.7
const CAPTURE_PULL_FRAMES := 2048
const DOWNSAMPLE_STEP := 3
const WAV_MIX_RATE := 14700

var _players: Dictionary = {}
var _local_peer_id: int = 1
var _codeword: String = ""
var _last_voice_clip_by_peer: Dictionary = {}
var _server_monster_timer: Timer
var _server_codeword_timer: Timer
var _server_codewords := PackedStringArray(["أزرق", "قمر", "مستشفى", "باب", "مفتاح", "ساعة", "ظل", "غرفة"])

var _ui_layer: CanvasLayer
var _menu_panel: PanelContainer
var _ip_input: LineEdit
var _status_label: Label
var _codeword_label: Label
var _ptt_label: Label
var _detector_label: Label

var _capture_bus_idx: int = -1
var _capture_effect: AudioEffectCapture
var _mic_player: AudioStreamPlayer
var _is_recording := false
var _record_frames: PackedVector2Array = PackedVector2Array()
var _record_timer := 0.0

func _ready() -> void:
	_local_peer_id = multiplayer.get_unique_id()
	_build_world()
	_build_ui()
	_setup_audio_capture()
	set_process(true)
	set_physics_process(true)


func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.ambient_light_color = Color(0.08, 0.08, 0.1)
	e.ambient_light_energy = 0.8
	e.fog_enabled = true
	e.fog_density = 0.02
	e.fog_sky_affect = 0.25
	env.environment = e
	add_child(env)
	
	var light := DirectionalLight3D.new()
	light.light_energy = 0.4
	light.rotation_degrees = Vector3(-55, 30, 0)
	add_child(light)
	
	var floor := MeshInstance3D.new()
	var floor_mesh := BoxMesh.new()
	floor_mesh.size = Vector3(60, 1, 60)
	floor.mesh = floor_mesh
	floor.position = Vector3(0, -0.5, 0)
	floor.material_override = _dark_material(Color(0.12, 0.12, 0.14))
	add_child(floor)
	
	_add_wall(Vector3(0, 2, -30), Vector3(60, 4, 1))
	_add_wall(Vector3(0, 2, 30), Vector3(60, 4, 1))
	_add_wall(Vector3(-30, 2, 0), Vector3(1, 4, 60))
	_add_wall(Vector3(30, 2, 0), Vector3(1, 4, 60))
	
	for i in range(6):
		var x := -20 + i * 8
		_add_wall(Vector3(x, 2, -8), Vector3(5.5, 4, 1))
		_add_wall(Vector3(x, 2, 8), Vector3(5.5, 4, 1))
	
	for i in range(6):
		var z := -20 + i * 8
		_add_wall(Vector3(-8, 2, z), Vector3(1, 4, 5.5))
		_add_wall(Vector3(8, 2, z), Vector3(1, 4, 5.5))
	
	var prop := MeshInstance3D.new()
	var prop_mesh := BoxMesh.new()
	prop_mesh.size = Vector3(2, 1, 2)
	prop.mesh = prop_mesh
	prop.position = Vector3(12, 0.5, 12)
	prop.material_override = _dark_material(Color(0.2, 0.18, 0.16))
	add_child(prop)


func _dark_material(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 1.0
	m.metallic = 0.0
	return m


func _add_wall(pos: Vector3, size: Vector3) -> void:
	var wall := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	wall.mesh = mesh
	wall.position = pos
	wall.material_override = _dark_material(Color(0.16, 0.16, 0.18))
	add_child(wall)


func _build_ui() -> void:
	_ui_layer = CanvasLayer.new()
	add_child(_ui_layer)
	
	_menu_panel = PanelContainer.new()
	_menu_panel.anchor_left = 0.02
	_menu_panel.anchor_top = 0.02
	_menu_panel.anchor_right = 0.32
	_menu_panel.anchor_bottom = 0.33
	_menu_panel.offset_left = 0
	_menu_panel.offset_top = 0
	_menu_panel.offset_right = 0
	_menu_panel.offset_bottom = 0
	_ui_layer.add_child(_menu_panel)
	
	var vb := VBoxContainer.new()
	vb.custom_minimum_size = Vector2(360, 220)
	_menu_panel.add_child(vb)
	
	var title := Label.new()
	title.text = "Glitch Prototype"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	
	_ip_input = LineEdit.new()
	_ip_input.placeholder_text = "IP (مثال: 127.0.0.1)"
	_ip_input.text = "127.0.0.1"
	vb.add_child(_ip_input)
	
	var host_btn := Button.new()
	host_btn.text = "Host"
	host_btn.pressed.connect(_on_host_pressed)
	vb.add_child(host_btn)
	
	var join_btn := Button.new()
	join_btn.text = "Join"
	join_btn.pressed.connect(_on_join_pressed)
	vb.add_child(join_btn)
	
	_status_label = Label.new()
	_status_label.text = "جاهز"
	vb.add_child(_status_label)
	
	var hud := VBoxContainer.new()
	hud.anchor_left = 0.02
	hud.anchor_top = 0.36
	hud.anchor_right = 0.55
	hud.anchor_bottom = 0.98
	hud.offset_left = 0
	hud.offset_top = 0
	hud.offset_right = 0
	hud.offset_bottom = 0
	_ui_layer.add_child(hud)
	
	_codeword_label = Label.new()
	_codeword_label.text = "كلمة السر: -"
	hud.add_child(_codeword_label)
	
	_ptt_label = Label.new()
	_ptt_label.text = "V: تسجيل صوت قصير (PTT) | F: كشاف | E: إشارة"
	hud.add_child(_ptt_label)
	
	_detector_label = Label.new()
	_detector_label.text = "كاشف التزييف: -"
	hud.add_child(_detector_label)


func _setup_audio_capture() -> void:
	_mic_player = AudioStreamPlayer.new()
	_mic_player.stream = AudioStreamMicrophone.new()
	add_child(_mic_player)
	
	_capture_bus_idx = _ensure_capture_bus()
	if _capture_bus_idx == -1:
		return
	
	_mic_player.bus = AudioServer.get_bus_name(_capture_bus_idx)
	_capture_effect = AudioServer.get_bus_effect(_capture_bus_idx, 0) as AudioEffectCapture


func _ensure_capture_bus() -> int:
	for i in range(AudioServer.bus_count):
		if AudioServer.get_bus_name(i) == "Capture":
			if AudioServer.get_bus_effect_count(i) == 0:
				AudioServer.add_bus_effect(i, AudioEffectCapture.new(), 0)
			return i
	
	AudioServer.add_bus(AudioServer.bus_count)
	var idx := AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, "Capture")
	AudioServer.set_bus_send(idx, "Master")
	AudioServer.add_bus_effect(idx, AudioEffectCapture.new(), 0)
	return idx


func _on_host_pressed() -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_PLAYERS)
	if err != OK:
		_status_label.text = "فشل استضافة السيرفر"
		return
	
	multiplayer.multiplayer_peer = peer
	_status_label.text = "سيرفر شغال على port %d" % PORT
	_menu_panel.visible = false
	_wire_multiplayer_signals()
	_start_server_systems()
	_spawn_player(1)
	rpc("client_spawn_player", 1)


func _on_join_pressed() -> void:
	var peer := ENetMultiplayerPeer.new()
	var ip := _ip_input.text.strip_edges()
	if ip.is_empty():
		ip = "127.0.0.1"
	var err := peer.create_client(ip, PORT)
	if err != OK:
		_status_label.text = "فشل الاتصال"
		return
	
	multiplayer.multiplayer_peer = peer
	_status_label.text = "جاري الاتصال..."
	_menu_panel.visible = false
	_wire_multiplayer_signals()


func _wire_multiplayer_signals() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func _start_server_systems() -> void:
	if not multiplayer.is_server():
		return
	
	_server_monster_timer = Timer.new()
	_server_monster_timer.one_shot = false
	_server_monster_timer.wait_time = 18.0
	_server_monster_timer.timeout.connect(_server_monster_tick)
	add_child(_server_monster_timer)
	_server_monster_timer.start()
	
	_server_codeword_timer = Timer.new()
	_server_codeword_timer.one_shot = false
	_server_codeword_timer.wait_time = 60.0
	_server_codeword_timer.timeout.connect(_server_rotate_codeword)
	add_child(_server_codeword_timer)
	_server_rotate_codeword()
	_server_codeword_timer.start()


func _on_peer_connected(id: int) -> void:
	if not multiplayer.is_server():
		return
	
	_spawn_player(id)
	rpc("client_spawn_player", id)
	
	for existing_id in _players.keys():
		if int(existing_id) == id:
			continue
		rpc_id(id, "client_spawn_player", int(existing_id))
	
	if not _codeword.is_empty():
		rpc_id(id, "client_set_codeword", _codeword)


func _on_peer_disconnected(id: int) -> void:
	if _players.has(id):
		_players[id].queue_free()
		_players.erase(id)
	rpc("client_despawn_player", id)
	_last_voice_clip_by_peer.erase(id)


func _on_connected_to_server() -> void:
	_status_label.text = "تم الاتصال"


func _on_connection_failed() -> void:
	_status_label.text = "فشل الاتصال"
	_menu_panel.visible = true


func _on_server_disconnected() -> void:
	_status_label.text = "انقطع الاتصال"
	_menu_panel.visible = true


func _spawn_player(peer_id: int) -> void:
	if _players.has(peer_id):
		return
	
	var p := CharacterBody3D.new()
	p.name = str(peer_id)
	p.position = Vector3(randf_range(-6, 6), 1.2, randf_range(-6, 6))
	p.safe_margin = 0.04
	add_child(p)
	_players[peer_id] = p
	
	var col := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.35
	capsule.height = 1.2
	col.shape = capsule
	p.add_child(col)
	
	var mesh := MeshInstance3D.new()
	var cap_mesh := CapsuleMesh.new()
	cap_mesh.radius = 0.35
	cap_mesh.height = 1.2
	mesh.mesh = cap_mesh
	mesh.position = Vector3(0, 0.6, 0)
	mesh.material_override = _dark_material(Color(0.25, 0.23, 0.22))
	p.add_child(mesh)
	
	var flashlight := SpotLight3D.new()
	flashlight.name = "Flashlight"
	flashlight.light_energy = 7.5
	flashlight.range = 18.0
	flashlight.spot_angle = 42.0
	flashlight.visible = false
	flashlight.position = Vector3(0, 1.3, 0)
	p.add_child(flashlight)
	
	if peer_id == multiplayer.get_unique_id():
		_make_local_player(p)


func _make_local_player(p: CharacterBody3D) -> void:
	var pivot := Node3D.new()
	pivot.name = "View"
	p.add_child(pivot)
	pivot.position = Vector3(0, 1.55, 0)
	
	var cam := Camera3D.new()
	cam.name = "Camera"
	cam.current = true
	pivot.add_child(cam)
	
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	var listener := AudioListener3D.new()
	cam.add_child(listener)


@rpc("authority", "reliable")
func client_spawn_player(peer_id: int) -> void:
	_spawn_player(peer_id)


@rpc("authority", "reliable")
func client_despawn_player(peer_id: int) -> void:
	if _players.has(peer_id):
		_players[peer_id].queue_free()
		_players.erase(peer_id)


func _physics_process(delta: float) -> void:
	var local_id := multiplayer.get_unique_id()
	if not _players.has(local_id):
		return
	
	var p := _players[local_id] as CharacterBody3D
	_local_movement(delta, p)
	
	if multiplayer.multiplayer_peer != null:
		rpc_unreliable_id(1, "server_update_transform", p.global_position, p.rotation.y)


func _local_movement(delta: float, p: CharacterBody3D) -> void:
	var view := p.get_node_or_null("View") as Node3D
	if view != null:
		var mouse := Input.get_last_mouse_velocity()
		view.rotation.x = clamp(view.rotation.x - mouse.y * 0.0006, deg_to_rad(-80), deg_to_rad(80))
		p.rotation.y -= mouse.x * 0.0006
	
	var input_dir := Vector2.ZERO
	input_dir.y = Input.get_action_strength("move_forward") - Input.get_action_strength("move_back")
	input_dir.x = Input.get_action_strength("move_right") - Input.get_action_strength("move_left")
	input_dir = input_dir.normalized()
	
	var basis := p.global_transform.basis
	var forward := -basis.z
	var right := basis.x
	var desired := (right * input_dir.x + forward * input_dir.y)
	desired.y = 0
	desired = desired.normalized()
	
	var speed := 5.2
	var vel := p.velocity
	vel.x = desired.x * speed
	vel.z = desired.z * speed
	vel.y += -16.0 * delta
	
	if p.is_on_floor() and Input.is_action_just_pressed("jump"):
		vel.y = 5.5
	
	p.velocity = vel
	p.move_and_slide()
	
	if Input.is_action_just_pressed("flashlight"):
		var fl := p.get_node("Flashlight") as SpotLight3D
		fl.visible = not fl.visible
	
	if Input.is_action_just_pressed("emote") and multiplayer.multiplayer_peer != null:
		rpc_id(1, "server_emote", p.global_position, p.rotation.y)


@rpc("any_peer", "unreliable")
func server_update_transform(pos: Vector3, yaw: float) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	_server_set_transform(sender, pos, yaw)
	for peer_id in multiplayer.get_peers():
		if peer_id == sender:
			continue
		rpc_unreliable_id(peer_id, "client_set_remote_transform", sender, pos, yaw)


func _server_set_transform(peer_id: int, pos: Vector3, yaw: float) -> void:
	if not _players.has(peer_id):
		_spawn_player(peer_id)
	var p := _players[peer_id] as CharacterBody3D
	p.global_position = pos
	p.rotation.y = yaw


@rpc("authority", "unreliable")
func client_set_remote_transform(peer_id: int, pos: Vector3, yaw: float) -> void:
	if peer_id == multiplayer.get_unique_id():
		return
	if not _players.has(peer_id):
		_spawn_player(peer_id)
	var p := _players[peer_id] as CharacterBody3D
	p.global_position = p.global_position.lerp(pos, 0.35)
	p.rotation.y = lerp_angle(p.rotation.y, yaw, 0.35)


func _process(delta: float) -> void:
	_process_ptt(delta)


func _process_ptt(delta: float) -> void:
	if multiplayer.multiplayer_peer == null:
		return
	if _capture_effect == null:
		return
	
	if Input.is_action_just_pressed("ptt") and not _is_recording:
		_record_frames = PackedVector2Array()
		_record_timer = 0.0
		_is_recording = true
		_detector_label.text = "كاشف التزييف: تسجيل..."
		_mic_player.play()
	
	if _is_recording:
		_record_timer += delta
		while _capture_effect.can_get_buffer(CAPTURE_PULL_FRAMES):
			var frames := _capture_effect.get_buffer(CAPTURE_PULL_FRAMES)
			_record_frames.append_array(frames)
			if _record_timer >= RECORD_SECONDS:
				break
		
		if _record_timer >= RECORD_SECONDS or Input.is_action_just_released("ptt"):
			_is_recording = false
			_mic_player.stop()
			var pcm := _frames_to_pcm16_mono(_record_frames, DOWNSAMPLE_STEP)
			if pcm.size() > 0:
				rpc_id(1, "server_submit_voice_clip", multiplayer.get_unique_id(), _players[multiplayer.get_unique_id()].global_position, pcm)
			_detector_label.text = "كاشف التزييف: -"


func _frames_to_pcm16_mono(frames: PackedVector2Array, step: int) -> PackedByteArray:
	var out := PackedByteArray()
	if frames.is_empty():
		return out
	if step < 1:
		step = 1
	
	out.resize(int(ceil(float(frames.size()) / float(step))) * 2)
	var w := 0
	for i in range(0, frames.size(), step):
		var s := frames[i].x
		s = clamp(s, -1.0, 1.0)
		var v := int(round(s * 32767.0))
		if v < 0:
			v = 65536 + v
		out[w] = v & 0xFF
		out[w + 1] = (v >> 8) & 0xFF
		w += 2
	
	out.resize(w)
	return out


func _pcm_to_wav_stream(pcm: PackedByteArray) -> AudioStreamWAV:
	var wav := AudioStreamWAV.new()
	wav.mix_rate = WAV_MIX_RATE
	wav.stereo = false
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	wav.data = pcm
	return wav


@rpc("any_peer", "reliable")
func server_submit_voice_clip(origin_peer_id: int, position: Vector3, pcm: PackedByteArray) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender != origin_peer_id:
		return
	if pcm.size() == 0:
		return
	if pcm.size() > 100000:
		return
	_last_voice_clip_by_peer[origin_peer_id] = pcm
	_play_voice_to_all(origin_peer_id, position, pcm, false)


func _play_voice_to_all(origin_peer_id: int, position: Vector3, pcm: PackedByteArray, is_fake: bool) -> void:
	for peer_id in multiplayer.get_peers():
		rpc_id(peer_id, "client_play_voice_clip", origin_peer_id, position, pcm, is_fake)
	client_play_voice_clip(origin_peer_id, position, pcm, is_fake)


@rpc("authority", "reliable")
func client_play_voice_clip(origin_peer_id: int, position: Vector3, pcm: PackedByteArray, is_fake: bool) -> void:
	var emitter := Node3D.new()
	emitter.global_position = position
	add_child(emitter)
	
	var player := AudioStreamPlayer3D.new()
	player.stream = _pcm_to_wav_stream(pcm)
	player.unit_size = 7.0
	player.max_distance = 22.0
	player.attenuation_filter_cutoff_hz = 1600.0
	emitter.add_child(player)
	player.play()
	
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = 2.0
	t.timeout.connect(func():
		if is_instance_valid(emitter):
			emitter.queue_free()
	)
	add_child(t)
	t.start()
	
	if is_fake:
		var chance := randf()
		var pct := int(round(lerp(55.0, 95.0, chance)))
		_detector_label.text = "كاشف التزييف: %d%% (ممكن مزيف)" % pct
		_show_glitch(position)
	else:
		var chance2 := randf()
		var pct2 := int(round(lerp(0.0, 35.0, chance2)))
		_detector_label.text = "كاشف التزييف: %d%%" % pct2
	
	var reset := Timer.new()
	reset.one_shot = true
	reset.wait_time = 2.5
	reset.timeout.connect(func():
		_detector_label.text = "كاشف التزييف: -"
	)
	add_child(reset)
	reset.start()


func _server_monster_tick() -> void:
	if not multiplayer.is_server():
		return
	var peer_ids := multiplayer.get_peers()
	if peer_ids.is_empty():
		return
	
	var available_clips: Array[int] = []
	for k in _last_voice_clip_by_peer.keys():
		available_clips.append(int(k))
	if available_clips.is_empty():
		return
	
	var target_peer := peer_ids[randi() % peer_ids.size()]
	if not _players.has(target_peer):
		return
	
	var source_peer := available_clips[randi() % available_clips.size()]
	var pcm := _last_voice_clip_by_peer[source_peer] as PackedByteArray
	
	var target_p := _players[target_peer] as CharacterBody3D
	var behind := -target_p.global_transform.basis.z.normalized()
	var pos := target_p.global_position + behind * randf_range(2.5, 6.5) + Vector3(randf_range(-1.5, 1.5), 0.0, randf_range(-1.5, 1.5))
	pos.y = 1.6
	_play_voice_to_all(source_peer, pos, pcm, true)


func _show_glitch(pos: Vector3) -> void:
	var glitch := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.35
	mesh.height = 1.2
	glitch.mesh = mesh
	glitch.global_position = pos + Vector3(0, -0.6, 0)
	
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.6, 0.2, 0.9, 0.85)
	mat.emission_enabled = true
	mat.emission = Color(0.9, 0.2, 1.0)
	mat.emission_energy_multiplier = 2.5
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.2
	glitch.material_override = mat
	add_child(glitch)
	
	var t := Timer.new()
	t.one_shot = true
	t.wait_time = 0.6
	t.timeout.connect(func():
		if is_instance_valid(glitch):
			glitch.queue_free()
	)
	add_child(t)
	t.start()
	
	var flicker := Timer.new()
	flicker.one_shot = false
	flicker.wait_time = 0.06
	flicker.timeout.connect(func():
		if not is_instance_valid(glitch):
			flicker.stop()
			flicker.queue_free()
			return
		glitch.visible = randf() > 0.25
		glitch.scale = Vector3.ONE * randf_range(0.9, 1.15)
	)
	add_child(flicker)
	flicker.start()


func _server_rotate_codeword() -> void:
	if not multiplayer.is_server():
		return
	_codeword = _server_codewords[randi() % _server_codewords.size()]
	rpc("client_set_codeword", _codeword)
	client_set_codeword(_codeword)


@rpc("authority", "reliable")
func client_set_codeword(w: String) -> void:
	_codeword = w
	_codeword_label.text = "كلمة السر: %s" % _codeword


@rpc("any_peer", "reliable")
func server_emote(position: Vector3, yaw: float) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	for peer_id in multiplayer.get_peers():
		rpc_id(peer_id, "client_emote", sender)
	client_emote(sender)


@rpc("authority", "reliable")
func client_emote(peer_id: int) -> void:
	if not _players.has(peer_id):
		return
	var p := _players[peer_id] as CharacterBody3D
	var fl := p.get_node_or_null("Flashlight") as SpotLight3D
	if fl == null:
		return
	var seq := Timer.new()
	seq.one_shot = false
	seq.wait_time = 0.12
	var ticks := 0
	seq.timeout.connect(func():
		if not is_instance_valid(fl):
			seq.stop()
			seq.queue_free()
			return
		fl.visible = not fl.visible
		ticks += 1
		if ticks >= 6:
			seq.stop()
			seq.queue_free()
	)
	add_child(seq)
	seq.start()

