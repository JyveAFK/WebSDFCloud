extends CanvasLayer
## Shared by every demo scene: a loading screen until the clouds are finished,
## and a bar at the bottom for changing demo (F1, F2, ... or click). Both are larger on touch screens.
##
## To add a demo: list it in dicSceneArray, then put a CanvasLayer with this
## script in its scene, with nodClouds set (and nodFront, if it has one), or
## nodGas for a scene with gas and no clouds.

const dicSceneArray: Array[Dictionary] = [
	{"name": "Clouds", "path": "res://demo/web_cloud_demo.tscn"},
	{"name": "Dust storm", "path": "res://demo/web_cloud_storm_demo.tscn"},
	{"name": "Tear gas", "path": "res://demo/web_gas_demo.tscn"},
]
## The boot splash in the project settings uses the same picture, colour and
## fit, so the start-up splash and this screen look like one.
const resLoadingPicture := preload("res://demo/loading_screen.png")
const colBackground := Color.BLACK
## Frames drawn behind the loading screen after the clouds report finished, so
## the blending between frames has smoothed them out.
const intExtraFrames := 10
const fltRevealSeconds := 0.6
## Give up waiting this long after the data is ready, in case nothing is drawing.
const fltTimeoutSeconds := 30.0
## On phones and tablets, the height of a button as a share of the screen's
## shorter side: about 48 points on a phone, enough for a fingertip.
const fltTouchShare := 0.125

@export var nodClouds: WebCloudRenderer
@export var nodFront: WebCloudFront
@export var nodGas: WebGasField

var nodLoading: Control
var nodTitle: Label
var nodStage: Label
var nodProgress: ProgressBar
var nodBar: HBoxContainer
var nodDemoLabel: Label
var nodButtonArray: Array[Button] = []
var bolTouch: bool = false
var bolLoading: bool = true
var bolChanging: bool = false
var intFramesDone: int = 0
var fltWaited: float = 0.0
var strFrontStage: String = ""
var fltFrontProgress: float = 0.0


func _ready() -> void:
	for strArg in OS.get_cmdline_user_args():
		if strArg.begins_with("--capture="):
			# Automated screenshots: no loading screen or bar in the pictures.
			queue_free()
			return
	layer = 50
	bolTouch = _is_touch_device()
	_build_bar()
	_build_loading()
	# Nobody can see the clouds fade in, so have them finished straight away.
	if nodClouds != null:
		nodClouds.skip_fade()
	if nodGas != null:
		nodGas.scan_progress.connect(_on_gas_progress)
	if nodFront != null:
		nodFront.bake_progress.connect(_on_front_progress)
	if bolTouch:
		get_viewport().size_changed.connect(_fit_to_touch)
		_fit_to_touch()


## Phones and tablets, as an app or in a browser. (An iPad's browser says it is
## a Mac, but Macs have no touch screen.) "-- --touch" tries it on a computer.
func _is_touch_device() -> bool:
	if OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return true
	if OS.has_feature("web_macos") and DisplayServer.is_touchscreen_available():
		return true
	return OS.get_cmdline_user_args().has("--touch")


## Sizes are in real pixels, which are tiny on a phone: go by the screen instead.
## Called again whenever the screen is turned.
func _fit_to_touch() -> void:
	var vc2Screen := get_viewport().get_visible_rect().size
	var fltShort := minf(vc2Screen.x, vc2Screen.y)
	var fltHeight := fltShort * fltTouchShare
	var fltMargin := fltShort * 0.04
	var fltGap := fltShort * 0.025
	# Every button as wide as the longest name needs, if the screen allows.
	var fltRoom := (vc2Screen.x - fltMargin * 2.0 - fltGap * (nodButtonArray.size() - 1)) / nodButtonArray.size()
	var intFont := roundi(fltHeight * 0.42)
	var fltText := 0.0
	for nodButton in nodButtonArray:
		fltText = maxf(fltText, nodButton.get_theme_font("font").get_string_size(nodButton.text, HORIZONTAL_ALIGNMENT_LEFT, -1, intFont).x)
	var fltWidth := minf(fltText + fltHeight * 0.7, fltRoom)
	if fltText > fltWidth * 0.88:
		intFont = floori(intFont * fltWidth * 0.88 / fltText)
	for nodButton in nodButtonArray:
		nodButton.add_theme_font_size_override("font_size", intFont)
		nodButton.custom_minimum_size = Vector2(fltWidth, fltHeight)
	nodBar.add_theme_constant_override("separation", roundi(fltGap))
	nodBar.reset_size()
	nodBar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, roundi(fltMargin))
	# The loading screen's words and bar.
	nodTitle.add_theme_font_size_override("font_size", roundi(fltShort * 0.05))
	nodStage.add_theme_font_size_override("font_size", roundi(fltShort * 0.035))
	nodProgress.add_theme_font_size_override("font_size", roundi(fltShort * 0.035))
	nodProgress.custom_minimum_size = Vector2(fltShort * 0.8, fltShort * 0.055)


