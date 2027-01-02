extends Node3D
## Rain demo: storms over hills, with every weather setting on a live slider.
##
## Keys: 1/2/3/4 weather (drizzle, steady, downpour, thunderstorm), 5 your saved
## weather, 0 dry, C cloud type (cumulus, storm sky, stratocumulus), Y cloud style, U sliders, G next viewpoint, J sun to its next
## place (behind the rain, behind you, to the side, overhead), L repeating sky on/off,
## T a storm growing ahead of you, then it alone, then a storm wall, the wall alone,
## a whole cold front, the edge of a cloud sheet from the air, none,
## arrows = sun, V quality, H hide everything.
## Run with `-- --capture=<dir>` to save a set of screenshots and quit; add
## `--type=3` for the storm sky (the number in CloudType) and `--scale=2` for the size.

const strSavePath := "user://rain_weather.json"
const fltGroundSize := 64000.0
const intGroundCells := 256
## Property of WebCloudRain, name on screen, biggest value.
const varSliderArray: Array = [
	["fltCover", "Cover (whole sky)", 1.0],
	["fltStrength", "Storm strength", 1.0],
	["fltRainThickness", "Rain thickness", 3.0],
	["fltCloudDarkness", "Cloud darkness", 1.0],
	["fltAirDarkness", "Darkness under cloud", 1.0],
	["fltGroundDarkness", "Ground darkness", 1.0],
	["fltSunGlow", "Sun glow in rain", 3.0],
	["fltStreaks", "Streaks", 1.0],
	["fltSlant", "Slant", 1.0],
	["fltSkyGrey", "Grey sky", 1.0],
]
## In the order of WebCloudData.CloudType, and the order C goes through them.
const strTypeArray: Array[String] = ["cumulus", "stratocumulus", "altocumulus", "storm sky"]
const strTypePathArray: Array[String] = [
	"res://web_clouds/baked/web_cloud_data.res",
	"res://web_clouds/baked/web_cloud_stratocumulus.res",
	"res://web_clouds/baked/web_cloud_altocumulus.res",
	"res://web_clouds/baked/web_cloud_cumulonimbus.res",
]
const intTypeOrderArray: Array[int] = [WebCloudData.CloudType.CUMULUS, WebCloudData.CloudType.CUMULONIMBUS, WebCloudData.CloudType.STRATOCUMULUS]
const strStormArray: Array[String] = ["the clouds only", "storm with these clouds", "storm alone", "storm wall with these clouds", "storm wall alone", "cold front", "edge of a cloud sheet"]
const strSunArray: Array[String] = ["behind the rain", "behind you", "to the side", "overhead"]

@onready var nodCamera: Camera3D = $FlyCamera
@onready var nodSun: DirectionalLight3D = $Sun
@onready var nodClouds: WebCloudRenderer = $WebCloudRenderer
@onready var nodLens: WebCloudLens = $WebCloudLens
@onready var nodHud: Label = $Hud/HudLabel
@onready var nodPanel: PanelContainer = $Hud/Panel

var fltSunAzimuth: float = 0.9
var fltSunElevation: float = 0.5
var intSunPlace: int = -1
var resRain: WebCloudRain = WebCloudRain.make(WebCloudRain.Preset.DOWNPOUR)
var strWeather: String = "downpour"
var resNoise := FastNoiseLite.new()
var nodGround: Node3D
var nodShipArray: Array[Node3D] = []
var bolChangingClouds: bool = false
var nodStorm: WebCloudStorm
var intStormMode: int = 0
var nodEdge: WebCloudEdge
var intTypeBefore: int = -1
var dicSliderArray: Dictionary = {}
var nodNote: Label
var bolFilling: bool = false
var dicViewpointArray: Array[Dictionary] = []
var intViewpointIndex: int = 0
var fltFrameMsec: float = 0.0
var objChange: Tween
var strCaptureDir: String = ""


func _ready() -> void:
	var intStartType := 0
	for strArg in OS.get_cmdline_user_args():
		if strArg.begins_with("--capture="):
			strCaptureDir = strArg.trim_prefix("--capture=")
		elif strArg.begins_with("--scale="):
			nodClouds.fltCloudScale = clampf(float(strArg.trim_prefix("--scale=")), 0.5, 3.0)
		elif strArg.begins_with("--type="):
			intStartType = clampi(int(strArg.trim_prefix("--type=")), 0, 3)
	nodClouds.resRain = resRain
	_apply_sun()
	_build_panel()
	nodHud.text = "Rain: preparing the clouds..."
	if not nodClouds.bolReady:
		await nodClouds.ready_to_render
	if intStartType > 0:
		await nodClouds.change_clouds(load(strTypePathArray[intStartType]), 0.0)
	_place_scene()
	if strCaptureDir != "":
		_run_capture()


