class_name WebPusher
extends Node3D
## Shoves clouds (WebCloudRenderer) and gas (WebGasField) aside.
##
## On a ship or vehicle: add this node as a child, set fltRadius a bit larger
## than the hull. It opens a hole that is dragged along and closes behind it.
## For a blast, call the static explode(): cloud and gas are thrown outward,
## then settle back.
##
## The renderers find pushers by themselves. The 8 that matter most to each
## renderer are used; ones too small to see from the camera are ignored.

const strGroup := "web_pushers"
## Keep these three the same as in web_push.gdshaderinc.
const intMaxPushers := 8
const fltReach := 2.2
const fltStretch := 2.05

## Size of the hole in metres. Cloud and gas are moved out to 2.2 times this.
@export var fltRadius: float = 100.0
## Seconds the wake takes to close behind a moving pusher.
@export var fltWakeSeconds: float = 3.0
## Longest wake, in radii.
@export_range(0.0, 40.0) var fltMaxWake: float = 12.0
## 0 = pushes nothing, 1 = full hole. Animate it to open or close the hole.
@export_range(0.0, 1.0) var fltStrength: float = 1.0
@export var bolPushClouds: bool = true
@export var bolPushGas: bool = true

var _vc3Tail: Vector3
var _bolTailSet: bool = false
var _fltLastRadius: float = 0.0
var _fltChange: float = 0.0
## Blast timing; fltBlastSeconds 0 = an ordinary pusher.
var _fltBlastAge: float = 0.0
var _fltBlastSeconds: float = 0.0
var _fltSettleSeconds: float = 0.0


## Throw cloud and gas outward from a point, then let it settle back. The node
## frees itself. nodParent is any node that stays in the scene (and moves with
## it, if you use a floating origin).
static func explode(nodParent: Node, vc3ScenePos: Vector3, fltBlastRadius: float, fltSettle: float = 6.0) -> WebPusher:
	var nodPusher := WebPusher.new()
	nodPusher.name = "Blast"
	nodPusher.fltRadius = fltBlastRadius
	nodPusher.fltMaxWake = 0.0
	# Big blasts take longer to open: 0.15 s for 3 m, about 1 s for 400 m.
	nodPusher._fltBlastSeconds = clampf(0.09 * pow(fltBlastRadius, 0.42), 0.12, 2.5)
	nodPusher._fltSettleSeconds = maxf(fltSettle, 0.1)
	nodPusher.fltStrength = 0.0
	nodParent.add_child(nodPusher)
	nodPusher.global_position = vc3ScenePos
	print("[WebPusher] Blast: %.0f m, opens in %.2f s, settles in %.1f s" % [fltBlastRadius, nodPusher._fltBlastSeconds, fltSettle])
	return nodPusher


func _init() -> void:
	add_to_group(strGroup)


func _process(fltDelta: float) -> void:
	if _fltBlastSeconds > 0.0:
		_fltBlastAge += fltDelta
		var fltOpen := 1.0 - pow(1.0 - minf(_fltBlastAge / _fltBlastSeconds, 1.0), 3.0)
		var fltClosing := clampf((_fltBlastAge - _fltBlastSeconds) / _fltSettleSeconds, 0.0, 1.0)
		# Drifts back slowly at first, then gently to a stop.
		fltStrength = fltOpen * (1.0 - smoothstep(0.0, 1.0, fltClosing))
		if fltClosing >= 1.0:
			queue_free()
	var vc3Head := global_position
	var fltMaxLength := fltMaxWake * fltRadius
	if not _bolTailSet or vc3Head.distance_to(_vc3Tail) > maxf(fltMaxLength, fltRadius) * 4.0:
		_vc3Tail = vc3Head  # just added, or moved in one jump
		_bolTailSet = true
	var vc3Before := _vc3Tail
	_vc3Tail = _vc3Tail.lerp(vc3Head, 1.0 - exp(-fltDelta / maxf(fltWakeSeconds * 0.5, 0.001)))
	var vc3Wake := _vc3Tail - vc3Head
	if vc3Wake.length() > fltMaxLength:
		_vc3Tail = vc3Head + vc3Wake.normalized() * fltMaxLength
	# How much the hole changed this frame, for renderers that blend frames.
	var fltNow := fltRadius * fltStrength
	var fltStep := absf(fltNow - _fltLastRadius) + vc3Before.distance_to(_vc3Tail)
	_fltLastRadius = fltNow
	_fltChange = clampf(fltStep / maxf(fltRadius * 0.04, 0.001), 0.0, 1.0)


## Call after a floating origin moved the scene by -vc3Shift. The cloud renderer
## does this for all pushers in its own shift_origin().
func shift_origin(vc3Shift: Vector3) -> void:
	_vc3Tail -= vc3Shift


## Scene position and hole radius at the pusher.
func get_head() -> Vector4:
	var vc3Head := global_position
	return Vector4(vc3Head.x, vc3Head.y, vc3Head.z, fltRadius * fltStrength)


