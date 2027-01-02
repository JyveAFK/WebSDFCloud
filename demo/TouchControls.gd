class_name TouchControls
extends Control
## Touch controls for the demos: a thumb stick to fly, up and down buttons, drag
## anywhere else to look, and a grid of buttons for the scene's own actions.
##
## DemoShell adds this on phones and tablets. Every finger is followed on its
## own, so you can fly, look and tap at once. (Godot's Button only hears the
## first finger, so the buttons here are pictures and the hits are worked out in
## _unhandled_input.) Action buttons send the key the demo already listens for.

const colStick := Color(0.0, 0.0, 0.0, 0.35)
const colKnob := Color(1.0, 1.0, 1.0, 0.55)
const intColumns := 2
## The stick pulled this many times its radius flies fast.
const fltFastPull := 1.8
const fltFastBoost := 5.0

var nodCamera: Camera3D
## Scene actions, in order: [text, key], or [text, [key, key, ...]] to go to
## the next one with every tap.
var varActionArray: Array = []
## Space at the bottom for the demo bar, in pixels.
var fltBarHeight: float = 0.0

var nodButtonArray: Array[Button] = []
var intTapArray := PackedInt32Array()
var nodUp: Button
var nodDown: Button
var vc2StickCentre: Vector2
var fltStickRadius: float = 50.0
var vc2Knob: Vector2
## Finger index -> "stick", "look", or the Button it is on.
var dicFinger: Dictionary = {}


## Phones and tablets, as an app or in a browser. (An iPad's browser says it is
## a Mac, but Macs have no touch screen.) "-- --touch" tries it on a computer.
static func is_touch_device() -> bool:
	if OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return true
	if OS.has_feature("web_macos") and DisplayServer.is_touchscreen_available():
		return true
	return OS.get_cmdline_user_args().has("--touch")


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	for varAction: Array in varActionArray:
		nodButtonArray.append(_add_button(varAction[0]))
		intTapArray.append(0)
	nodUp = _add_button("Up")
	nodDown = _add_button("Down")
	if nodCamera != null:
		nodCamera.bolTouch = true


func _add_button(strText: String) -> Button:
	var nodButton := Button.new()
	nodButton.text = strText
	nodButton.focus_mode = FOCUS_NONE
	nodButton.mouse_filter = MOUSE_FILTER_IGNORE
	nodButton.clip_text = true
	add_child(nodButton)
	return nodButton


## Place everything for the screen as it is now. One "point" is the size it has
## on a phone about 390 points across.
func fit(vc2Screen: Vector2) -> void:
	_let_go()
	var fltPoint := minf(vc2Screen.x, vc2Screen.y) / 390.0
	var fltMargin := 16.0 * fltPoint
	var fltGap := 8.0 * fltPoint
	var fltBottom := vc2Screen.y - fltBarHeight - fltMargin
	# Actions: a grid in the bottom right corner, filled from the top.
	var intRows := ceili(float(nodButtonArray.size()) / intColumns)
	var vc2Size := Vector2(92.0, 42.0) * fltPoint
	var vc2Corner := Vector2(vc2Screen.x - fltMargin - intColumns * vc2Size.x - (intColumns - 1) * fltGap, fltBottom - intRows * vc2Size.y - (intRows - 1) * fltGap)
	for intIndex in nodButtonArray.size():
		@warning_ignore("integer_division")
		var vc2Place := Vector2(intIndex % intColumns, intIndex / intColumns)
		_place(nodButtonArray[intIndex], vc2Corner + vc2Place * (vc2Size + Vector2.ONE * fltGap), vc2Size, 15.0 * fltPoint)
	# The stick in the bottom left corner, up and down above it.
	fltStickRadius = 52.0 * fltPoint
	vc2StickCentre = Vector2(fltMargin + fltStickRadius, fltBottom - fltStickRadius)
	var vc2Half := Vector2(fltStickRadius - fltGap * 0.5, 42.0 * fltPoint)
	var vc2Above := Vector2(fltMargin, fltBottom - fltStickRadius * 2.0 - fltGap * 1.5 - vc2Half.y)
	_place(nodUp, vc2Above, vc2Half, 14.0 * fltPoint)
	_place(nodDown, vc2Above + Vector2(vc2Half.x + fltGap, 0.0), vc2Half, 14.0 * fltPoint)
	queue_redraw()