# ---------------------------------------------------------------------------
# Scene: hills, water, ships, and viewpoints around the biggest storm
# ---------------------------------------------------------------------------

func _place_scene() -> void:
	_build_ground()
	for varShip: Array in [[2.5, Color(0.8, 0.35, 0.25)], [2.5, Color(0.85, 0.75, 0.3)], [2.5, Color(0.5, 0.6, 0.75)]]:
		nodShipArray.append(_add_ship(varShip[0], varShip[1]))
	_frame_storm()
	_go_to_viewpoint(0)
	_place_sun(0)


## Finds the biggest storm of the clouds as they are now, and puts the ground, the
## ships and the viewpoints round it.
func _frame_storm() -> void:
	var resData := nodClouds.get_cloud_data()
	var vc2Storm := _find_storm()
	var vc3Storm := Vector3(vc2Storm.x, 0.0, vc2Storm.y)
	# How much further back to stand than for an ordinary cloud.
	var fltBack := clampf((resData.fltCloudTop - resData.fltCumulusBase) / 5600.0, 0.6, 3.5)
	print("[WebClouds] Biggest storm at %s, clouds up to %.1f km" % [vc2Storm, resData.fltCloudTop / 1000.0])
	nodGround.global_position = vc3Storm - nodClouds.vc3WorldOffset
	var vc3ShipArray: Array[Vector3] = [Vector3(-6200, 520, 2300), Vector3(-3600, 480, 1500), Vector3(-2200, 450, 900)]
	for intShip in nodShipArray.size():
		nodShipArray[intShip].global_position = vc3Storm + vc3ShipArray[intShip] * Vector3(fltBack, 1.0, fltBack) - nodClouds.vc3WorldOffset
	# Where the rain of this storm stops, toward the first viewpoint.
	var vc3Out := Vector3(-10500, 0, 4500).normalized()
	var fltEdge := 0.0
	while fltEdge < 8000.0 * fltBack and nodClouds.get_rain(vc3Storm + vc3Out * fltEdge + Vector3.UP * 400.0 - nodClouds.vc3WorldOffset) > 0.03:
		fltEdge += 100.0
	print("[WebClouds] Its rain ends %.0f m out" % fltEdge)
	var vc3Edge := vc3Out * (fltEdge + 350.0) + Vector3.UP * 420.0
	var fltMiddle := 400.0 + 1800.0 * fltBack
	dicViewpointArray = [
		{"name": "storm ahead", "from": _find_view(vc3Storm, 11500.0 * fltBack, 650.0, fltMiddle), "to": Vector3(0, fltMiddle * 0.75, 0)},
		{"name": "under the edge", "from": vc3Edge, "to": vc3Edge + Vector3(2500, 500, 3500)},
		{"name": "in the rain", "from": Vector3(-1500, 400, 600), "to": Vector3(3000, 700, 500)},
		{"name": "whole region", "from": _find_view(vc3Storm, 15000.0 * fltBack, 2900.0 * fltBack, fltMiddle), "to": Vector3(0, 300.0 + 1000.0 * fltBack, 0)},
		{"name": "above", "from": _find_view(vc3Storm, 9700.0 * fltBack, 5600.0 * fltBack, fltMiddle), "to": Vector3(0, 800.0 * fltBack, 0)},
	]
	for dicView in dicViewpointArray:
		dicView["from"] += vc3Storm
		dicView["to"] += vc3Storm


## Another type of cloud, or another size of the same. Keeps the viewpoint.
func _change_clouds(intType: int) -> void:
	if intType == nodClouds.resCloudData.intType or bolChangingClouds:
		return
	bolChangingClouds = true
	nodNote.text = "Loading the %s..." % strTypeArray[intType]
	print("[WebClouds] Loading the %s" % strTypeArray[intType])
	await get_tree().process_frame
	await nodClouds.change_clouds(load(strTypePathArray[intType]), 0.6)
	nodNote.text = ""
	bolChangingClouds = false
	_frame_storm()
	_go_to_viewpoint(intViewpointIndex)


