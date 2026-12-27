extends Node3D
## Gas demo: a city street with steps, an underpass, an alley and parked cars.
##
## Keys: 3 a van drives through, X blast at the crosshair, 1 one canister at the crosshair, 2 launcher volley over the area, C clear,
## T next type (tear gas, smoke, steam, sand), Y next style (anime, fluffy, dusty),
## N day / night, G next viewpoint, H hide HUD.
## Run with `-- --capture=<dir>` to save screenshots and quit.

@onready var nodCamera: Camera3D = $FlyCamera
@onready var nodSun: DirectionalLight3D = $Sun
@onready var nodField: WebGasField = $WebGasField
@onready var nodHud: Label = $Hud/HudLabel
@onready var resEnvironment: Environment = $WorldEnvironment.environment

var resRng := RandomNumberGenerator.new()
var bolNight: bool = false
var intViewpointIndex: int = 0
var strCaptureDir: String = ""
var dicViewpointArray: Array[Dictionary] = [
	{"name": "street", "from": Vector3(-15, 11, 23), "to": Vector3(3, 1.5, -2)},
	{"name": "underpass", "from": Vector3(-1, 9, 27), "to": Vector3(0, 3.5, -8)},
	{"name": "steps", "from": Vector3(-6, 9, 8), "to": Vector3(8, 1, 3)},
	{"name": "eye level", "from": Vector3(-3, 1.7, 15), "to": Vector3(1, 1.7, 0)},
	{"name": "alley", "from": Vector3(-26, 5, 9), "to": Vector3(-16, 1, 0)},
]


func _ready() -> void:
	for strArg in OS.get_cmdline_user_args():
		if strArg.begins_with("--capture="):
			strCaptureDir = strArg.trim_prefix("--capture=")
	resRng.seed = 11
	_build_street()
	_set_night(false)
	_go_to_viewpoint(0)
	if strCaptureDir != "":
		_run_capture()


# ---------------------------------------------------------------------------
# The street
# ---------------------------------------------------------------------------

func _box(vc3Low: Vector3, vc3High: Vector3, colPaint: Color) -> void:
	var nodBody := StaticBody3D.new()
	add_child(nodBody)
	nodBody.position = (vc3Low + vc3High) * 0.5
	var resShape := BoxShape3D.new()
	resShape.size = vc3High - vc3Low
	var nodShape := CollisionShape3D.new()
	nodShape.shape = resShape
	nodBody.add_child(nodShape)
	var resMesh := BoxMesh.new()
	resMesh.size = resShape.size
	var resMaterial := StandardMaterial3D.new()
	resMaterial.albedo_color = colPaint
	resMaterial.roughness = 0.9
	var nodMesh := MeshInstance3D.new()
	nodMesh.mesh = resMesh
	nodMesh.material_override = resMaterial
	nodBody.add_child(nodMesh)


