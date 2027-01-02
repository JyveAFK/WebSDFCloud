extends Node3D
## Storm demo: a dust wall rolls toward a small colony on a red planet, with
## lights glowing inside the dust.
##
## Keys: Space start / stop the wall, + / - its speed, M morph to another
## shape, B bake a brand new shape and morph to it, L lightning, X blast in the wall, N day / night,
## R send the wall back, G next viewpoint, H hide HUD. Fly with WASD, Q / E.
## Run with `-- --capture=<dir>` to save screenshots and quit.

@onready var nodCamera: Camera3D = $FlyCamera
@onready var nodSun: DirectionalLight3D = $Sun
@onready var nodClouds: WebCloudRenderer = $WebCloudRenderer
@onready var nodFront: WebCloudFront = $DustFront
@onready var nodHud: Label = $Hud/HudLabel
@onready var resEnvironment: Environment = $WorldEnvironment.environment

const fltStartDistance := 3800.0

var nodLightning: WebCloudLight
var fltNextStrike: float = 4.0
var bolNight: bool = false
var intViewpointIndex: int = 0
var intNextSeed: int = 10
var strCaptureDir: String = ""
var strBakeText: String = ""
var resRng := RandomNumberGenerator.new()
var dicViewpointArray: Array[Dictionary] = [
	{"name": "colony", "from": Vector3(-560, 210, 760), "to": Vector3(350, 330, -1500)},
	{"name": "from the ground", "from": Vector3(60, 14, 420), "to": Vector3(0, 260, -1500)},
	{"name": "along the wall", "from": Vector3(-4600, 700, -900), "to": Vector3(1500, 800, -4200)},
	{"name": "above", "from": Vector3(-1500, 3600, 800), "to": Vector3(300, 700, -4200)},
]


func _ready() -> void:
	for strArg in OS.get_cmdline_user_args():
		if strArg.begins_with("--capture="):
			strCaptureDir = strArg.trim_prefix("--capture=")
	resRng.seed = 7
	_build_ground()
	_build_colony()
	_build_dust_lights()
	_set_night(false)
	_send_back()
	_go_to_viewpoint(0)
	nodFront.bake_progress.connect(func(strStage: String, fltProgress: float) -> void: strBakeText = "" if strStage == "Done" else "Baking: %s %d%%" % [strStage, roundi(fltProgress * 100.0)])
	if not nodClouds.bolReady:
		await nodClouds.ready_to_render
	if strCaptureDir != "":
		_run_capture()


func _material(colAlbedo: Color, fltRoughness: float = 0.9, colGlow: Color = Color.BLACK) -> StandardMaterial3D:
	var resMaterial := StandardMaterial3D.new()
	resMaterial.albedo_color = colAlbedo
	resMaterial.roughness = fltRoughness
	if colGlow != Color.BLACK:
		resMaterial.emission_enabled = true
		resMaterial.emission = colGlow
		resMaterial.emission_energy_multiplier = 2.0
	return resMaterial


func _add_mesh(resMesh: Mesh, resMaterial: Material, vc3Position: Vector3, nodParent: Node3D = self) -> MeshInstance3D:
	var nodMesh := MeshInstance3D.new()
	nodMesh.mesh = resMesh
	nodMesh.material_override = resMaterial
	nodParent.add_child(nodMesh)
	nodMesh.position = vc3Position
	return nodMesh