## A storm where you are looking, growing from a small heap: a single one that
## crosses your view, or a wall that comes at you. Each press goes on to the next
## in strStormArray.
func _next_storm() -> void:
	if bolChangingClouds:
		return
	intStormMode = (intStormMode + 1) % strStormArray.size()
	nodClouds.bolCloudLayer = not intStormMode in [2, 4]
	print("[WebClouds] Placed storm: %s" % strStormArray[intStormMode])
	# The last two are about the low cloud sheet. Afterwards your clouds come back.
	var intWanted := nodClouds.resCloudData.intType
	if intStormMode == 5:
		intTypeBefore = intWanted
		intWanted = WebCloudData.CloudType.STRATOCUMULUS
	elif intStormMode == 0 and intTypeBefore >= 0:
		intWanted = intTypeBefore as WebCloudData.CloudType
		intTypeBefore = -1
	if intWanted != nodClouds.resCloudData.intType:
		bolChangingClouds = true
		await nodClouds.change_clouds(load(strTypePathArray[intWanted]), 0.4)
		bolChangingClouds = false
	nodClouds.reset_history()
	if nodEdge != null:
		nodEdge.queue_free()
		nodEdge = null
	if intStormMode == 6:
		_show_sheet_edge()
		return
	var bolWall := intStormMode in [3, 4, 5]
	if nodStorm != null and (intStormMode == 0 or (nodStorm is WebCloudStormWall) != bolWall):
		nodStorm.queue_free()
		nodStorm = null
	if intStormMode == 0:
		return
	if nodStorm == null:
		nodStorm = WebCloudStormWall.new() if bolWall else WebCloudStorm.new()
		nodStorm.name = "PlacedWall" if bolWall else "PlacedStorm"
		nodStorm.fltSpeed = 30.0 if bolWall else 12.0
		add_child(nodStorm)
	var vc3Ahead := -nodCamera.global_transform.basis.z
	vc3Ahead = Vector3(vc3Ahead.x, 0.0, vc3Ahead.z).normalized()
	nodStorm.global_position = Vector3(nodCamera.global_position.x, nodGround.global_position.y, nodCamera.global_position.z) + vc3Ahead * (22000.0 if bolWall else 15000.0)
	nodStorm.rotation.y = atan2(-vc3Ahead.x, -vc3Ahead.z) + (PI if bolWall else 1.2)
	nodStorm.fltGrowth = 0.0
	nodStorm.grow_to(1.0, 40.0)
	# It fades in by thickening, so it does not pop into view.
	nodStorm.fltStrength = 0.02
	create_tween().tween_property(nodStorm, "fltStrength", 1.0, 4.0)
	if intStormMode == 5:
		nodEdge = WebCloudEdge.new()
		nodEdge.name = "FrontEdge"
		nodEdge.nodFollowWall = nodStorm as WebCloudStormWall
		nodEdge.fltRain = 0.7
		nodEdge.fltSoftness = 2500.0
		add_child(nodEdge)


## What T has put in the sky, for the top line.
func _describe_storm() -> String:
	if bolChangingClouds:
		return "loading clouds..."
	if nodStorm == null:
		return strStormArray[intStormMode]
	return "%s, %d%% grown, %.1f km tall" % [strStormArray[intStormMode], roundi(nodStorm.fltGrowth * 100.0), nodStorm.get_top_height() / 1000.0]


## The edge of a cloud sheet from the air: clear on the left, cloud on the right,
## light rain under it.
func _show_sheet_edge() -> void:
	if nodStorm != null:
		nodStorm.queue_free()
		nodStorm = null
	var vc3Ahead := -nodCamera.global_transform.basis.z
	vc3Ahead = Vector3(vc3Ahead.x, 0.0, vc3Ahead.z).normalized()
	nodEdge = WebCloudEdge.new()
	nodEdge.name = "SheetEdge"
	nodEdge.fltRain = 0.8
	add_child(nodEdge)
	nodEdge.global_position = nodCamera.global_position
	# It travels to your left.
	nodEdge.rotation.y = atan2(-vc3Ahead.z, vc3Ahead.x)
	var vc3From := Vector3(nodCamera.global_position.x, nodGround.global_position.y + 6500.0, nodCamera.global_position.z) + vc3Ahead.cross(Vector3.UP) * 900.0
	nodCamera.look_from(vc3From, vc3From + vc3Ahead * 9000.0 - Vector3.UP * 5200.0 - vc3Ahead.cross(Vector3.UP) * 900.0)
	nodClouds.reset_history()


func _next_type() -> void:
	var intAt := intTypeOrderArray.find(nodClouds.resCloudData.intType)
	_change_clouds(intTypeOrderArray[(intAt + 1) % intTypeOrderArray.size()])


func _on_scale_dragged(_bolChanged: bool) -> void:
	_frame_storm()
	_go_to_viewpoint(intViewpointIndex)