func _build_loading() -> void:
	nodLoading = ColorRect.new()
	(nodLoading as ColorRect).color = colBackground
	nodLoading.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(nodLoading)
	var nodPicture := TextureRect.new()
	nodPicture.texture = resLoadingPicture
	nodPicture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	nodPicture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	nodPicture.set_anchors_preset(Control.PRESET_FULL_RECT)
	nodLoading.add_child(nodPicture)
	# Text and bar in the empty part below the picture's icons.
	var nodCentre := CenterContainer.new()
	nodCentre.set_anchors_preset(Control.PRESET_FULL_RECT)
	nodCentre.anchor_top = 0.66
	nodLoading.add_child(nodCentre)
	var nodColumn := VBoxContainer.new()
	nodColumn.add_theme_constant_override("separation", 14)
	nodCentre.add_child(nodColumn)
	nodTitle = _add_label(nodColumn, "Building the clouds, please wait..." if nodClouds != null else "Preparing the street, please wait...", 28)
	nodProgress = ProgressBar.new()
	nodProgress.custom_minimum_size = Vector2(460, 24)
	nodProgress.max_value = 1.0
	nodProgress.step = 0.001
	nodColumn.add_child(nodProgress)
	nodStage = _add_label(nodColumn, "Starting", 15)


func _add_label(nodParent: Control, strText: String, intSize: int) -> Label:
	var nodLabel := Label.new()
	nodLabel.text = strText
	nodLabel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nodLabel.add_theme_font_size_override("font_size", intSize)
	nodParent.add_child(nodLabel)
	return nodLabel


func _build_bar() -> void:
	var nodRow := HBoxContainer.new()
	nodRow.add_theme_constant_override("separation", 8)
	nodRow.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
	nodRow.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(nodRow)
	nodBar = nodRow
	nodDemoLabel = _add_label(nodRow, "Demo:", 14)
	nodDemoLabel.visible = not bolTouch
	for intIndex in dicSceneArray.size():
		var nodButton := Button.new()
		var strName: String = dicSceneArray[intIndex]["name"]
		nodButton.text = strName if bolTouch else "F%d  %s" % [intIndex + 1, strName]  # no F keys on a phone
		nodButton.add_theme_font_size_override("font_size", 14)
		# No keyboard focus, or Space and the arrows would press it.
		nodButton.focus_mode = Control.FOCUS_NONE
		nodButton.disabled = _is_current(intIndex)
		nodButton.pressed.connect(_change_to.bind(intIndex))
		nodRow.add_child(nodButton)
		nodButtonArray.append(nodButton)


func _is_current(intIndex: int) -> bool:
	return dicSceneArray[intIndex]["path"] == owner.scene_file_path


func _unhandled_input(objEvent: InputEvent) -> void:
	if not (objEvent is InputEventKey and objEvent.pressed and not objEvent.echo):
		return
	var intIndex: int = objEvent.keycode - KEY_F1
	if intIndex >= 0 and intIndex < dicSceneArray.size():
		get_viewport().set_input_as_handled()
		_change_to(intIndex)
	elif objEvent.keycode == KEY_H and nodBar != null:
		nodBar.visible = not nodBar.visible


func _change_to(intIndex: int) -> void:
	if bolChanging or _is_current(intIndex):
		return
	bolChanging = true
	bolLoading = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var strName: String = dicSceneArray[intIndex]["name"]
	print("[WebClouds] Changing to demo: %s" % strName)
	nodLoading.visible = true
	nodLoading.modulate.a = 1.0
	nodTitle.text = "Loading %s, please wait..." % strName
	nodStage.text = "Opening the scene"
	nodProgress.value = 0.0
	# Get the loading screen drawn before the change holds up a frame.
	for intFrame in 2:
		await get_tree().process_frame
	var intError := get_tree().change_scene_to_file(dicSceneArray[intIndex]["path"])
	if intError != OK:
		push_error("[WebClouds] Could not open demo %s: %s" % [strName, error_string(intError)])
		nodLoading.visible = false
		bolChanging = false


func _on_front_progress(strStage: String, fltProgress: float) -> void:
	strFrontStage = strStage
	fltFrontProgress = fltProgress


func _on_gas_progress(fltProgress: float) -> void:
	nodProgress.value = maxf(nodProgress.value, fltProgress)
	nodStage.text = "Finding the walls  %d%%" % roundi(fltProgress * 100.0)


func _process(fltDelta: float) -> void:
	if not bolLoading:
		return
	if nodClouds == null:
		if nodGas == null or nodGas.bolReady:
			intFramesDone += 1
			if intFramesDone >= intExtraFrames:
				_reveal()
		return
	var bolFrontReady := nodFront == null or nodFront.bolReady
	nodProgress.value = maxf(nodProgress.value, nodClouds.get_forming_progress() * (1.0 if bolFrontReady else 0.9))
	if not nodClouds.bolReady:
		nodStage.text = "%s  %d%%" % [nodClouds.strBakeStage if nodClouds.strBakeStage != "" else "Loading cloud data", roundi(nodClouds.fltBakeProgress * 100.0)]
		return
	if not bolFrontReady:
		nodStage.text = "%s  %d%%" % [strFrontStage, roundi(fltFrontProgress * 100.0)]
		return
	nodStage.text = "Drawing the first frames"
	fltWaited += fltDelta
	if nodClouds.bolSettled:
		intFramesDone += 1
	if intFramesDone >= intExtraFrames or fltWaited > fltTimeoutSeconds:
		if not nodClouds.bolSettled:
			push_warning("[WebClouds] The clouds never reported finished; showing the scene anyway")
		_reveal()


func _reveal() -> void:
	bolLoading = false
	print("[WebClouds] Loading screen done")
	nodLoading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var objTween := create_tween()
	objTween.tween_property(nodLoading, "modulate:a", 0.0, fltRevealSeconds)
	objTween.tween_callback(_on_revealed)


func _on_revealed() -> void:
	if not bolChanging:
		nodLoading.visible = false