func _build_ground() -> void:
	var resNoise := FastNoiseLite.new()
	resNoise.frequency = 1.0 / 900.0
	resNoise.fractal_octaves = 4
	var resTool := SurfaceTool.new()
	resTool.begin(Mesh.PRIMITIVE_TRIANGLES)
	const intCells := 160
	const fltSize := 24000.0
	for intZ in intCells + 1:
		for intX in intCells + 1:
			var fltX := (float(intX) / intCells - 0.5) * fltSize
			var fltZ := (float(intZ) / intCells - 0.5) * fltSize - 3000.0
			# Flat where the colony stands, gentle dunes elsewhere.
			var fltAway := smoothstep(500.0, 1300.0, Vector2(fltX, fltZ).length())
			resTool.set_uv(Vector2(fltX, fltZ) * 0.001)
			resTool.add_vertex(Vector3(fltX, (resNoise.get_noise_2d(fltX, fltZ) * 90.0 - 10.0) * fltAway, fltZ))
	for intZ in intCells:
		for intX in intCells:
			var intA := intZ * (intCells + 1) + intX
			for intIndex: int in [intA, intA + 1, intA + intCells + 1, intA + 1, intA + intCells + 2, intA + intCells + 1]:
				resTool.add_index(intIndex)
	resTool.generate_normals()
	var nodGround := _add_mesh(resTool.commit(), _material(Color(0.5, 0.23, 0.15), 1.0), Vector3.ZERO)
	nodGround.name = "Ground"


func _build_colony() -> void:
	var nodColony := Node3D.new()
	nodColony.name = "Colony"
	add_child(nodColony)
	var resDome := _material(Color(0.62, 0.65, 0.7), 0.35)
	var resHut := _material(Color(0.45, 0.46, 0.5), 0.6)
	var resLamp := _material(Color(1.0, 0.8, 0.5), 0.5, Color(1.0, 0.72, 0.38))
	for intIndex in 90:
		var vc2Spot := Vector2(resRng.randf_range(-420.0, 420.0), resRng.randf_range(-330.0, 330.0))
		if intIndex % 5 == 0:
			var resSphere := SphereMesh.new()
			resSphere.radius = resRng.randf_range(14.0, 48.0)
			resSphere.height = resSphere.radius * 1.3
			_add_mesh(resSphere, resDome, Vector3(vc2Spot.x, 0.0, vc2Spot.y), nodColony)
		else:
			var resBox := BoxMesh.new()
			resBox.size = Vector3(resRng.randf_range(10.0, 34.0), resRng.randf_range(5.0, 13.0), resRng.randf_range(8.0, 22.0))
			_add_mesh(resBox, resHut, Vector3(vc2Spot.x, resBox.size.y * 0.5, vc2Spot.y), nodColony)
			if intIndex % 2 == 0:
				var resBulb := SphereMesh.new()
				resBulb.radius = 1.6
				resBulb.height = 3.2
				_add_mesh(resBulb, resLamp, Vector3(vc2Spot.x + resBox.size.x * 0.5, 9.0, vc2Spot.y + resBox.size.z * 0.6), nodColony)
	for fltX: float in [-150.0, 40.0, 230.0]:
		var resMast := CylinderMesh.new()
		resMast.top_radius = 1.5
		resMast.bottom_radius = 5.0
		resMast.height = 120.0
		_add_mesh(resMast, resHut, Vector3(fltX, 60.0, -90.0 + fltX * 0.3), nodColony)
	# Colony lights: they light the huts now and glow in the dust once it arrives.
	for vc3Spot: Vector3 in [Vector3(-190, 45, 40), Vector3(170, 45, -60)]:
		_add_light(nodColony, vc3Spot, Color(1.0, 0.7, 0.4), 3.0, 1.0, 420.0, 330.0)


## Lights riding inside the wall: two warm ones, a red one low down, lightning.
func _build_dust_lights() -> void:
	_add_light(nodFront, Vector3(-250, 700, 120), Color(1.0, 0.6, 0.32), 6.0, 0.35, 2200.0, 900.0)
	_add_light(nodFront, Vector3(1500, 380, 200), Color(0.75, 0.8, 1.0), 4.0, 0.25, 1800.0, 700.0)
	_add_light(nodFront, Vector3(-1500, 160, 100), Color(1.0, 0.16, 0.1), 5.0, 0.5, 1500.0, 600.0)
	nodLightning = _add_light(nodFront, Vector3(700, 1100, 250), Color(0.75, 0.82, 1.0), 0.0, 0.25, 4000.0, 2500.0)
	nodLightning.fltFogCoreSize = 140.0