## Middle of the cloud group that rains first.
func _find_storm() -> Vector2:
	var resData := nodClouds.get_cloud_data()
	var vc2Best := Vector2.ZERO
	var fltBest := -1.0
	for intZ in 64:
		for intX in 64:
			var vc2At := Vector2(intX + 0.5, intZ + 0.5) / 64.0 * resData.fltTileSize
			var colMap := WebCloudWeather.sample(resData, vc2At)
			if colMap.g * 10.0 + colMap.b > fltBest:
				fltBest = colMap.g * 10.0 + colMap.b
				vc2Best = vc2At
	return vc2Best


## A dry place on a circle round the storm with a clear view of its middle,
## measured from the storm.
func _find_view(vc3Storm: Vector3, fltAway: float, fltHeight: float, fltMiddle: float) -> Vector3:
	var vc3Best := Vector3.ZERO
	var fltBest := -INF
	for intTurn in 48:
		var fltAngle := 2.75 + intTurn * TAU / 48.0
		var vc3From := Vector3(cos(fltAngle) * fltAway, fltHeight, sin(fltAngle) * fltAway)
		var vc3Here := vc3Storm - nodClouds.vc3WorldOffset
		if nodClouds.get_cloud_distance(vc3Here + vc3From) < 400.0 or nodClouds.get_rain(vc3Here + vc3From) > 0.02:
			continue
		# How far one can see toward the storm: bottom, middle and top of it.
		var fltSeen := 0.4 if intTurn == 0 else 0.0  # the usual side, unless another is much better
		for fltAim: float in [fltMiddle * 0.4, fltMiddle, fltMiddle * 1.8]:
			var vc3Way := Vector3(0.0, fltAim, 0.0) - vc3From
			var fltGone := 0.0
			while fltGone < fltAway:
				var fltGap := nodClouds.get_cloud_distance(vc3Here + vc3From + vc3Way * (fltGone / fltAway))
				if fltGap < 40.0:
					break
				fltGone += maxf(fltGap * 0.9, 100.0)
			fltSeen += minf(fltGone / fltAway, 0.75)
		if fltSeen > fltBest + 0.05:
			fltBest = fltSeen
			vc3Best = vc3From
	return vc3Best


func _height_at(fltX: float, fltZ: float) -> float:
	var fltHill := resNoise.get_noise_2d(fltX, fltZ) * 0.5 + 0.5
	return pow(fltHill, 2.2) * 900.0 - 90.0


func _build_ground() -> void:
	resNoise.seed = 5
	resNoise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	resNoise.frequency = 1.0 / 9000.0
	resNoise.fractal_octaves = 4
	var intSide := intGroundCells + 1
	var fltCell := fltGroundSize / intGroundCells
	var vc3VertexArray := PackedVector3Array()
	var vc3NormalArray := PackedVector3Array()
	var colArray := PackedColorArray()
	var intIndexArray := PackedInt32Array()
	for intZ in intSide:
		for intX in intSide:
			var fltX := (intX - intGroundCells * 0.5) * fltCell
			var fltZ := (intZ - intGroundCells * 0.5) * fltCell
			var fltY := _height_at(fltX, fltZ)
			var vc3Normal := Vector3(_height_at(fltX - 60.0, fltZ) - _height_at(fltX + 60.0, fltZ), 120.0, _height_at(fltX, fltZ - 60.0) - _height_at(fltX, fltZ + 60.0)).normalized()
			vc3VertexArray.append(Vector3(fltX, fltY, fltZ))
			vc3NormalArray.append(vc3Normal)
			var colGrass := Color(0.2, 0.27, 0.12).lerp(Color(0.34, 0.32, 0.18), clampf(fltY / 350.0, 0.0, 1.0))
			colArray.append(colGrass.lerp(Color(0.3, 0.28, 0.26), smoothstep(0.02, 0.07, 1.0 - vc3Normal.y)))
			if intX < intGroundCells and intZ < intGroundCells:
				var intAt := intZ * intSide + intX
				intIndexArray.append_array([intAt, intAt + 1, intAt + intSide, intAt + 1, intAt + intSide + 1, intAt + intSide])
	var varArray := []
	varArray.resize(Mesh.ARRAY_MAX)
	varArray[Mesh.ARRAY_VERTEX] = vc3VertexArray
	varArray[Mesh.ARRAY_NORMAL] = vc3NormalArray
	varArray[Mesh.ARRAY_COLOR] = colArray
	varArray[Mesh.ARRAY_INDEX] = intIndexArray
	var resMesh := ArrayMesh.new()
	resMesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, varArray)
	var resLand := StandardMaterial3D.new()
	resLand.vertex_color_use_as_albedo = true
	resLand.vertex_color_is_srgb = true
	resLand.roughness = 0.95
	nodGround = Node3D.new()
	nodGround.name = "Ground"
	add_child(nodGround)
	_add_mesh(nodGround, resMesh, resLand)
	var resWater := StandardMaterial3D.new()
	resWater.albedo_color = Color(0.05, 0.1, 0.13)
	resWater.roughness = 0.25
	var resPlane := PlaneMesh.new()
	resPlane.size = Vector2.ONE * fltGroundSize
	_add_mesh(nodGround, resPlane, resWater)