func _build_street() -> void:
	var colRoad := Color(0.3, 0.37, 0.38)
	var colPave := Color(0.46, 0.49, 0.5)
	var colStone := Color(0.5, 0.42, 0.42)
	var colTower := Color(0.32, 0.35, 0.46)
	_box(Vector3(-60, -1, -60), Vector3(60, 0, 60), colRoad)
	_box(Vector3(6, 0, -60), Vector3(11, 0.18, 60), colPave)
	_box(Vector3(-11, 0, -60), Vector3(-8, 0.18, 60), colPave)
	# Wide steps up to a building on the right, with pillars.
	for intStep in 8:
		_box(Vector3(11 + intStep * 0.8, 0, -7), Vector3(18, 0.3 + intStep * 0.3, 15), colStone.lightened(intStep * 0.015))
	_box(Vector3(17.4, 0, -7), Vector3(30, 2.4, 15), colStone)
	_box(Vector3(23, 2.4, -7), Vector3(34, 22, 15), colStone.darkened(0.3))
	for intPillar in 4:
		var fltZ := -5.5 + intPillar * 6.4
		_box(Vector3(18.6, 2.4, fltZ), Vector3(19.8, 11, fltZ + 1.2), Color(0.17, 0.27, 0.27))
	_box(Vector3(18, 11, -7), Vector3(23, 12.5, 15), colStone)
	# Towers around, with an alley on the left.
	_box(Vector3(11, 0, 17), Vector3(30, 30, 34), colTower)
	_box(Vector3(11, 0, -34), Vector3(30, 34, -17), colTower.lightened(0.05))
	_box(Vector3(-32, 0, 3.5), Vector3(-11, 26, 34), colTower)
	_box(Vector3(-32, 0, -34), Vector3(-11, 30, -0.5), colTower.lightened(0.04))
	_box(Vector3(-20, 0, -0.5), Vector3(-19, 2.2, 1.8), colStone)
	# Bridge across the street with an underpass.
	var colBridge := Color(0.16, 0.3, 0.28)
	_box(Vector3(-11, 0, -14), Vector3(-6.5, 6.5, -9), colBridge)
	_box(Vector3(6.5, 0, -14), Vector3(11, 6.5, -9), colBridge)
	_box(Vector3(-11, 5, -14), Vector3(11, 6.8, -9), colBridge)
	_box(Vector3(-11, 6.8, -9.4), Vector3(11, 7.7, -9), colBridge.lightened(0.08))
	# Parked cars and rubble.
	var colCarArray: Array[Color] = [Color(0.25, 0.42, 0.12), Color(0.5, 0.12, 0.1), Color(0.15, 0.25, 0.5), Color(0.55, 0.5, 0.4)]
	for intCar in 5:
		var vc3Car: Vector3 = [Vector3(4.2, 0, 11), Vector3(-6.4, 0, 6.5), Vector3(4.3, 0, -3), Vector3(-6.2, 0, -5.5), Vector3(-6.3, 0, 17)][intCar]
		var colCar := colCarArray[intCar % 4]
		_box(vc3Car + Vector3(-0.9, 0.3, -2.1), vc3Car + Vector3(0.9, 0.95, 2.1), colCar)
		_box(vc3Car + Vector3(-0.8, 0.95, -1.2), vc3Car + Vector3(0.8, 1.5, 0.9), colCar.lightened(0.1))
	for intIndex in 26:
		var vc3Spot := Vector3(resRng.randf_range(-7.0, 9.0), 0.0, resRng.randf_range(-7.0, 20.0))
		_box(vc3Spot, vc3Spot + Vector3(resRng.randf_range(0.2, 0.6), resRng.randf_range(0.1, 0.3), resRng.randf_range(0.2, 0.7)), colPave.lightened(0.1))


# ---------------------------------------------------------------------------
# Canisters
# ---------------------------------------------------------------------------

func throw_canister(vc3From: Vector3, vc3Target: Vector3, fltSeconds: float, fltVolume: float = 1200.0) -> void:
	var nodCanister := WebGasCanister.new()
	nodCanister.fltVolume = fltVolume
	add_child(nodCanister)
	nodCanister.global_position = vc3From
	nodCanister._vc3LastPuff = vc3From
	nodCanister.launch_at(vc3Target, fltSeconds)


func _throw_at_crosshair() -> void:
	var vc3Dir := -nodCamera.global_transform.basis.z
	var objQuery := PhysicsRayQueryParameters3D.create(nodCamera.global_position, nodCamera.global_position + vc3Dir * 120.0)
	var dicHit := get_world_3d().direct_space_state.intersect_ray(objQuery)
	var vc3Target: Vector3 = dicHit["position"] if not dicHit.is_empty() else nodCamera.global_position + vc3Dir * 25.0
	throw_canister(nodCamera.global_position + vc3Dir + Vector3.DOWN * 0.4, vc3Target, clampf(nodCamera.global_position.distance_to(vc3Target) / 24.0, 0.4, 1.8))


