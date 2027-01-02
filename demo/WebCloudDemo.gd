extends Node3D
## WebClouds demo: fly through the clouds and check how meshes sit in front of,
## inside and behind them.
##
## Keys: 1/2/3 quality, Y style (anime, fluffy, dusty), R resolution scale, T temporal on/off, Z soft/hard depth,
## V escort ship on/off, F debug view, K SDF skipping on/off, O cloud shadows, arrows = sun,
## H hide HUD, G next viewpoint, P freighter on/off (it ploughs through the clouds),
## X blast at the crosshair, L repeating sky on/off,
## C cloud type (cumulus, stratocumulus, altocumulus, storm sky).
## Run with `-- --capture=<dir>` to save a set of screenshots and quit.

@onready var nodCamera: Camera3D = $FlyCamera
@onready var nodSun: DirectionalLight3D = $Sun
@onready var nodClouds: WebCloudRenderer = $WebCloudRenderer
@onready var nodHud: Label = $Hud/HudLabel

var fltSunAzimuth: float = 0.9
var fltSunElevation: float = 0.45
var fltScaleArray: PackedFloat32Array = PackedFloat32Array([0.35, 0.5, 0.75, 1.0])
var intScaleIndex: int = 2
var intDebugView: int = 0
var nodEscort: Node3D
var nodFreighter: Node3D
var vc3FreighterCentre: Vector3
var fltFreighterAngle: float = 0.0
const fltFreighterCircle := 800.0
var fltCumulusFreighterY: float = 0.0
## In the order of WebCloudData.CloudType.
var strTypePathArray: Array[String] = [
	"res://web_clouds/baked/web_cloud_data.res",
	"res://web_clouds/baked/web_cloud_stratocumulus.res",
	"res://web_clouds/baked/web_cloud_altocumulus.res",
	"res://web_clouds/baked/web_cloud_cumulonimbus.res",
]
var dicViewpointArray: Array[Dictionary] = []
var intViewpointIndex: int = 0
var strCaptureDir: String = ""
var fltFrameMsec: float = 0.0


func _ready() -> void:
	for strArg in OS.get_cmdline_user_args():
		if strArg.begins_with("--capture="):
			strCaptureDir = strArg.trim_prefix("--capture=")
	_apply_sun()
	nodHud.text = "WebClouds: preparing cloud data..."
	if not nodClouds.bolReady:
		await nodClouds.ready_to_render
	_place_scene()
	if strCaptureDir != "":
		_run_capture()


# ---------------------------------------------------------------------------
# Scene setup: start viewpoint and test ships placed from the cloud SDF.
# ---------------------------------------------------------------------------