func _add_mesh(nodParent: Node3D, resMesh: Mesh, resMaterial: Material) -> MeshInstance3D:
	var nodMesh := MeshInstance3D.new()
	nodMesh.mesh = resMesh
	nodMesh.material_override = resMaterial
	nodParent.add_child(nodMesh)
	return nodMesh


func _add_ship(fltScale: float, colHull: Color) -> Node3D:
	var nodShip := Node3D.new()
	var resHull := StandardMaterial3D.new()
	resHull.albedo_color = colHull
	resHull.roughness = 0.5
	for varPart: Array in [[Vector3(16, 7, 60), Vector3.ZERO], [Vector3(8, 6, 14), Vector3(0, 6, 10)], [Vector3(44, 1.5, 14), Vector3(0, -1, 12)]]:
		var resBox := BoxMesh.new()
		resBox.size = varPart[0] * fltScale
		_add_mesh(nodShip, resBox, resHull).position = varPart[1] * fltScale
	add_child(nodShip)
	nodShip.rotation.y = 0.8
	return nodShip


# ---------------------------------------------------------------------------
# Sliders, presets and saving
# ---------------------------------------------------------------------------

func _build_panel() -> void:
	var bolTouch := TouchControls.is_touch_device()
	var vc2Screen := get_viewport().get_visible_rect().size
	var intFont := roundi(minf(vc2Screen.x, vc2Screen.y) * 0.0235) if bolTouch else 13
	nodPanel.visible = not bolTouch
	var resBack := StyleBoxFlat.new()
	resBack.bg_color = Color(0.05, 0.07, 0.1, 0.6)
	resBack.set_corner_radius_all(6)
	resBack.set_content_margin_all(intFont * 0.7)
	nodPanel.add_theme_stylebox_override("panel", resBack)
	var nodColumn := VBoxContainer.new()
	nodColumn.add_theme_constant_override("separation", roundi(intFont * 0.3))
	nodPanel.add_child(nodColumn)
	var nodPresets := _add_row(nodColumn)
	for intPreset in WebCloudRain.Preset.size():
		_add_button(nodPresets, ["Drizzle", "Steady", "Downpour", "Storm"][intPreset], intFont, use_preset.bind(intPreset))
	_add_button(nodPresets, "Saved", intFont, load_weather)
	_add_slider(nodColumn, "cloud_scale", "Cloud size", 0.5, 3.0, intFont)
	(dicSliderArray["cloud_scale"][0] as HSlider).drag_ended.connect(_on_scale_dragged)
	for varSlider: Array in varSliderArray:
		_add_slider(nodColumn, varSlider[0], varSlider[1], 0.0, varSlider[2], intFont)
	_add_slider(nodColumn, "lens_amount", "Drops on camera", 0.0, 2.0, intFont)
	_add_slider(nodColumn, "storm_growth", "Placed storm: size", 0.0, 1.0, intFont)
	_add_slider(nodColumn, "storm_rain", "Placed storm: rain", 0.0, 1.0, intFont)
	_add_slider(nodColumn, "sun_height", "Sun height", -0.1, 1.5, intFont)
	_add_slider(nodColumn, "sun_turn", "Sun direction", 0.0, TAU, intFont)
	var nodSave := _add_row(nodColumn)
	_add_button(nodSave, "Save", intFont, save_weather)
	_add_button(nodSave, "Copy as text", intFont, copy_weather)
	nodNote = Label.new()
	nodNote.add_theme_font_size_override("font_size", intFont)
	nodSave.add_child(nodNote)
	_fill_panel()
	if bolTouch:
		get_viewport().size_changed.connect(_place_panel)
		_place_panel()


## On touch screens: clear of the buttons on the right when the screen lies flat,
## and under the text at the top when it stands up.
func _place_panel() -> void:
	var vc2Screen := get_viewport().get_visible_rect().size
	var bolFlat := vc2Screen.x > vc2Screen.y
	nodPanel.offset_right = -vc2Screen.x * 0.27 if bolFlat else -12.0
	nodPanel.offset_left = nodPanel.offset_right
	nodPanel.offset_top = vc2Screen.y * (0.12 if bolFlat else 0.14)


func _add_row(nodParent: Control) -> HBoxContainer:
	var nodRow := HBoxContainer.new()
	nodParent.add_child(nodRow)
	return nodRow