func _fire_volley() -> void:
	for vc3Target: Vector3 in [Vector3(1, 0, 9), Vector3(-3, 0, 1), Vector3(3, 0, -6), Vector3(-1, 0, -17), Vector3(13, 1, 4)]:
		throw_canister(Vector3(resRng.randf_range(-3.0, 3.0), 7.0, 34.0), vc3Target + Vector3(resRng.randf_range(-1.0, 1.0), 0, resRng.randf_range(-1.0, 1.0)), 1.1 + resRng.randf() * 0.3 if vc3Target.z > -10.0 else 1.9, 1500.0)
		await get_tree().create_timer(0.22).timeout


## A van that drives down the street and shoves the gas aside.
func _send_van() -> void:
	var nodVan := AnimatableBody3D.new()
	nodVan.sync_to_physics = false
	add_child(nodVan)
	for dicPart: Dictionary in [{"size": Vector3(2.1, 1.5, 5.0), "y": 1.1}, {"size": Vector3(2.0, 0.9, 3.4), "y": 2.2}]:
		var resMesh := BoxMesh.new()
		resMesh.size = dicPart["size"]
		var resMaterial := StandardMaterial3D.new()
		resMaterial.albedo_color = Color(0.85, 0.75, 0.3)
		var nodMesh := MeshInstance3D.new()
		nodMesh.mesh = resMesh
		nodMesh.material_override = resMaterial
		nodMesh.position.y = dicPart["y"]
		nodVan.add_child(nodMesh)
	var nodPusher := WebPusher.new()
	nodPusher.fltRadius = 2.9
	nodPusher.fltWakeSeconds = 1.6
	nodPusher.fltMaxWake = 5.0
	nodPusher.position.y = 1.5
	nodVan.add_child(nodPusher)
	nodVan.global_position = Vector3(-1.2, 0.0, 34.0)
	var objTween := nodVan.create_tween()
	objTween.tween_property(nodVan, "global_position:z", -34.0, 6.5)
	objTween.tween_callback(nodVan.queue_free)


func _blast_at_crosshair() -> void:
	var vc3Dir := -nodCamera.global_transform.basis.z
	# Go off where the crosshair meets gas, otherwise on what it hits.
	for intStep in 160:
		var vc3P := nodCamera.global_position + vc3Dir * (4.0 + intStep * 0.5)
		if nodField.is_in_gas(vc3P):
			WebPusher.explode(self, vc3P + vc3Dir * 2.0, 5.0, 5.0)
			return
	var objQuery := PhysicsRayQueryParameters3D.create(nodCamera.global_position, nodCamera.global_position + vc3Dir * 120.0)
	var dicHit := get_world_3d().direct_space_state.intersect_ray(objQuery)
	if not dicHit.is_empty():
		WebPusher.explode(self, dicHit["position"], 5.0, 5.0)


func _set_night(bolOn: bool) -> void:
	bolNight = bolOn
	nodSun.light_energy = 0.25 if bolOn else 1.0
	nodSun.look_at_from_position(Vector3.ZERO, Vector3(0.42, -0.8, -0.5))
	var resSky := resEnvironment.sky.sky_material as ProceduralSkyMaterial
	resSky.sky_top_color = Color(0.03, 0.04, 0.09) if bolOn else Color(0.35, 0.47, 0.66)
	resSky.sky_horizon_color = Color(0.09, 0.08, 0.14) if bolOn else Color(0.75, 0.7, 0.68)
	resSky.ground_horizon_color = resSky.sky_horizon_color
	resEnvironment.ambient_light_energy = 0.7 if bolOn else 1.6


func _go_to_viewpoint(intIndex: int) -> void:
	intViewpointIndex = intIndex % dicViewpointArray.size()
	nodCamera.look_from(dicViewpointArray[intViewpointIndex]["from"], dicViewpointArray[intViewpointIndex]["to"])