func _add_light(nodParent: Node3D, vc3Spot: Vector3, colLight: Color, fltEnergy: float, fltFogEnergy: float, fltFogRange: float, fltMeshRange: float) -> WebCloudLight:
	var nodLight := WebCloudLight.new()
	nodLight.light_color = colLight
	nodLight.light_energy = fltEnergy
	nodLight.omni_range = fltMeshRange
	nodLight.fltFogEnergy = fltFogEnergy
	nodLight.fltFogRange = fltFogRange
	nodParent.add_child(nodLight)
	nodLight.position = vc3Spot
	return nodLight


# ---------------------------------------------------------------------------

func _strike() -> void:
	nodLightning.position = Vector3(resRng.randf_range(-2600.0, 2600.0), resRng.randf_range(600.0, 1500.0), resRng.randf_range(100.0, 500.0))
	nodLightning.flash(22.0, 0.45)


func _set_night(bolOn: bool) -> void:
	bolNight = bolOn
	nodSun.light_energy = 0.1 if bolOn else 1.0
	nodSun.look_at_from_position(Vector3.ZERO, Vector3(-0.75, -0.42, -0.35) if not bolOn else Vector3(0.3, -0.5, -0.5))
	var resSky := resEnvironment.sky.sky_material as ProceduralSkyMaterial
	resSky.sky_top_color = Color(0.05, 0.06, 0.1) if bolOn else Color(0.47, 0.55, 0.67)
	resSky.sky_horizon_color = Color(0.1, 0.1, 0.14) if bolOn else Color(0.78, 0.72, 0.7)
	resSky.ground_horizon_color = resSky.sky_horizon_color
	resSky.ground_bottom_color = resSky.sky_horizon_color.darkened(0.4)
	resEnvironment.ambient_light_energy = 0.35 if bolOn else 0.8


func _send_back() -> void:
	nodFront.position = Vector3(0.0, 0.0, -fltStartDistance)


func _go_to_viewpoint(intIndex: int) -> void:
	intViewpointIndex = intIndex % dicViewpointArray.size()
	var dicView := dicViewpointArray[intViewpointIndex]
	nodCamera.look_from(dicView["from"], dicView["to"])
	nodClouds.reset_history()


func _unhandled_input(objEvent: InputEvent) -> void:
	if not (objEvent is InputEventKey and objEvent.pressed and not objEvent.echo):
		return
	match objEvent.keycode:
		KEY_SPACE:
			nodFront.bolMoving = not nodFront.bolMoving
		KEY_EQUAL, KEY_KP_ADD:
			nodFront.fltSpeed = minf(nodFront.fltSpeed * 1.5, 500.0)
		KEY_MINUS, KEY_KP_SUBTRACT:
			nodFront.fltSpeed = maxf(nodFront.fltSpeed / 1.5, 5.0)
		KEY_M:
			nodFront.morph_to(nodFront.resMorphDataArray[1] if nodFront.resFrontData == nodFront.resMorphDataArray[0] else nodFront.resMorphDataArray[0], 12.0)
		KEY_B:
			intNextSeed += 1
			nodFront.bake_and_morph(intNextSeed, 12.0)
		KEY_X:
			# On the face of the wall, where the camera is looking.
			var vc3Look := -nodCamera.global_transform.basis.z
			var fltT := 100.0
			while fltT < 9000.0 and nodClouds.get_cloud_distance(nodCamera.global_position + vc3Look * fltT) > 0.0:
				fltT += 40.0
			WebPusher.explode(self, nodCamera.global_position + vc3Look * (fltT + 100.0), 450.0, 9.0)
		KEY_L:
			_strike()
		KEY_N:
			_set_night(not bolNight)
		KEY_Y:
			nodClouds.intStyle = ((nodClouds.intStyle + 1) % 3) as WebCloudRenderer.CloudStyle
		KEY_R:
			_send_back()
		KEY_G:
			_go_to_viewpoint(intViewpointIndex + 1)
		KEY_H:
			nodHud.visible = not nodHud.visible