func _add_button(nodParent: Control, strText: String, intFont: int, funPressed: Callable) -> void:
	var nodButton := Button.new()
	nodButton.text = strText
	nodButton.focus_mode = Control.FOCUS_NONE
	nodButton.add_theme_font_size_override("font_size", intFont)
	nodButton.pressed.connect(funPressed)
	nodParent.add_child(nodButton)


func _add_slider(nodParent: Control, strKey: String, strText: String, fltLow: float, fltHigh: float, intFont: int) -> void:
	var nodRow := _add_row(nodParent)
	var nodLabel := Label.new()
	nodLabel.text = strText
	nodLabel.custom_minimum_size.x = intFont * 11.0
	nodLabel.add_theme_font_size_override("font_size", intFont)
	nodRow.add_child(nodLabel)
	var nodSlider := HSlider.new()
	nodSlider.min_value = fltLow
	nodSlider.max_value = fltHigh
	nodSlider.step = 0.01
	nodSlider.focus_mode = Control.FOCUS_NONE
	nodSlider.scrollable = false
	nodSlider.custom_minimum_size.x = intFont * 11.0
	nodSlider.size_flags_vertical = Control.SIZE_FILL
	nodRow.add_child(nodSlider)
	var nodValue := Label.new()
	nodValue.custom_minimum_size.x = intFont * 2.6
	nodValue.add_theme_font_size_override("font_size", intFont)
	nodRow.add_child(nodValue)
	dicSliderArray[strKey] = [nodSlider, nodValue]
	nodSlider.value_changed.connect(_on_slider.bind(strKey))


func _on_slider(fltValue: float, strKey: String) -> void:
	(dicSliderArray[strKey][1] as Label).text = "%.2f" % fltValue
	if bolFilling:
		return
	if objChange != null:
		objChange.kill()
	match strKey:
		"cloud_scale":
			nodClouds.fltCloudScale = fltValue
		"lens_amount":
			nodLens.fltAmount = fltValue
		"storm_growth":
			if nodStorm != null:
				nodStorm.grow_to(fltValue, 0.0)
		"storm_rain":
			if nodStorm != null:
				nodStorm.fltRain = fltValue
		"sun_height":
			fltSunElevation = fltValue
			_apply_sun()
		"sun_turn":
			fltSunAzimuth = fltValue
			_apply_sun()
		_:
			resRain.set(strKey, fltValue)
			strWeather = "your own"


## Shows what the settings are now.
func _fill_panel() -> void:
	bolFilling = true
	for strKey: String in dicSliderArray:
		var fltValue := 0.0
		match strKey:
			"cloud_scale":
				fltValue = nodClouds.fltCloudScale
			"lens_amount":
				fltValue = nodLens.fltAmount
			"storm_growth":
				fltValue = nodStorm.fltGrowth if nodStorm != null else 0.0
			"storm_rain":
				fltValue = nodStorm.fltRain if nodStorm != null else 0.0
			"sun_height":
				fltValue = fltSunElevation
			"sun_turn":
				fltValue = fposmod(fltSunAzimuth, TAU)
			_:
				fltValue = resRain.get(strKey)
		(dicSliderArray[strKey][0] as HSlider).value = fltValue
		(dicSliderArray[strKey][1] as Label).text = "%.2f" % fltValue
	bolFilling = false


## Changes the weather over a few seconds.
func change_to(dicWanted: Dictionary, strName: String, fltSeconds: float = 3.0) -> void:
	strWeather = strName
	nodClouds.resRain = resRain
	if objChange != null:
		objChange.kill()
	objChange = create_tween().set_parallel()
	for strKey: String in dicWanted:
		objChange.tween_property(resRain, strKey, dicWanted[strKey], fltSeconds)
	print("[WebClouds] Weather: %s" % strName)


func use_preset(intPreset: int) -> void:
	change_to(_settings_of(WebCloudRain.make(intPreset)), WebCloudRain.Preset.keys()[intPreset].to_lower())


func _settings_of(resFrom: WebCloudRain) -> Dictionary:
	var dicSettings := {}
	for varSlider: Array in varSliderArray:
		dicSettings[varSlider[0]] = snappedf(resFrom.get(varSlider[0]), 0.001)
	return dicSettings


func save_weather() -> void:
	var objFile := FileAccess.open(strSavePath, FileAccess.WRITE)
	if objFile == null:
		_note("Could not save")
		return
	var dicSave := _settings_of(resRain)
	dicSave["cloud_type"] = nodClouds.resCloudData.intType
	dicSave["cloud_scale"] = snappedf(nodClouds.fltCloudScale, 0.01)
	dicSave["sun_height"] = snappedf(fltSunElevation, 0.001)
	dicSave["sun_turn"] = snappedf(fltSunAzimuth, 0.001)
	objFile.store_string(JSON.stringify(dicSave))
	objFile.close()
	_note("Saved")