func _unhandled_input(objEvent: InputEvent) -> void:
	if not (objEvent is InputEventKey and objEvent.pressed and not objEvent.echo):
		return
	match objEvent.keycode:
		KEY_1:
			_throw_at_crosshair()
		KEY_2:
			_fire_volley()
		KEY_3:
			_send_van()
		KEY_X:
			_blast_at_crosshair()
		KEY_C:
			nodField.clear_all()
		KEY_T:
			nodField.intType = ((nodField.intType + 1) % 4) as WebGasField.GasType
		KEY_Y:
			nodField.intStyle = ((nodField.intStyle + 1) % 3) as WebGasField.GasStyle
		KEY_N:
			_set_night(not bolNight)
		KEY_G:
			_go_to_viewpoint(intViewpointIndex + 1)
		KEY_H:
			nodHud.visible = not nodHud.visible


func _process(_fltDelta: float) -> void:
	if not nodHud.visible:
		return
	var vc3Cam := nodCamera.global_position
	nodHud.text = "\n".join([
		"WebGas   %d fps   %d of %d releases" % [Engine.get_frames_per_second(), nodField.get_release_count(), WebGasField.intMaxReleases],
		"Type: %s   Style: %s" % [WebGasField.GasType.keys()[nodField.intType].capitalize(), WebGasField.GasStyle.keys()[nodField.intStyle].capitalize()],
		"Camera is %s   view along the street %d%%" % ["IN GAS" if nodField.is_in_gas(vc3Cam) else "in clear air", roundi(WebSight.get_visibility(self, vc3Cam, Vector3(0, 1.6, -8)) * 100.0)],
		"" if TouchControls.is_touch_device() else "1 one canister at the crosshair  2 launcher volley  3 van  X blast  C clear\nT type  Y style  N night  G viewpoint  H hide  Click look  WASD QE fly  Shift fast",
	])


# ---------------------------------------------------------------------------
# Capture mode
# ---------------------------------------------------------------------------

func _run_capture() -> void:
	DirAccess.make_dir_recursive_absolute(strCaptureDir)
	nodHud.visible = false
	$Hud/Crosshair.visible = false
	if not nodField.bolReady:
		await nodField.field_ready
	nodField.release(Vector3(1, 0.4, 3), 1200.0, 100.0)
	for intShot in 4:
		await _run_time([0.5, 1.2, 2.5, 8.0][intShot])
		await _shot("single_%d" % intShot)
	for intView in range(1, dicViewpointArray.size()):
		_go_to_viewpoint(intView)
		await _shot("single_%s" % String(dicViewpointArray[intView]["name"]).replace(" ", "_"))
	for fltZ: float in [9.5, 4.0]:
		nodCamera.look_from(Vector3(0.5, 1.7, fltZ), Vector3(1.0, 1.7, -20.0))
		await _shot("single_inside_%d" % int(fltZ))
	nodField.clear_all()
	_go_to_viewpoint(0)
	_fire_volley()
	await _run_time(1.0)
	await _shot("volley_0")
	for intShot in 3:
		await _run_time([2.0, 3.0, 8.0][intShot])
		await _shot("volley_%d" % (intShot + 1))
	_go_to_viewpoint(1)
	await _shot("volley_underpass")
	_set_night(true)
	await _shot("volley_night")
	_set_night(false)
	for intTypeShot in 4:
		nodField.intType = intTypeShot as WebGasField.GasType
		for intStyleShot in 3:
			nodField.intStyle = intStyleShot as WebGasField.GasStyle
			await _shot("look_%d_%d" % [intTypeShot, intStyleShot])
	print("[WebGas] Capture finished: %s" % strCaptureDir)
	get_tree().quit()


## Game time, whatever the frame rate of the machine taking the pictures.
func _run_time(fltSeconds: float) -> void:
	var fltLeft := fltSeconds
	while fltLeft > 0.0:
		await get_tree().process_frame
		fltLeft -= get_process_delta_time()


func _shot(strName: String) -> void:
	for intFrame in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(strCaptureDir.path_join(strName + ".png"))
	print("[WebGas] Saved %s" % strName)
