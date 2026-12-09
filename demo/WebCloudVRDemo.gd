extends Node3D
## WebClouds VR demo. Starts OpenXR if a headset/runtime is available, else
## runs on the flat screen so it can be tried without a headset.
##
## Headset: left stick flies where you look, right stick left/right snap-turns,
## right trigger = fast. Flat: click to capture the mouse, WASD/QE, Shift fast.
## Run with `-- --capture=<dir>` (flat only) to save screenshots and quit.

@onready var nodOrigin: XROrigin3D = $XROrigin3D
@onready var nodCamera: XRCamera3D = $XROrigin3D/XRCamera3D
@onready var nodLeftHand: XRController3D = $XROrigin3D/LeftHand
@onready var nodRightHand: XRController3D = $XROrigin3D/RightHand
@onready var nodClouds: WebCloudVRRenderer = $WebCloudVRRenderer
@onready var nodHud: Label = $Hud/HudLabel
@onready var nodSun: DirectionalLight3D = $Sun

@export var fltSpeed: float = 120.0
@export var fltSnapTurnDegrees: float = 30.0
## Sun position: azimuth and elevation in radians.
@export var fltSunAzimuth: float = 0.9
@export var fltSunElevation: float = 0.45

var bolXr: bool = false
var bolTurnLatched: bool = false
var fltYaw: float = 0.0
var fltPitch: float = 0.0
var strCaptureDir: String = ""


func _ready() -> void:
	for strArg in OS.get_cmdline_user_args():
		if strArg.begins_with("--capture="):
			strCaptureDir = strArg.trim_prefix("--capture=")
	var vc3SunDir := Vector3(cos(fltSunAzimuth) * cos(fltSunElevation), sin(fltSunElevation), sin(fltSunAzimuth) * cos(fltSunElevation))
	nodSun.look_at_from_position(Vector3.ZERO, -vc3SunDir, Vector3.UP)
	var objXr := XRServer.find_interface("OpenXR")
	if strCaptureDir == "" and objXr != null and objXr.is_initialized():
		get_viewport().use_xr = true
		# The headset sets the pace; the monitor's vsync must not hold it back.
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		bolXr = true
		print("[WebClouds VR] OpenXR running: %s" % objXr.get_name())
	else:
		print("[WebClouds VR] No XR runtime/headset: flat-screen mode")
	nodHud.visible = not bolXr
	nodHud.text = "WebClouds VR: preparing cloud data..."
	if not nodClouds.bolReady:
		await nodClouds.ready_to_render
	_place_scene()
	if strCaptureDir != "":
		_run_capture()


func _place_scene() -> void:
	var resData := nodClouds.resCloudData
	var vc3Start := _find_clear_spot(resData, 2300.0, 500.0, 1100.0)
	var vc3Toward := _nearest_cloud_direction(resData, vc3Start)
	nodOrigin.global_position = vc3Start
	fltYaw = atan2(-vc3Toward.x, -vc3Toward.z)
	nodOrigin.rotation = Vector3(0.0, fltYaw, 0.0)
	nodCamera.rotation = Vector3.ZERO
	print("[WebClouds VR] Start %s, facing the nearest cloud" % vc3Start)
	# Depth ladder: ships 60 m in front of the cloud, then 30, 90 and 250 m inside.
	var vc3Right := nodOrigin.global_transform.basis.x
	var fltLadderArray := PackedFloat32Array([-60.0, 30.0, 90.0, 250.0])
	for intRung in fltLadderArray.size():
		var vc3Dir := (vc3Toward + vc3Right * (-0.15 + 0.1 * intRung) + Vector3.UP * 0.02).normalized()
		var fltEntry := _march_until(resData, vc3Start, vc3Dir, 0.0)
		_add_ship(vc3Start + vc3Dir * (fltEntry + fltLadderArray[intRung]), vc3Right)


func _process(fltDelta: float) -> void:
	if bolXr:
		_move_xr(fltDelta)
	else:
		_move_flat(fltDelta)
	if nodHud.visible and nodClouds.bolReady:
		nodHud.text = "WebClouds VR (flat-screen mode)   %d fps   cloud image %dx%d   XR %s\nClick look  WASD QE move  Shift fast" % [Engine.get_frames_per_second(), nodClouds.vc2iCloudSize.x, nodClouds.vc2iCloudSize.y, "on" if nodClouds.bolXrActive else "off"]


func _move_xr(fltDelta: float) -> void:
	var vc2Move := nodLeftHand.get_vector2("primary")
	if vc2Move.length() > 0.15:
		var trnHead := nodCamera.global_transform.basis
		var vc3Move := (-trnHead.z * vc2Move.y + trnHead.x * vc2Move.x)
		var fltBoost := 5.0 if nodRightHand.get_float("trigger") > 0.5 else 1.0
		nodOrigin.global_position += vc3Move * fltSpeed * fltBoost * fltDelta
	# Snap turn around the head, not the origin, so you don't slide sideways.
	var fltTurn := nodRightHand.get_vector2("primary").x
	if absf(fltTurn) > 0.7 and not bolTurnLatched:
		bolTurnLatched = true
		var vc3Head := nodCamera.global_position
		var fltAngle := deg_to_rad(-fltSnapTurnDegrees * signf(fltTurn))
		var trnOrigin := nodOrigin.global_transform
		trnOrigin.origin -= vc3Head
		trnOrigin = trnOrigin.rotated(Vector3.UP, fltAngle)
		trnOrigin.origin += vc3Head
		nodOrigin.global_transform = trnOrigin
	elif absf(fltTurn) < 0.3:
		bolTurnLatched = false