func load_weather() -> void:
	if not FileAccess.file_exists(strSavePath):
		_note("Nothing saved yet")
		return
	var varSave: Variant = JSON.parse_string(FileAccess.get_file_as_string(strSavePath))
	if not varSave is Dictionary:
		_note("Could not read it")
		return
	var dicWanted := {}
	for varSlider: Array in varSliderArray:
		if varSave.has(varSlider[0]):
			dicWanted[varSlider[0]] = clampf(float(varSave[varSlider[0]]), 0.0, varSlider[2])
	fltSunElevation = float(varSave.get("sun_height", fltSunElevation))
	fltSunAzimuth = float(varSave.get("sun_turn", fltSunAzimuth))
	_apply_sun()
	change_to(dicWanted, "saved")
	var fltSize := clampf(float(varSave.get("cloud_scale", 1.0)), 0.5, 3.0)
	var intType := int(varSave.get("cloud_type", nodClouds.resCloudData.intType))
	var bolResize := not is_equal_approx(fltSize, nodClouds.fltCloudScale)
	nodClouds.fltCloudScale = fltSize
	if intTypeOrderArray.has(intType) and intType != nodClouds.resCloudData.intType:
		_change_clouds(intType)
	elif bolResize:
		_on_scale_dragged(true)


## The settings as text, to paste into a message or a script.
func copy_weather() -> void:
	var strText := ""
	var dicNow := _settings_of(resRain)
	for strKey: String in dicNow:
		strText += "%s = %s\n" % [strKey, dicNow[strKey]]
	strText += "clouds = %s, size = %.2f\n" % [strTypeArray[nodClouds.resCloudData.intType], nodClouds.fltCloudScale]
	strText += "sun height = %.2f, sun direction = %.2f\n" % [fltSunElevation, fltSunAzimuth]
	DisplayServer.clipboard_set(strText)
	print("[WebClouds] Weather settings:\n%s" % strText)
	_note("Copied")


func _note(strText: String) -> void:
	nodNote.text = strText
	await get_tree().create_timer(2.5).timeout
	if nodNote.text == strText:
		nodNote.text = ""


# ---------------------------------------------------------------------------
# Controls and HUD
# ---------------------------------------------------------------------------

func _unhandled_input(objEvent: InputEvent) -> void:
	if not (objEvent is InputEventKey and objEvent.pressed and not objEvent.echo):
		return
	match objEvent.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4:
			use_preset(objEvent.keycode - KEY_1)
		KEY_5:
			load_weather()
		KEY_0:
			nodClouds.resRain = null
			strWeather = "dry"
		KEY_C:
			_next_type()
		KEY_T:
			_next_storm()
		KEY_Y:
			nodClouds.intStyle = (nodClouds.intStyle + 1) % WebCloudRenderer.CloudStyle.size() as WebCloudRenderer.CloudStyle
		KEY_U:
			nodPanel.visible = not nodPanel.visible
		KEY_G:
			_go_to_viewpoint((intViewpointIndex + 1) % dicViewpointArray.size())
		KEY_J:
			_place_sun((intSunPlace + 1) % strSunArray.size())
		KEY_L:
			nodClouds.bolNoRepeat = not nodClouds.bolNoRepeat
		KEY_V:
			nodClouds.intQuality = (nodClouds.intQuality + 1) % WebCloudRenderer.Quality.size() as WebCloudRenderer.Quality
		KEY_H:
			nodHud.visible = not nodHud.visible
			nodPanel.visible = nodHud.visible and not TouchControls.is_touch_device()


## The depth buffer is finest close to the camera, and runs short far away: the
## shores zigzag. Start it as far out as the nearest thing allows.
func _fit_near_plane() -> void:
	var vc3Over := nodCamera.global_position - nodGround.global_position
	var fltClear := vc3Over.y - maxf(_height_at(vc3Over.x, vc3Over.z), 0.0)
	for nodShip in nodShipArray:
		fltClear = minf(fltClear, nodCamera.global_position.distance_to(nodShip.global_position) - 100.0)
	nodCamera.near = clampf(fltClear * 0.05, 0.5, 40.0)