func _place_scene() -> void:
	var resData := nodClouds.resCloudData
	var vc3Start := _find_clear_spot(resData, 2300.0, 500.0, 1100.0)
	var vc3Toward := _nearest_cloud_direction(resData, vc3Start)
	nodCamera.look_from(vc3Start, vc3Start + vc3Toward * 1000.0 + Vector3(0.0, -120.0, 0.0))
	print("[WebClouds] Start viewpoint %s, cloud distance %.0f m" % [vc3Start, resData.get_signed_distance(vc3Start)])

	# Each test ship gets its own ray from the camera (slightly off-centre so the
	# escort does not hide it) and is placed relative to where that ray meets cloud.
	var vc3Dir := -nodCamera.global_transform.basis.z
	var vc3Right := nodCamera.global_transform.basis.x
	var vc3DirRight := (vc3Dir + vc3Right * 0.3 + Vector3.UP * 0.04).normalized()
	var fltEntryRight := _march_until(resData, vc3Start, vc3DirRight, 0.0, true)
	var fltExitRight := _march_until(resData, vc3Start, vc3DirRight, fltEntryRight + 50.0, false)
	print("[WebClouds] Test ray: right entry %.0f m, right exit %.0f m" % [fltEntryRight, fltExitRight])
	# In clear air in front of the cloud.
	_add_ship(vc3Start + vc3Dir * fltEntryRight * 0.5 + vc3Right * 20.0, vc3Right, 1.0, Color(0.75, 0.3, 0.25))
	# Depth ladder: four ships fanned to the left, each placed relative to where
	# its own ray meets the cloud: 60 m in front, then 30, 90 and 250 m inside.
	var fltLadderArray := PackedFloat32Array([-60.0, 30.0, 90.0, 250.0])
	for intRung in fltLadderArray.size():
		var vc3RungDir := (vc3Dir - vc3Right * (0.12 + 0.075 * intRung) + Vector3.UP * 0.05).normalized()
		var fltRungEntry := _march_until(resData, vc3Start, vc3RungDir, 0.0, true)
		_add_ship(vc3Start + vc3RungDir * (fltRungEntry + fltLadderArray[intRung]), vc3Right, 1.6, Color(0.55, 0.6, 0.68))
		print("[WebClouds] Ladder ship %d: %+.0f m relative to cloud entry at %.0f m" % [intRung, fltLadderArray[intRung], fltRungEntry])
	# Behind the cloud (should be hidden or deeply fogged).
	_add_ship(vc3Start + vc3DirRight * (fltExitRight + 250.0), vc3Right, 3.0, Color(0.3, 0.7, 0.35))
	var fltEntry := _march_until(resData, vc3Start, vc3Dir, 0.0, true)
	# Escort that follows the camera, to watch it fog in and out as you fly.
	# A large deck below the clouds so cloud shadows have something to land on.
	var nodDeck := MeshInstance3D.new()
	var resDeckMesh := BoxMesh.new()
	resDeckMesh.size = Vector3(6000.0, 40.0, 6000.0)
	nodDeck.mesh = resDeckMesh
	var resDeckMat := StandardMaterial3D.new()
	resDeckMat.albedo_color = Color(0.45, 0.55, 0.35)
	resDeckMat.roughness = 0.9
	nodDeck.material_override = resDeckMat
	nodDeck.name = "TestDeck"
	add_child(nodDeck)
	nodDeck.global_position = Vector3(vc3Start.x, 200.0, vc3Start.z)
	_add_freighter(vc3Start, vc3Toward)
	nodEscort = _make_ship(0.6, Color(0.9, 0.75, 0.2))
	nodCamera.add_child(nodEscort)
	nodEscort.position = Vector3(14.0, -9.0, -70.0)
	nodEscort.rotation = Vector3(0.0, 0.0, 0.0)

	dicViewpointArray = [
		{"name": "start", "from": vc3Start, "to": vc3Start + vc3Toward * 1000.0 + Vector3(0.0, -120.0, 0.0)},
		{"name": "toward the sun", "from": vc3Start, "to": vc3Start + _sun_dir() * Vector3(1.0, 0.0, 1.0) * 1000.0 + Vector3(0.0, 120.0, 0.0)},
		{"name": "above the tops", "from": Vector3(vc3Start.x, 7800.0, vc3Start.z), "to": Vector3(vc3Start.x + 6000.0, 4500.0, vc3Start.z + 3000.0)},
		{"name": "under the base", "from": Vector3(vc3Start.x, 500.0, vc3Start.z), "to": Vector3(vc3Start.x + 3000.0, 2200.0, vc3Start.z - 1000.0)},
		{"name": "inside a cloud", "from": vc3Start + vc3Dir * (fltEntry + 150.0), "to": vc3Start + vc3Dir * (fltEntry + 1150.0)},
		{"name": "deck below", "from": Vector3(vc3Start.x - 2500.0, 900.0, vc3Start.z - 2500.0), "to": Vector3(vc3Start.x, 200.0, vc3Start.z)},
	]


func _find_clear_spot(resData: WebCloudData, fltAltitude: float, fltMinDist: float, fltMaxDist: float) -> Vector3:
	var vc3Best := Vector3(1000.0, fltAltitude, 1000.0)
	for intZ in 40:
		for intX in 40:
			var vc3P := Vector3((intX + 0.5) / 40.0 * resData.fltTileSize, fltAltitude, (intZ + 0.5) / 40.0 * resData.fltTileSize)
			var fltDist := resData.get_signed_distance(vc3P)
			if fltDist > fltMinDist and fltDist < fltMaxDist:
				return vc3P
	return vc3Best


func _nearest_cloud_direction(resData: WebCloudData, vc3From: Vector3) -> Vector3:
	var vc3Best := Vector3.FORWARD
	var fltBestDist := INF
	for intAngle in 32:
		var fltA := intAngle / 32.0 * TAU
		var vc3Dir := Vector3(cos(fltA), 0.0, sin(fltA))
		var fltHit := _march_until(resData, vc3From, vc3Dir, 0.0, true)
		if fltHit < fltBestDist:
			fltBestDist = fltHit
			vc3Best = vc3Dir
	return vc3Best