## The same at the end of its wake.
func get_tail() -> Vector4:
	var vc3Head := global_position
	var vc3Tail := _vc3Tail if _bolTailSet else vc3Head
	# Narrows to nothing over a long wake; a short one is hardly a taper at all.
	var fltTaper := minf(vc3Head.distance_to(vc3Tail) / maxf(fltRadius * 2.5, 0.001), 1.0)
	return Vector4(vc3Tail.x, vc3Tail.y, vc3Tail.z, fltRadius * fltStrength * (1.0 - fltTaper))


func get_change() -> float:
	return _fltChange


## The pushers that matter near a point, strongest first, at most 8.
static func collect(nodAny: Node, vc3Near: Vector3, bolForGas: bool, fltSmallest: float = 0.002) -> Array[WebPusher]:
	var nodFoundArray: Array[WebPusher] = []
	var dicScore := {}
	for nodEach in nodAny.get_tree().get_nodes_in_group(strGroup):
		var nodPusher := nodEach as WebPusher
		if nodPusher == null or not nodPusher.is_visible_in_tree() or not (nodPusher.bolPushGas if bolForGas else nodPusher.bolPushClouds):
			continue
		var fltHole := nodPusher.fltRadius * nodPusher.fltStrength
		var fltScore := fltHole / maxf(nodPusher.global_position.distance_to(vc3Near), nodPusher.fltRadius)
		if fltHole < 0.01 or fltScore < fltSmallest:
			continue
		dicScore[nodPusher] = fltScore
		nodFoundArray.append(nodPusher)
	if nodFoundArray.size() > 1:
		nodFoundArray.sort_custom(func(nodA: WebPusher, nodB: WebPusher) -> bool: return dicScore[nodA] > dicScore[nodB])
	if nodFoundArray.size() > intMaxPushers:
		nodFoundArray.resize(intMaxPushers)
	return nodFoundArray


## Send pushers to a shader that includes web_push.gdshaderinc. vc3Origin is
## taken off their positions (the gas works in its own field space).
static func set_uniforms(resMaterial: ShaderMaterial, nodPusherArray: Array[WebPusher], vc3Origin: Vector3 = Vector3.ZERO) -> void:
	resMaterial.set_shader_parameter("intPusherCount", nodPusherArray.size())
	if nodPusherArray.is_empty():
		return
	var vc4HeadArray := PackedVector4Array()
	var vc4TailArray := PackedVector4Array()
	var fltChangeArray := PackedFloat32Array()
	var vc4Origin := Vector4(vc3Origin.x, vc3Origin.y, vc3Origin.z, 0.0)
	for nodPusher in nodPusherArray:
		vc4HeadArray.append(nodPusher.get_head() - vc4Origin)
		vc4TailArray.append(nodPusher.get_tail() - vc4Origin)
		fltChangeArray.append(nodPusher.get_change())
	vc4HeadArray.resize(intMaxPushers)
	vc4TailArray.resize(intMaxPushers)
	fltChangeArray.resize(intMaxPushers)
	resMaterial.set_shader_parameter("vc4PushHeadArray", vc4HeadArray)
	resMaterial.set_shader_parameter("vc4PushTailArray", vc4TailArray)
	resMaterial.set_shader_parameter("fltPushChangeArray", fltChangeArray)


## Where the cloud or gas now at a scene position came from (push_at() in the
## shader). Returns xyz = that place, w = metres inside a hole (<= 0 outside).
static func look_up(vc3ScenePos: Vector3, nodPusherArray: Array[WebPusher]) -> Vector4:
	var vc3From := vc3ScenePos
	var fltHole := -1.0e9
	for objEach: Variant in nodPusherArray:
		if not is_instance_valid(objEach):
			continue  # a blast that has just finished
		var nodPusher: WebPusher = objEach
		var vc4Head := nodPusher.get_head()
		var vc4Tail := nodPusher.get_tail()
		var vc3Head := Vector3(vc4Head.x, vc4Head.y, vc4Head.z)
		var vc3Wake := Vector3(vc4Tail.x, vc4Tail.y, vc4Tail.z) - vc3Head
		var fltAlong := clampf((vc3From - vc3Head).dot(vc3Wake) / maxf(vc3Wake.length_squared(), 0.0001), 0.0, 1.0)
		var vc3Axis := vc3Head + vc3Wake * fltAlong
		var fltHoleRadius := maxf(lerpf(vc4Head.w, vc4Tail.w, fltAlong), 0.001)
		var vc3Out := vc3From - vc3Axis
		var fltDist := maxf(vc3Out.length(), 0.0001)
		if fltDist >= fltHoleRadius * fltReach:
			continue
		vc3From = vc3Axis + vc3Out / fltDist * maxf(fltDist - fltHoleRadius, 0.0) * fltReach / (fltReach - 1.0)
		fltHole = maxf(fltHole, fltHoleRadius - fltDist)
	return Vector4(vc3From.x, vc3From.y, vc3From.z, fltHole)