func _process(fltDelta: float) -> void:
	if strCaptureDir == "":
		fltNextStrike -= fltDelta
		if fltNextStrike <= 0.0:
			fltNextStrike = resRng.randf_range(2.5, 8.0)
			_strike()
	if not nodHud.visible:
		return
	if not nodClouds.bolReady or not nodFront.bolReady:
		nodHud.text = "WebClouds storm: preparing...  %s" % strBakeText
		return
	nodHud.text = "\n".join([
		"WebClouds storm   %d fps   cloud pass %dx%d   %s" % [Engine.get_frames_per_second(), nodClouds.vc2iCloudSize.x, nodClouds.vc2iCloudSize.y, nodClouds.describe_pace()],
		"Wall %s at %.0f m/s   dust %.0f m from camera   engulfed %.0f%%   morph %.0f%%   %s" % ["moving" if nodFront.bolMoving else "stopped", nodFront.fltSpeed, nodClouds.get_cloud_distance(nodCamera.global_position), nodFront.fltEngulfed * 100.0, nodFront.fltMorph * 100.0, strBakeText],
		"" if TouchControls.is_touch_device() else "Space start/stop  +/- speed  M morph  B new shape  L lightning  X blast  N night\nY style  R send back  G viewpoint  I hold fps  H hide  Click look  WASD QE fly  Shift fast",
	])


# ---------------------------------------------------------------------------
# Capture mode
# ---------------------------------------------------------------------------

func _run_capture() -> void:
	DirAccess.make_dir_recursive_absolute(strCaptureDir)
	nodHud.visible = false
	nodClouds.skip_fade()
	nodFront.bolMoving = false
	for intIndex in dicViewpointArray.size():
		_go_to_viewpoint(intIndex)
		await _shot("day_%d_%s" % [intIndex, String(dicViewpointArray[intIndex]["name"]).replace(" ", "_")], 14)
	_set_night(true)
	_go_to_viewpoint(0)
	await _shot("night_colony", 14)
	# Close to the warm light in the wall.
	nodCamera.look_from(Vector3(-500, 560, -2400), Vector3(-250, 700, -3900))
	nodClouds.reset_history()
	await _shot("night_close", 14)
	# A flash must be sharp on its first frame and gone right after.
	_go_to_viewpoint(0)
	await _wait_frames(8)
	nodLightning.light_energy = 22.0
	await _shot("flash_frame_1", 2)
	nodLightning.light_energy = 0.0
	await _shot("flash_after", 2)
	_set_night(false)
	# Wall arriving, then over the colony.
	nodFront.position.z = -1500.0
	nodClouds.reset_history()
	await _shot("arriving", 14)
	nodFront.position.z = 1000.0
	_go_to_viewpoint(1)
	await _wait_frames(10)
	print("[WebClouds] Engulfed: %.2f, density %.2f, distance %.0f m" % [nodFront.fltEngulfed, nodClouds.get_cloud_density(nodCamera.global_position), nodClouds.get_cloud_distance(nodCamera.global_position)])
	await _shot("engulfed", 10)
	print("[WebClouds] Capture finished: %s" % strCaptureDir)
	get_tree().quit()


func _wait_frames(intCount: int) -> void:
	for intIndex in intCount:
		await get_tree().process_frame


func _shot(strName: String, intFrames: int) -> void:
	await _wait_frames(intFrames)
	await RenderingServer.frame_post_draw
	var strPath := strCaptureDir.path_join(strName + ".png")
	get_viewport().get_texture().get_image().save_png(strPath)
	print("[WebClouds] Saved %s" % strPath)