## Distance along a ray until it enters (bolEnter) or leaves cloud. Uses the SDF
## to take big steps, the same way the shader does.
func _march_until(resData: WebCloudData, vc3From: Vector3, vc3Dir: Vector3, fltStart: float, bolEnter: bool) -> float:
	var fltT := fltStart
	for intStep in 400:
		var fltDist := resData.get_signed_distance(vc3From + vc3Dir * fltT)
		if bolEnter and fltDist < 0.0:
			return fltT
		if not bolEnter and fltDist > 0.0:
			return fltT
		fltT += maxf(absf(fltDist) * 0.8, 25.0)
		if fltT > 20000.0:
			break
	return fltT


func _add_ship(vc3Pos: Vector3, vc3Forward: Vector3, fltScale: float, colHull: Color) -> void:
	var nodShip := _make_ship(fltScale, colHull)
	add_child(nodShip)
	nodShip.global_position = vc3Pos
	nodShip.look_at(vc3Pos + vc3Forward, Vector3.UP)


## A big ship that circles through the clouds ahead, shoving them aside.
func _add_freighter(vc3Start: Vector3, vc3Toward: Vector3) -> void:
	nodFreighter = _make_ship(3.2, Color(0.72, 0.36, 0.24))
	add_child(nodFreighter)
	# The near side of its circle runs just inside the face of the nearest cloud.
	var fltFace := _march_until(nodClouds.resCloudData, vc3Start, vc3Toward, 0.0, true)
	vc3FreighterCentre = vc3Start + vc3Toward * (fltFace + fltFreighterCircle + 150.0) + Vector3(0.0, -60.0, 0.0)
	fltCumulusFreighterY = vc3FreighterCentre.y
	# Start a little before that near side.
	fltFreighterAngle = atan2(-vc3Toward.z, -vc3Toward.x) - 0.9
	var nodPusher := WebPusher.new()
	nodPusher.fltRadius = 220.0
	nodPusher.fltWakeSeconds = 5.0
	nodPusher.fltMaxWake = 7.0
	nodFreighter.add_child(nodPusher)
	_move_freighter(0.0)


func _move_freighter(fltDelta: float) -> void:
	if nodFreighter == null:
		return
	fltFreighterAngle += fltDelta * 0.1
	var vc3Out := Vector3(cos(fltFreighterAngle), 0.0, sin(fltFreighterAngle))
	# Absolute cloud position, less whatever the floating origin has moved.
	nodFreighter.global_position = vc3FreighterCentre + vc3Out * fltFreighterCircle - nodClouds.vc3WorldOffset
	nodFreighter.look_at(nodFreighter.global_position + vc3Out.cross(Vector3.DOWN), Vector3.UP)


## The clouds have moved: rise out if one landed on the camera.
func _rise_clear() -> void:
	while nodClouds.get_cloud_distance(nodCamera.global_position) < 150.0 and nodCamera.global_position.y < 9000.0:
		nodCamera.global_position.y += 100.0


func _change_type(intType: int) -> void:
	await nodClouds.change_clouds(load(strTypePathArray[intType]))
	# Keep the freighter in the cloud: half sunk in the top of the layer.
	if nodFreighter:
		vc3FreighterCentre.y = [fltCumulusFreighterY, 1330.0, 4560.0, fltCumulusFreighterY][nodClouds.resCloudData.intType]
	_rise_clear()


func _blast_at_crosshair() -> void:
	var vc3From := nodCamera.global_position
	var vc3Dir := -nodCamera.global_transform.basis.z
	var fltT := 60.0
	while fltT < 12000.0:
		var fltDistance := nodClouds.get_cloud_distance(vc3From + vc3Dir * fltT)
		if fltDistance < 0.0:
			break
		fltT += maxf(fltDistance * 0.45, 30.0)
	WebPusher.explode(self, vc3From + vc3Dir * (fltT + 120.0), clampf(fltT * 0.22, 180.0, 700.0), 9.0)


