extends Camera3D
## Simple fly camera. Click to look round (either button captures the mouse, Esc
## or leaving the window releases it), WASD to move, Q/E down/up, Shift fast, wheel = speed.
## On touch screens TouchControls drives it instead.

@export var fltSpeed: float = 220.0
@export var fltMouseSensitivity: float = 0.0025

var fltYaw: float = 0.0
var fltPitch: float = 0.0
## Set by TouchControls. Movement: right, up, back, each up to 1 (more = fast).
var bolTouch: bool = false
var vc3TouchMove: Vector3 = Vector3.ZERO


func _ready() -> void:
	fltYaw = rotation.y
	fltPitch = rotation.x


func _unhandled_input(objEvent: InputEvent) -> void:
	if bolTouch and objEvent.device == InputEvent.DEVICE_ID_EMULATION:
		return  # a finger pretending to be a mouse
	if objEvent is InputEventMouseButton:
		var objButton := objEvent as InputEventMouseButton
		if objButton.pressed and objButton.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			# The system can let go of the mouse without Godot noticing, and asking
			# for the mode it thinks it is in does nothing: release it first.
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		elif objButton.pressed and objButton.button_index == MOUSE_BUTTON_WHEEL_UP:
			fltSpeed = minf(fltSpeed * 1.25, 20000.0)
		elif objButton.pressed and objButton.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			fltSpeed = maxf(fltSpeed / 1.25, 5.0)
	elif objEvent is InputEventMouseMotion:
		var objMotion := objEvent as InputEventMouseMotion
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			fltYaw -= objMotion.relative.x * fltMouseSensitivity
			fltPitch = clampf(fltPitch - objMotion.relative.y * fltMouseSensitivity, -1.5, 1.5)
			rotation = Vector3(fltPitch, fltYaw, 0.0)
	elif objEvent is InputEventKey and objEvent.pressed and objEvent.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _notification(intWhat: int) -> void:
	if intWhat == NOTIFICATION_APPLICATION_FOCUS_OUT:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Turn by a finger's movement in pixels.
func look_by(vc2Pixels: Vector2) -> void:
	var fltTurn := deg_to_rad(fov) / get_viewport().get_visible_rect().size.y * 1.4
	fltYaw -= vc2Pixels.x * fltTurn
	fltPitch = clampf(fltPitch - vc2Pixels.y * fltTurn, -1.5, 1.5)
	rotation = Vector3(fltPitch, fltYaw, 0.0)


func look_from(vc3From: Vector3, vc3Target: Vector3) -> void:
	global_position = vc3From
	look_at(vc3Target, Vector3.UP)
	fltYaw = rotation.y
	fltPitch = rotation.x


func _process(fltDelta: float) -> void:
	if vc3TouchMove != Vector3.ZERO:
		global_position += global_transform.basis * vc3TouchMove * fltSpeed * fltDelta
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
	if vc3Move == Vector3.ZERO:
		return
	var fltBoost := 5.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0
	global_position += global_transform.basis * vc3Move.normalized() * fltSpeed * fltBoost * fltDelta