func _go_to_viewpoint(intIndex: int) -> void:
	if dicViewpointArray.is_empty():
		return
	intViewpointIndex = intIndex
	var dicView := dicViewpointArray[intIndex]
	nodCamera.look_from(dicView["from"] - nodClouds.vc3WorldOffset, dicView["to"] - nodClouds.vc3WorldOffset)
	nodClouds.reset_history()
	print("[WebClouds] Viewpoint: %s" % dicView["name"])


## Puts the sun somewhere telling against the way the camera looks.
func _place_sun(intPlace: int) -> void:
	intSunPlace = intPlace
	var vc3Ahead := -nodCamera.global_transform.basis.z
	var fltAhead := atan2(vc3Ahead.z, vc3Ahead.x)
	fltSunAzimuth = fltAhead + [0.25, PI + 0.3, PI * 0.5, 0.3][intPlace]
	fltSunElevation = [0.24, 0.35, 0.3, 1.25][intPlace]
	_apply_sun()
	print("[WebClouds] Sun %s" % strSunArray[intPlace])


func _apply_sun() -> void:
	var vc3Dir := Vector3(cos(fltSunAzimuth) * cos(fltSunElevation), sin(fltSunElevation), sin(fltSunAzimuth) * cos(fltSunElevation))
	nodSun.look_at_from_position(Vector3.ZERO, -vc3Dir, Vector3.UP if absf(vc3Dir.y) < 0.99 else Vector3.FORWARD)
	nodSun.light_energy = smoothstep(-0.12, 0.0, vc3Dir.y)


func _process(fltDelta: float) -> void:
	fltFrameMsec = lerpf(fltFrameMsec, fltDelta * 1000.0, 0.05)
	var vc2Turn := Vector2(float(Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_LEFT)), float(Input.is_key_pressed(KEY_UP)) - float(Input.is_key_pressed(KEY_DOWN)))
	if vc2Turn != Vector2.ZERO:
		fltSunAzimuth += vc2Turn.x * fltDelta * 0.6
		fltSunElevation = clampf(fltSunElevation + vc2Turn.y * fltDelta * 0.4, -0.1, 1.5)
		_apply_sun()
	if nodGround == null:
		return
	# Stay out of the ground.
	var vc3Over := nodCamera.global_position - nodGround.global_position
	nodCamera.global_position.y = maxf(nodCamera.global_position.y, maxf(_height_at(vc3Over.x, vc3Over.z), 0.0) + 12.0)
	_fit_near_plane()
	if nodPanel.visible:
		_fill_panel()
	nodHud.text = "Showing (T): %s\nWeather: %s   |   %s x%.1f, %s   |   rain here: %d%%   |   %.0f fps   |   sun %s   |   %s\n%s\n1-4 weather, 5 saved, 0 dry, C clouds, T storms, U sliders, J sun, G next view\nY style, L repeat, V quality, I hold fps, M camera drops, arrows sun, H hide" % [
		_describe_storm(), strWeather, strTypeArray[nodClouds.resCloudData.intType], nodClouds.fltCloudScale, WebCloudRenderer.CloudStyle.keys()[nodClouds.intStyle].to_lower(), roundi(nodClouds.get_rain(nodCamera.global_position) * 100.0), 1000.0 / maxf(fltFrameMsec, 0.01),
		strSunArray[intSunPlace] if intSunPlace >= 0 else "", WebCloudRenderer.Quality.keys()[nodClouds.intQuality].to_lower(), _sentence(nodClouds.describe_pace())]
	if not TouchControls.is_touch_device():
		nodHud.text += "\nClick to look round, Esc frees the mouse, WASD Q E fly, wheel speed"


func _sentence(strText: String) -> String:
	return strText.left(1).to_upper() + strText.substr(1)


# ---------------------------------------------------------------------------
# Screenshots
# ---------------------------------------------------------------------------

func _run_capture() -> void:
	DirAccess.make_dir_recursive_absolute(strCaptureDir)
	$Hud.visible = false
	for intPreset in WebCloudRain.Preset.size():
		change_to(_settings_of(WebCloudRain.make(intPreset)), "capture", 0.0)
		for intView in dicViewpointArray.size():
			_go_to_viewpoint(intView)
			_place_sun(0 if intView != 1 else 2)
			await _save_shot("%d_%d_%s" % [intPreset, intView, dicViewpointArray[intView]["name"]])
	use_preset(WebCloudRain.Preset.DOWNPOUR)
	_go_to_viewpoint(0)
	for intPlace in strSunArray.size():
		_place_sun(intPlace)
		await _save_shot("sun_%s" % strSunArray[intPlace])
	get_tree().quit()


func _save_shot(strName: String) -> void:
	nodClouds.reset_history()
	for intFrame in 26:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [strCaptureDir, strName.replace(" ", "_")])
	print("[WebClouds] Saved %s" % strName)
