extends Node3D
## Rain demo: storms over hills, with every weather setting on a live slider.
##
## Keys: 1/2/3/4 weather (drizzle, steady, downpour, thunderstorm), 5 your saved
## weather, 0 dry, Y cloud style, U sliders, G next viewpoint, J sun to its next
## place (behind the rain, behind you, to the side, overhead), L repeating sky on/off,
## arrows = sun, V quality, H hide everything.
## Run with `-- --capture=<dir>` to save a set of screenshots and quit.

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
const strSunArray: Array[String] = ["behind the rain", "behind you", "to the side", "overhead"]

@onready var nodCamera: Camera3D = $FlyCamera
@onready var nodSun: DirectionalLight3D = $Sun
@onready var nodClouds: WebCloudRenderer = $WebCloudRenderer
@onready var nodHud: Label = $Hud/HudLabel
@onready var nodPanel: PanelContainer = $Hud/Panel

var fltSunAzimuth: float = 0.9
var fltSunElevation: float = 0.5
var intSunPlace: int = -1
var resRain: WebCloudRain = WebCloudRain.make(WebCloudRain.Preset.DOWNPOUR)
var strWeather: String = "downpour"
var resNoise := FastNoiseLite.new()
var nodGround: Node3D
var dicSliderArray: Dictionary = {}
var nodNote: Label
var bolFilling: bool = false
var dicViewpointArray: Array[Dictionary] = []
var intViewpointIndex: int = 0
var fltFrameMsec: float = 0.0
var objChange: Tween
var strCaptureDir: String = ""


func _ready() -> void:
	for strArg in OS.get_cmdline_user_args():
		if strArg.begins_with("--capture="):
			strCaptureDir = strArg.trim_prefix("--capture=")
	nodClouds.resRain = resRain
	_apply_sun()
	_build_panel()
	nodHud.text = "Rain: preparing the clouds..."
	if not nodClouds.bolReady:
		await nodClouds.ready_to_render
	_place_scene()
	if strCaptureDir != "":
		_run_capture()


# ---------------------------------------------------------------------------
# Scene: hills, water, ships, and viewpoints around the biggest storm
# ---------------------------------------------------------------------------

func _place_scene() -> void:
	var vc2Storm := _find_storm()
	var vc3Storm := Vector3(vc2Storm.x, 0.0, vc2Storm.y)
	print("[WebClouds] Biggest storm at %s" % vc2Storm)
	_build_ground(vc3Storm)
	for dicShip: Dictionary in [
		{"at": Vector3(-6200, 520, 2300), "scale": 2.5, "color": Color(0.8, 0.35, 0.25)},
		{"at": Vector3(-3600, 480, 1500), "scale": 2.5, "color": Color(0.85, 0.75, 0.3)},
		{"at": Vector3(-2200, 450, 900), "scale": 2.5, "color": Color(0.5, 0.6, 0.75)},
	]:
		_add_ship(vc3Storm + dicShip["at"], dicShip["scale"], dicShip["color"])
	# Where the rain of this storm stops, toward the first viewpoint.
	var vc3Out := Vector3(-10500, 0, 4500).normalized()
	var fltEdge := 0.0
	while fltEdge < 8000.0 and nodClouds.get_rain(vc3Storm + vc3Out * fltEdge + Vector3.UP * 400.0) > 0.03:
		fltEdge += 100.0
	print("[WebClouds] Its rain ends %.0f m out" % fltEdge)
	var vc3Edge := vc3Out * (fltEdge + 350.0) + Vector3.UP * 420.0
	dicViewpointArray = [
		{"name": "storm ahead", "from": Vector3(-10500, 650, 4500), "to": Vector3(0, 1400, 0)},
		{"name": "under the edge", "from": vc3Edge, "to": vc3Edge + Vector3(2500, 500, 3500)},
		{"name": "in the rain", "from": Vector3(-1500, 400, 600), "to": Vector3(3000, 700, 500)},
		{"name": "whole region", "from": _find_clear(vc3Storm + Vector3(-13000, 2900, 8000)) - vc3Storm, "to": Vector3(0, 1300, 0)},
		{"name": "above", "from": Vector3(-9000, 5600, 3500), "to": Vector3(0, 800, 0)},
	]
	for dicView in dicViewpointArray:
		dicView["from"] += vc3Storm
		dicView["to"] += vc3Storm
	_go_to_viewpoint(0)
	_place_sun(0)