func _place(nodButton: Button, vc2Place: Vector2, vc2Size: Vector2, fltFont: float) -> void:
	nodButton.add_theme_font_size_override("font_size", roundi(fltFont))
	nodButton.position = vc2Place
	nodButton.size = vc2Size


func _draw() -> void:
	draw_circle(vc2StickCentre, fltStickRadius, colStick)
	draw_arc(vc2StickCentre, fltStickRadius, 0.0, TAU, 48, colKnob, maxf(fltStickRadius * 0.03, 1.0), true)
	draw_circle(vc2StickCentre + vc2Knob.limit_length(1.0) * fltStickRadius * 0.7, fltStickRadius * 0.42, colKnob)


func _unhandled_input(objEvent: InputEvent) -> void:
	if objEvent is InputEventScreenTouch:
		var objTouch := objEvent as InputEventScreenTouch
		if objTouch.pressed:
			_finger_down(objTouch.index, objTouch.position)
		else:
			_finger_up(objTouch.index)
	elif objEvent is InputEventScreenDrag:
		var objDrag := objEvent as InputEventScreenDrag
		var varRole: Variant = dicFinger.get(objDrag.index)
		if varRole is String and varRole == "stick":
			_move_stick(objDrag.position)
		elif varRole is String and varRole == "look" and nodCamera != null:
			nodCamera.look_by(objDrag.relative)


## A finger lifted over something else, such as the demo bar, must still let go.
func _input(objEvent: InputEvent) -> void:
	if objEvent is InputEventScreenTouch and not objEvent.pressed:
		_finger_up((objEvent as InputEventScreenTouch).index)


func _finger_down(intFinger: int, vc2Place: Vector2) -> void:
	_finger_up(intFinger)
	for nodButton: Button in nodButtonArray + [nodUp, nodDown]:
		if nodButton.get_global_rect().has_point(vc2Place):
			dicFinger[intFinger] = nodButton
			nodButton.modulate = Color(1.7, 1.7, 1.7)
			if nodButton == nodUp or nodButton == nodDown:
				_update_lift()
			else:
				_do_action(nodButtonArray.find(nodButton))
			return
	if vc2Place.distance_to(vc2StickCentre) < fltStickRadius * 1.35 and not dicFinger.values().has("stick"):
		dicFinger[intFinger] = "stick"
		_move_stick(vc2Place)
	else:
		dicFinger[intFinger] = "look"


func _finger_up(intFinger: int) -> void:
	if not dicFinger.has(intFinger):
		return
	var varRole: Variant = dicFinger[intFinger]
	dicFinger.erase(intFinger)
	if varRole is Button:
		(varRole as Button).modulate = Color.WHITE
		_update_lift()
	elif varRole == "stick":
		_move_stick(vc2StickCentre)


func _let_go() -> void:
	for intFinger: int in dicFinger.keys():
		_finger_up(intFinger)


func _move_stick(vc2Place: Vector2) -> void:
	vc2Knob = (vc2Place - vc2StickCentre) / fltStickRadius
	queue_redraw()
	if nodCamera == null:
		return
	# A little slack in the middle, then gently up to full speed at the rim.
	var fltPull := vc2Knob.length()
	var fltSpeed := pow(clampf((fltPull - 0.12) / 0.88, 0.0, 1.0), 1.6) * (fltFastBoost if fltPull > fltFastPull else 1.0)
	var vc2Way := vc2Knob.normalized() * fltSpeed
	nodCamera.vc3TouchMove = Vector3(vc2Way.x, nodCamera.vc3TouchMove.y, vc2Way.y)


func _update_lift() -> void:
	if nodCamera != null:
		nodCamera.vc3TouchMove.y = float(dicFinger.values().has(nodUp)) - float(dicFinger.values().has(nodDown))


func _do_action(intIndex: int) -> void:
	var varKey: Variant = varActionArray[intIndex][1]
	if varKey is Array:
		varKey = varKey[intTapArray[intIndex] % varKey.size()]
	intTapArray[intIndex] += 1
	for bolDown: bool in [true, false]:
		var objKey := InputEventKey.new()
		objKey.keycode = varKey
		objKey.pressed = bolDown
		Input.parse_input_event(objKey)


func _notification(intWhat: int) -> void:
	# Switched to another app mid-touch: the lift is never heard.
	if intWhat == NOTIFICATION_APPLICATION_FOCUS_OUT or intWhat == NOTIFICATION_APPLICATION_PAUSED:
		_let_go()