func _make_ship(fltScale: float, colHull: Color) -> Node3D:
	var nodShip := Node3D.new()
	var resHull := StandardMaterial3D.new()
	resHull.albedo_color = colHull
	resHull.metallic = 0.4
	resHull.roughness = 0.5
	var resGlow := StandardMaterial3D.new()
	resGlow.albedo_color = Color(0.4, 0.8, 1.0)
	resGlow.emission_enabled = true
	resGlow.emission = Color(0.4, 0.8, 1.0)
	resGlow.emission_energy_multiplier = 3.0
	var dicPartArray: Array[Dictionary] = [
		{"size": Vector3(16, 7, 60), "pos": Vector3(0, 0, 0), "mat": resHull},
		{"size": Vector3(8, 6, 14), "pos": Vector3(0, 6, 10), "mat": resHull},
		{"size": Vector3(44, 1.5, 14), "pos": Vector3(0, -1, 12), "mat": resHull},
		{"size": Vector3(10, 4, 2), "pos": Vector3(0, 0, 31), "mat": resGlow},
	]
	for dicPart in dicPartArray:
		var nodPart := MeshInstance3D.new()
		var resBox := BoxMesh.new()
		resBox.size = dicPart["size"] * fltScale
		nodPart.mesh = resBox
		nodPart.material_override = dicPart["mat"]
		nodPart.position = dicPart["pos"] * fltScale
		nodShip.add_child(nodPart)
	return nodShip


# ---------------------------------------------------------------------------
# Controls and HUD
# ---------------------------------------------------------------------------

func _unhandled_input(objEvent: InputEvent) -> void:
	if not (objEvent is InputEventKey and objEvent.pressed and not objEvent.echo):
		return
	match objEvent.keycode:
		KEY_1:
			nodClouds.intQuality = WebCloudRenderer.Quality.LOW
		KEY_2:
			nodClouds.intQuality = WebCloudRenderer.Quality.MEDIUM
		KEY_3:
			nodClouds.intQuality = WebCloudRenderer.Quality.HIGH
		KEY_R:
			intScaleIndex = (intScaleIndex + 1) % fltScaleArray.size()
			nodClouds.fltResolutionScale = fltScaleArray[intScaleIndex]
		KEY_T:
			nodClouds.bolTemporal = not nodClouds.bolTemporal
		KEY_Z:
			nodClouds.bolSoftDepth = not nodClouds.bolSoftDepth
		KEY_V:
			if nodEscort:
				nodEscort.visible = not nodEscort.visible
		KEY_F:
			intDebugView = (intDebugView + 1) % 4
			_set_debug_view(intDebugView)
		KEY_P:
			if nodFreighter:
				nodFreighter.visible = not nodFreighter.visible
		KEY_X:
			_blast_at_crosshair()
		KEY_H:
			nodHud.visible = not nodHud.visible
		KEY_O:
			nodClouds.bolCloudShadows = not nodClouds.bolCloudShadows
		KEY_Y:
			nodClouds.intStyle = ((nodClouds.intStyle + 1) % 3) as WebCloudRenderer.CloudStyle
		KEY_C:
			_change_type((nodClouds.resCloudData.intType + 1) % strTypePathArray.size())
		KEY_L:
			nodClouds.bolNoRepeat = not nodClouds.bolNoRepeat
			_rise_clear()
		KEY_K:
			nodClouds.bolUseSdf = not nodClouds.bolUseSdf
		KEY_G:
			_go_to_viewpoint((intViewpointIndex + 1) % maxi(dicViewpointArray.size(), 1))


## 0 = off, 1 = cloud depth, 2 = mesh visibility, 3 = march step heatmap.
func _set_debug_view(intView: int) -> void:
	nodClouds.bolDebugSteps = intView == 3
	nodClouds.reset_history()
	var nodComposite := nodClouds.get_node_or_null("CloudComposite") as MeshInstance3D
	if nodComposite:
		(nodComposite.material_override as ShaderMaterial).set_shader_parameter("intDebugView", intView if intView < 3 else 0)


func _go_to_viewpoint(intIndex: int) -> void:
	if dicViewpointArray.is_empty():
		return
	intViewpointIndex = intIndex
	var dicView := dicViewpointArray[intIndex]
	# Viewpoints are stored in absolute (cloud) space: undo any origin shift.
	nodCamera.look_from(dicView["from"] - nodClouds.vc3WorldOffset, dicView["to"] - nodClouds.vc3WorldOffset)
	nodClouds.reset_history()


func _sun_dir() -> Vector3:
	return Vector3(cos(fltSunAzimuth) * cos(fltSunElevation), sin(fltSunElevation), sin(fltSunAzimuth) * cos(fltSunElevation))


func _apply_sun() -> void:
	var vc3Dir := _sun_dir()
	nodSun.look_at_from_position(Vector3.ZERO, -vc3Dir, Vector3.UP if absf(vc3Dir.y) < 0.99 else Vector3.FORWARD)
	# Full energy while the sun is up; the cloud renderer also dims by sun height.
	nodSun.light_energy = smoothstep(-0.12, 0.0, vc3Dir.y)