## Middle of the cloud group that rains first.
func _find_storm() -> Vector2:
	var resData := nodClouds.resCloudData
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


## The nearest place at this height with a kilometre of clear air round it.
func _find_clear(vc3Near: Vector3) -> Vector3:
	for intRing in 24:
		for intTurn in 12:
			var vc2Side := Vector2.from_angle(intTurn * TAU / 12.0) * intRing * 400.0
			var vc3At := vc3Near + Vector3(vc2Side.x, 0.0, vc2Side.y)
			if nodClouds.get_cloud_distance(vc3At) > 1000.0:
				return vc3At
	return vc3Near


func _height_at(fltX: float, fltZ: float) -> float:
	var fltHill := resNoise.get_noise_2d(fltX, fltZ) * 0.5 + 0.5
	return pow(fltHill, 2.2) * 900.0 - 90.0


func _build_ground(vc3Centre: Vector3) -> void:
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
	nodGround.global_position = vc3Centre


func _add_mesh(nodParent: Node3D, resMesh: Mesh, resMaterial: Material) -> MeshInstance3D:
	var nodMesh := MeshInstance3D.new()
	nodMesh.mesh = resMesh
	nodMesh.material_override = resMaterial
	nodParent.add_child(nodMesh)
	return nodMesh


func _add_ship(vc3At: Vector3, fltScale: float, colHull: Color) -> void:
	var nodShip := Node3D.new()
	var resHull := StandardMaterial3D.new()
	resHull.albedo_color = colHull
	resHull.roughness = 0.5
	for varPart: Array in [[Vector3(16, 7, 60), Vector3.ZERO], [Vector3(8, 6, 14), Vector3(0, 6, 10)], [Vector3(44, 1.5, 14), Vector3(0, -1, 12)]]:
		var resBox := BoxMesh.new()
		resBox.size = varPart[0] * fltScale
		_add_mesh(nodShip, resBox, resHull).position = varPart[1] * fltScale
	add_child(nodShip)
	nodShip.global_position = vc3At
	nodShip.rotation.y = 0.8


# ---------------------------------------------------------------------------
# Sliders, presets and saving
# ---------------------------------------------------------------------------

func _build_panel() -> void:
	var bolTouch := TouchControls.is_touch_device()
	var vc2Screen := get_viewport().get_visible_rect().size
	var intFont := roundi(minf(vc2Screen.x, vc2Screen.y) * 0.027) if bolTouch else 13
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
	for varSlider: Array in varSliderArray:
		_add_slider(nodColumn, varSlider[0], varSlider[1], 0.0, varSlider[2], intFont)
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
	nodPanel.offset_top = vc2Screen.y * (0.09 if bolFlat else 0.1)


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
		var fltValue: float = resRain.get(strKey) if strKey.begins_with("flt") else (fltSunElevation if strKey == "sun_height" else fposmod(fltSunAzimuth, TAU))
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


## The settings as text, to paste into a message or a script.
func copy_weather() -> void:
	var strText := ""
	var dicNow := _settings_of(resRain)
	for strKey: String in dicNow:
		strText += "%s = %s\n" % [strKey, dicNow[strKey]]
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
	if nodPanel.visible:
		_fill_panel()
	nodHud.text = "Weather: %s   |   rain here: %d%%   |   %.0f fps   |   sun %s   |   %s\n1-4 weather, 5 saved, 0 dry, U sliders, J sun, G next view, Y style, L repeat, V quality, arrows sun, H hide" % [
		strWeather, roundi(nodClouds.get_rain(nodCamera.global_position) * 100.0), 1000.0 / maxf(fltFrameMsec, 0.01),
		strSunArray[intSunPlace] if intSunPlace >= 0 else "", WebCloudRenderer.Quality.keys()[nodClouds.intQuality].to_lower()]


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