func _move_flat(fltDelta: float) -> void:
	var vc3Move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		vc3Move.z -= 1.0
	if Input.is_key_pressed(KEY_S):
		vc3Move.z += 1.0
	if Input.is_key_pressed(KEY_A):
		vc3Move.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		vc3Move.x += 1.0
	if Input.is_key_pressed(KEY_E):
		vc3Move.y += 1.0
	if Input.is_key_pressed(KEY_Q):
		vc3Move.y -= 1.0
	if vc3Move != Vector3.ZERO:
		var fltBoost := 5.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0
		nodOrigin.global_position += nodCamera.global_transform.basis * vc3Move.normalized() * fltSpeed * fltBoost * fltDelta


func _unhandled_input(objEvent: InputEvent) -> void:
	if bolXr:
		return
	if objEvent is InputEventMouseButton and objEvent.pressed and objEvent.button_index == MOUSE_BUTTON_LEFT:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif objEvent is InputEventKey and objEvent.pressed and objEvent.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif objEvent is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		fltYaw -= objEvent.relative.x * 0.0025
		fltPitch = clampf(fltPitch - objEvent.relative.y * 0.0025, -1.5, 1.5)
		nodOrigin.rotation = Vector3(0.0, fltYaw, 0.0)
		nodCamera.rotation = Vector3(fltPitch, 0.0, 0.0)


# ---------------------------------------------------------------------------

func _find_clear_spot(resData: WebCloudData, fltAltitude: float, fltMinDist: float, fltMaxDist: float) -> Vector3:
	for intZ in 40:
		for intX in 40:
			var vc3P := Vector3((intX + 0.5) / 40.0 * resData.fltTileSize, fltAltitude, (intZ + 0.5) / 40.0 * resData.fltTileSize)
			var fltDist := resData.get_signed_distance(vc3P)
			if fltDist > fltMinDist and fltDist < fltMaxDist:
				return vc3P
	return Vector3(1000.0, fltAltitude, 1000.0)


func _nearest_cloud_direction(resData: WebCloudData, vc3From: Vector3) -> Vector3:
	var vc3Best := Vector3.FORWARD
	var fltBestDist := INF
	for intAngle in 32:
		var fltA := intAngle / 32.0 * TAU
		var vc3Dir := Vector3(cos(fltA), 0.0, sin(fltA))
		var fltHit := _march_until(resData, vc3From, vc3Dir, 0.0)
		if fltHit < fltBestDist:
			fltBestDist = fltHit
			vc3Best = vc3Dir
	return vc3Best


## Distance along a ray until it enters cloud, stepping by the SDF.
func _march_until(resData: WebCloudData, vc3From: Vector3, vc3Dir: Vector3, fltStart: float) -> float:
	var fltT := fltStart
	for intStep in 400:
		var fltDist := resData.get_signed_distance(vc3From + vc3Dir * fltT)
		if fltDist < 0.0:
			return fltT
		fltT += maxf(fltDist * 0.8, 25.0)
		if fltT > 20000.0:
			break
	return fltT


func _add_ship(vc3Pos: Vector3, vc3Forward: Vector3) -> void:
	var nodShip := Node3D.new()
	var resHull := StandardMaterial3D.new()
	resHull.albedo_color = Color(0.55, 0.6, 0.68)
	resHull.metallic = 0.4
	resHull.roughness = 0.5
	for dicPart: Dictionary in [
		{"size": Vector3(16, 7, 60), "pos": Vector3.ZERO},
		{"size": Vector3(8, 6, 14), "pos": Vector3(0, 6, 10)},
		{"size": Vector3(44, 1.5, 14), "pos": Vector3(0, -1, 12)},
	]:
		var nodPart := MeshInstance3D.new()
		var resBox := BoxMesh.new()
		resBox.size = dicPart["size"] * 1.6
		nodPart.mesh = resBox
		nodPart.material_override = resHull
		nodPart.position = dicPart["pos"] * 1.6
		nodShip.add_child(nodPart)
	add_child(nodShip)
	nodShip.global_position = vc3Pos
	nodShip.look_at(vc3Pos + vc3Forward, Vector3.UP)


# ---------------------------------------------------------------------------
# Capture mode (flat): screenshots for automated checks.
# ---------------------------------------------------------------------------

func _run_capture() -> void:
	DirAccess.make_dir_recursive_absolute(strCaptureDir)
	nodHud.visible = false
	nodClouds.skip_fade()
	await _wait_frames(30)
	_save_shot("vr_flat_start")
	# Look up and to the side: checks the direction lookup off-centre.
	nodCamera.rotation = Vector3(0.25, 0.0, 0.0)
	nodOrigin.rotation = Vector3(0.0, fltYaw + 0.6, 0.0)
	await _wait_frames(30)
	_save_shot("vr_flat_turned")
	print("[WebClouds VR] Capture finished: %s" % strCaptureDir)
	get_tree().quit()


func _wait_frames(intCount: int) -> void:
	for intIndex in intCount:
		await get_tree().process_frame


func _save_shot(strName: String) -> void:
	var strPath := strCaptureDir.path_join(strName + ".png")
	get_viewport().get_texture().get_image().save_png(strPath)
	print("[WebClouds VR] Saved %s" % strPath)