func _process(fltDelta: float) -> void:
	_move_freighter(fltDelta)
	fltFrameMsec = lerpf(fltFrameMsec, fltDelta * 1000.0, 0.05)
	var fltSunTurn := 0.0
	var fltSunLift := 0.0
	if Input.is_key_pressed(KEY_LEFT):
		fltSunTurn -= 1.0
	if Input.is_key_pressed(KEY_RIGHT):
		fltSunTurn += 1.0
	if Input.is_key_pressed(KEY_UP):
		fltSunLift += 1.0
	if Input.is_key_pressed(KEY_DOWN):
		fltSunLift -= 1.0
	if fltSunTurn != 0.0 or fltSunLift != 0.0:
		fltSunAzimuth += fltSunTurn * fltDelta * 0.6
		fltSunElevation = clampf(fltSunElevation + fltSunLift * fltDelta * 0.3, -0.15, 1.4)
		_apply_sun()
	_update_hud()


func _update_hud() -> void:
	if not nodHud.visible:
		return
	if not nodClouds.bolReady:
		nodHud.text = "WebClouds: baking cloud data\n%s  %d%%" % [nodClouds.strBakeStage, roundi(nodClouds.fltBakeProgress * 100.0)]
		return
	var vc3Cam := nodCamera.global_position
	var fltDist := nodClouds.get_cloud_distance(vc3Cam)
	var strWhere := "inside cloud" if fltDist < 0.0 else ("cloud edge" if fltDist < 150.0 else "clear air")
	var strDebug: String = ["off", "cloud depth", "mesh visibility", "step heatmap"][intDebugView]
	if TouchControls.is_touch_device():
		nodHud.text = "%d fps   %s, %s   quality %s\nshadows %s   sky %s\n%s" % [Engine.get_frames_per_second(), WebCloudData.CloudType.keys()[nodClouds.resCloudData.intType].to_lower(), WebCloudRenderer.CloudStyle.keys()[nodClouds.intStyle].to_lower(), WebCloudRenderer.Quality.keys()[nodClouds.intQuality].to_lower(), "on" if nodClouds.bolCloudShadows else "off", "never repeats" if nodClouds.bolNoRepeat else "repeats", nodClouds.describe_pace()]
		return
	nodHud.text = "\n".join([
		"WebClouds   %d fps (%.1f ms)   %s   %s" % [Engine.get_frames_per_second(), fltFrameMsec, nodClouds.describe_pace(), RenderingServer.get_video_adapter_name()],
		"Cloud pass %dx%d (scale %.2f)   quality %s, %d steps   SDF skipping %s   temporal %s   depth %s" % [nodClouds.vc2iCloudSize.x, nodClouds.vc2iCloudSize.y, nodClouds.get_drawn_scale(), WebCloudRenderer.Quality.keys()[nodClouds.get_drawn_quality()], nodClouds.intMaxSteps, "on" if nodClouds.bolUseSdf else "OFF", "on" if nodClouds.bolTemporal else "off", "soft" if nodClouds.bolSoftDepth else "hard"],
		"Altitude %.0f m   %s (distance %.0f m, density %.2f)   sight to freighter %d%%   speed %.0f m/s   debug %s" % [vc3Cam.y, strWhere, fltDist, nodClouds.get_cloud_density(vc3Cam), roundi(WebSight.get_visibility(self, vc3Cam, nodFreighter.global_position) * 100.0) if nodFreighter else 0, nodCamera.fltSpeed, strDebug],
		"Clouds: %s, %s   shadows %s   sky %s   floating origin %s, world offset (%.0f, %.0f, %.0f)" % [WebCloudData.CloudType.keys()[nodClouds.resCloudData.intType].to_lower(), WebCloudRenderer.CloudStyle.keys()[nodClouds.intStyle].to_lower(), "on" if nodClouds.bolCloudShadows else "off", "never repeats" if nodClouds.bolNoRepeat else "repeats every %.0f km" % (nodClouds.resCloudData.fltTileSize / 1000.0), "auto" if nodClouds.bolAutoFloatingOrigin else "off", nodClouds.vc3WorldOffset.x, nodClouds.vc3WorldOffset.y, nodClouds.vc3WorldOffset.z],
		"Click/RMB look  WASD QE move  Shift fast  Wheel speed  1/2/3 quality  R res  K SDF  O shadows\nY style  C cloud type  L repeat  T temporal  Z depth  V escort  P freighter  X blast  F debug  G viewpoint  Arrows sun  I hold fps  M camera drops  H hide",
	])


# ---------------------------------------------------------------------------
# Capture mode (used for automated checks)
# ---------------------------------------------------------------------------

func _run_capture() -> void:
	DirAccess.make_dir_recursive_absolute(strCaptureDir)
	nodHud.visible = false
	var strViewNameArray: Array[String] = []
	for intIndex in dicViewpointArray.size():
		_go_to_viewpoint(intIndex)
		await _wait_frames(24)
		var strName := "%02d_%s" % [intIndex, String(dicViewpointArray[intIndex]["name"]).replace(" ", "_")]
		_save_shot(strName)
		strViewNameArray.append(strName)
	# Step heatmaps and frame timing, SDF skipping on vs off, from above the tops.
	_go_to_viewpoint(2)
	for bolSdf in [true, false]:
		nodClouds.bolUseSdf = bolSdf
		_set_debug_view(3)
		await _wait_frames(4)
		_save_shot("steps_sdf_%s" % ("on" if bolSdf else "off"))
		_set_debug_view(0)
		await _wait_frames(4)
		_save_shot("view_sdf_%s" % ("on" if bolSdf else "off"))
		var intStartUsec := Time.get_ticks_usec()
		await _wait_frames(20)
		print("[WebClouds] SDF skipping %s: %.1f ms per frame (software GL, relative only)" % ["on" if bolSdf else "off", (Time.get_ticks_usec() - intStartUsec) / 20000.0])
	nodClouds.bolUseSdf = true
	# Debug views and the hard-depth mode at the start viewpoint.
	_go_to_viewpoint(0)
	for intView in [1, 2]:
		_set_debug_view(intView)
		await _wait_frames(6)
		_save_shot("debug_view_%d" % intView)
	_set_debug_view(0)
	nodClouds.bolSoftDepth = false
	await _wait_frames(6)
	_save_shot("start_hard_depth")
	nodClouds.bolSoftDepth = true
	# Cloud shadows on the deck, off then on.
	_go_to_viewpoint(dicViewpointArray.size() - 1)
	for bolShadows in [false, true]:
		nodClouds.bolCloudShadows = bolShadows
		await _wait_frames(24)
		_save_shot("deck_shadows_%s" % ("on" if bolShadows else "off"))
	nodClouds.bolCloudShadows = false
	# Floating origin: the same view before and after a large shift must match.
	nodClouds.bolAutoFloatingOrigin = false
	_go_to_viewpoint(0)
	nodClouds.bolTemporal = false
	await _wait_frames(8)
	var imgBefore := get_viewport().get_texture().get_image()
	await _wait_frames(1)
	var imgNoise := get_viewport().get_texture().get_image()
	var vc3Shift := Vector3(123456.7, 0.0, -98765.4)
	for nodChild in get_children():
		if nodChild is Node3D:
			(nodChild as Node3D).global_position -= vc3Shift
	nodClouds.shift_origin(vc3Shift)
	await _wait_frames(8)
	var imgAfter := get_viewport().get_texture().get_image()
	print("[WebClouds] Origin shift test: frame-to-frame noise %.4f, before vs after shift %.4f (mean abs diff, 0..1)" % [_image_diff(imgBefore, imgNoise), _image_diff(imgBefore, imgAfter)])
	imgAfter.save_png(strCaptureDir.path_join("origin_shift_after.png"))
	nodClouds.bolTemporal = true
	# Sunset.
	fltSunElevation = 0.06
	_apply_sun()
	nodClouds.reset_history()
	await _wait_frames(24)
	_save_shot("start_sunset")
	print("[WebClouds] Capture finished: %s" % strCaptureDir)
	get_tree().quit()


func _image_diff(imgA: Image, imgB: Image) -> float:
	var fltSum := 0.0
	var intCount := 0
	for intY in range(0, imgA.get_height(), 4):
		for intX in range(0, imgA.get_width(), 4):
			var colA := imgA.get_pixel(intX, intY)
			var colB := imgB.get_pixel(intX, intY)
			fltSum += (absf(colA.r - colB.r) + absf(colA.g - colB.g) + absf(colA.b - colB.b)) / 3.0
			intCount += 1
	return fltSum / maxi(intCount, 1)


func _wait_frames(intCount: int) -> void:
	for intIndex in intCount:
		await get_tree().process_frame


func _save_shot(strName: String) -> void:
	var imgShot := get_viewport().get_texture().get_image()
	var strPath := strCaptureDir.path_join(strName + ".png")
	imgShot.save_png(strPath)
	print("[WebClouds] Saved %s" % strPath)
