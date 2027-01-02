class_name WebCloudFront
extends Node3D
## A moving dust / fog front (storm wall) drawn by WebCloudRenderer.
##
## Add it anywhere in the scene. Its position is where the middle of the wall
## meets the ground, and it faces and moves along its -Z axis. Moving it needs
## no re-bake: the renderer samples the same volume through this node's
## transform, and cloud shadows and gameplay queries follow. Scale is ignored.
##
## Changing SHAPE is a morph between two baked volumes: morph_to(), or list
## some in resMorphDataArray and set fltMorphInterval.
##
## The renderer draws one front at a time: the nearest visible one.

## Emitted when the shape data is ready to draw (after a bake, if one was needed).
signal front_ready
## Emitted during a start-up or background bake.
signal bake_progress(strStage: String, fltProgress: float)
## Emitted when a morph has finished.
signal morph_finished
## Emitted when the camera goes into the front (true) or comes out (false).
signal engulfed_changed(bolInside: bool)

const strGroup := "web_cloud_fronts"

## Baked shape. If empty or unbaked, one is baked at start-up.
@export var resFrontData: WebCloudFrontData

@export_group("Movement")
## Speed along -Z in metres per second (a real dust storm: 15 to 25).
@export var fltSpeed: float = 20.0
## Turn off to hold the wall still (its surface keeps boiling).
@export var bolMoving: bool = true
## How fast the billows climb the face and roll back over the top (metres per second).
@export var fltRollSpeed: float = 14.0

@export_group("Dust look")
## Colour of the dust. Light that bounces inside it more than once is tinted
## more than once, so shaded folds come out darker and redder.
@export var colDust: Color = Color(0.86, 0.6, 0.44)
## How quickly light is lost inside the dust (per metre at full density).
@export_range(0.0, 0.2, 0.001) var fltExtinction: float = 0.03
## How much the billows carve into the baked shape.
@export_range(0.0, 1.0) var fltErosion: float = 0.62
## Extra ragged erosion at the edges.
@export_range(0.0, 1.0) var fltEdgeErosion: float = 0.35
## Billow and wisp frequencies (1 / metres).
@export var fltDetailScaleLow: float = 0.0013
@export var fltDetailScaleHigh: float = 0.0052
## Overall amount 0..1: lower it to let the front thin out and vanish.
@export_range(0.0, 1.0) var fltStrength: float = 1.0

@export_group("Shape changes")
## Shapes to morph through in turn. All need the same box as resFrontData.
@export var resMorphDataArray: Array[WebCloudFrontData] = []
## Seconds between automatic morphs (0 = never).
@export var fltMorphInterval: float = 0.0
## Seconds a morph takes.
@export var fltMorphSeconds: float = 30.0

@export_group("When the camera is inside")
## If set, this environment's fog, ambient light and sky follow how deep the
## camera is in the dust. The original values come back afterwards.
@export var nodWorldEnvironment: WorldEnvironment
## Fog density at full strength (Environment fog, per metre).
@export var fltInsideFogDensity: float = 0.012
## Ambient light and sky brightness left at full strength.
@export_range(0.0, 1.0) var fltInsideBrightness: float = 0.35
## Seconds to follow a change in dust around the camera.
@export var fltInsideFollowSeconds: float = 1.5

var bolReady: bool = false
## 0..1: how deep in dust the camera is, smoothed. Use it for sound or a HUD.
var fltEngulfed: float = 0.0
## The shape being morphed to (null = none) and how far along it is, 0..1.
var resNextData: WebCloudFrontData
var fltMorph: float = 0.0

var _bolBaking: bool = false
var _objBakeThread: Thread
var _resThreadBaker: WebCloudBaker
var _bolInside: bool = false
var _fltMorphRate: float = 0.0
var _fltMorphTimer: float = 0.0
var _intMorphIndex: int = 0
var _fltRoll: float = 0.0
var _dicSavedEnvironment: Dictionary = {}


func _ready() -> void:
	add_to_group(strGroup)
	if resFrontData == null:
		resFrontData = WebCloudFrontData.new()
	if not resFrontData.is_baked():
		await _bake(resFrontData)
	bolReady = true
	print("[WebClouds] Front %s ready" % name)
	front_ready.emit()


func _exit_tree() -> void:
	_restore_environment()


func _notification(intWhat: int) -> void:
	# A thread must be joined before this node goes; cancelling keeps that short.
	if intWhat == NOTIFICATION_PREDELETE and _objBakeThread != null:
		_resThreadBaker.bolCancel = true
		_objBakeThread.wait_to_finish()


## Bakes on a background thread, so frames stay smooth. Web exports without
## thread support bake on the main thread instead, a few milliseconds a frame.
func _bake(resData: WebCloudFrontData) -> void:
	_bolBaking = true
	if OS.has_feature("threads"):
		_resThreadBaker = WebCloudBaker.new(null, 0)
		# Deferred: the signal is emitted on the thread, but must arrive on the main one.
		_resThreadBaker.progress_changed.connect(_on_bake_progress, CONNECT_DEFERRED)
		_objBakeThread = Thread.new()
		_objBakeThread.start(_resThreadBaker.bake_front.bind(resData), Thread.PRIORITY_LOW)
		while _objBakeThread.is_alive():
			await Engine.get_main_loop().process_frame
		_objBakeThread.wait_to_finish()
		_objBakeThread = null
		_resThreadBaker = null
	else:
		var resBaker := WebCloudBaker.new(get_tree(), 5)
		resBaker.progress_changed.connect(_on_bake_progress)
		await resBaker.bake_front(resData)
	# Send the shape to the GPU now, on a frame of its own, not as the morph starts.
	resData.get_shape_texture()
	await Engine.get_main_loop().process_frame
	_bolBaking = false


func _on_bake_progress(strStage: String, fltProgress: float) -> void:
	bake_progress.emit(strStage, fltProgress)


func _process(fltDelta: float) -> void:
	if not bolReady:
		return
	if bolMoving:
		global_position += -get_front_transform().basis.z * fltSpeed * fltDelta
	_fltRoll += fltRollSpeed * fltDelta
	_update_morph(fltDelta)
	_update_engulfed(fltDelta)


# ---------------------------------------------------------------------------
# Shape changes
# ---------------------------------------------------------------------------

## Morph into another baked shape over fltSeconds. False if it can't: not
## ready, a morph is running, or the shape is unbaked or has a different box.
func morph_to(resData: WebCloudFrontData, fltSeconds: float = fltMorphSeconds) -> bool:
	if not bolReady or resNextData != null or resData == null or not resData.is_baked():
		return false
	if not resFrontData.is_compatible_with(resData):
		push_warning("[WebClouds] Front morph skipped: the two shapes have different box sizes")
		return false
	resNextData = resData
	fltMorph = 0.0
	_fltMorphRate = 1.0 / maxf(fltSeconds, 0.001)
	print("[WebClouds] Front %s: morphing over %.0f s" % [name, fltSeconds])
	return true


## How much of the next shape shows, 0..1: fltMorph eased, so a morph starts and
## stops gently.
func get_morph_blend() -> float:
	return smoothstep(0.0, 1.0, fltMorph)


## Bake a new shape from a seed in the background, then morph into it.
func bake_and_morph(intNewSeed: int, fltSeconds: float = fltMorphSeconds) -> void:
	if not bolReady or _bolBaking:
		return
	var resData: WebCloudFrontData = resFrontData.duplicate()
	resData.intSeed = intNewSeed
	resData.intShapeByteArray = PackedByteArray()
	resData.intVisualSdfByteArray = PackedByteArray()
	await _bake(resData)
	morph_to(resData, fltSeconds)


func _update_morph(fltDelta: float) -> void:
	if resNextData != null:
		fltMorph = minf(fltMorph + _fltMorphRate * fltDelta, 1.0)
		if fltMorph >= 1.0:
			resFrontData = resNextData
			resNextData = null
			fltMorph = 0.0
			print("[WebClouds] Front %s: morph finished" % name)
			morph_finished.emit()
		return
	if fltMorphInterval <= 0.0 or resMorphDataArray.is_empty():
		return
	_fltMorphTimer += fltDelta
	if _fltMorphTimer >= fltMorphInterval:
		_fltMorphTimer = 0.0
		var resData := resMorphDataArray[_intMorphIndex % resMorphDataArray.size()]
		_intMorphIndex += 1
		if resData != resFrontData:
			morph_to(resData)


# ---------------------------------------------------------------------------
# Queries (scene positions; base shape, no billow detail)
# ---------------------------------------------------------------------------

## The node's transform without scale: front space to scene space.
func get_front_transform() -> Transform3D:
	return Transform3D(global_transform.basis.orthonormalized(), global_position)


## Metres to the dust, negative inside.
func get_front_distance(vc3ScenePos: Vector3) -> float:
	if not bolReady or fltStrength <= 0.0:
		return 1.0e9
	var vc3Local := get_front_transform().affine_inverse() * vc3ScenePos
	var vc2Rise := get_rise()
	var fltDistance := resFrontData.get_signed_distance(_lower(vc3Local, vc2Rise.x)) * _get_safe_factor(vc3Local, vc2Rise.x)
	if resNextData != null:
		# Mid-morph there is no exact surface; slide from one to the other.
		fltDistance = lerpf(fltDistance, resNextData.get_signed_distance(_lower(vc3Local, vc2Rise.y)) * _get_safe_factor(vc3Local, vc2Rise.y), get_morph_blend())
	return fltDistance


## Rough visible dust density, 0..1.
func get_front_density(vc3ScenePos: Vector3) -> float:
	if not bolReady:
		return 0.0
	var vc3Local := get_front_transform().affine_inverse() * vc3ScenePos
	var vc2Rise := get_rise()
	var fltDensity := resFrontData.get_density(_lower(vc3Local, vc2Rise.x))
	if resNextData != null:
		fltDensity = _mix_density(fltDensity, resNextData.get_density(_lower(vc3Local, vc2Rise.y)), vc3ScenePos)
	return fltDensity * fltStrength * _get_share(vc3Local)


## How far the two shapes are stretched upward from their bases (1 = as baked).
func get_rise() -> Vector2:
	return Vector2.ONE


## Length of the baked piece that is drawn end to end along X (0 = just once).
func get_repeat() -> float:
	return 0.0


## The box it can be in, in its own space.
func get_draw_box() -> AABB:
	return AABB(resFrontData.get_box_min(), resFrontData.get_box_size())


## Bends of a repeating line (see WebCloudStormWall).
func get_bend() -> Vector4:
	return Vector4.ZERO


## Baked distances count for this much, where the shape is squashed or bent.
func _get_safe_factor(_vc3Local: Vector3, fltRise: float) -> float:
	return minf(fltRise, 1.0)


## Density part way from one shape to the other.
func _mix_density(fltNow: float, fltNext: float, _vc3ScenePos: Vector3) -> float:
	return lerpf(fltNow, fltNext, get_morph_blend())


## How much of the baked density is there, 0..1.
func _get_share(_vc3Local: Vector3) -> float:
	return 1.0


## Where in a stretched shape's bake a place of the front's own space is.
func _lower(vc3Local: Vector3, fltRise: float) -> Vector3:
	var fltBase := resFrontData.fltCumulusBase
	return Vector3(vc3Local.x, fltBase + (vc3Local.y - fltBase) / fltRise, vc3Local.z) if fltRise != 1.0 and vc3Local.y > fltBase else vc3Local


## Offset of the billow noise in noise repeats, wrapped to 0..1. The pattern
## climbs the face and moves back over the top.
func get_roll_offset(fltScale: float, vc3Stretch: Vector3, fltRate: float) -> Vector3:
	var vc3Moved := Vector3(0.0, -_fltRoll, -_fltRoll * 0.6) * fltRate * fltScale * vc3Stretch
	return Vector3(0.0, fposmod(vc3Moved.y, 1.0), fposmod(vc3Moved.z, 1.0))


# ---------------------------------------------------------------------------
# Camera inside the dust
# ---------------------------------------------------------------------------

func _update_engulfed(fltDelta: float) -> void:
	var nodCamera := get_viewport().get_camera_3d()
	if nodCamera == null:
		return
	var fltTarget := smoothstep(0.0, 0.5, get_front_density(nodCamera.global_position)) if is_visible_in_tree() else 0.0
	fltEngulfed = move_toward(fltEngulfed, fltTarget, fltDelta / maxf(fltInsideFollowSeconds, 0.001))
	if (fltEngulfed > 0.5) != _bolInside:
		_bolInside = fltEngulfed > 0.5
		print("[WebClouds] Camera is %s front %s" % ["inside" if _bolInside else "out of", name])
		engulfed_changed.emit(_bolInside)
	_apply_environment()


func _apply_environment() -> void:
	if nodWorldEnvironment == null or nodWorldEnvironment.environment == null:
		return
	if fltEngulfed <= 0.0:
		_restore_environment()
		return
	var resEnvironment := nodWorldEnvironment.environment
	if _dicSavedEnvironment.is_empty():
		for strProperty: String in ["fog_enabled", "fog_density", "fog_light_color", "ambient_light_energy", "background_energy_multiplier"]:
			_dicSavedEnvironment[strProperty] = resEnvironment.get(strProperty)
	var bolHadFog: bool = _dicSavedEnvironment["fog_enabled"]
	var fltOldDensity: float = _dicSavedEnvironment["fog_density"] if bolHadFog else 0.0
	var colOldFog: Color = _dicSavedEnvironment["fog_light_color"] if bolHadFog else colDust
	var fltBrightness := lerpf(1.0, fltInsideBrightness, fltEngulfed)
	resEnvironment.fog_enabled = true
	resEnvironment.fog_density = lerpf(fltOldDensity, fltInsideFogDensity, fltEngulfed)
	resEnvironment.fog_light_color = colOldFog.lerp(colDust.darkened(0.35), fltEngulfed)
	resEnvironment.ambient_light_energy = float(_dicSavedEnvironment["ambient_light_energy"]) * fltBrightness
	resEnvironment.background_energy_multiplier = float(_dicSavedEnvironment["background_energy_multiplier"]) * fltBrightness


func _restore_environment() -> void:
	if _dicSavedEnvironment.is_empty() or nodWorldEnvironment == null or nodWorldEnvironment.environment == null:
		return
	for strProperty: String in _dicSavedEnvironment:
		nodWorldEnvironment.environment.set(strProperty, _dicSavedEnvironment[strProperty])
	_dicSavedEnvironment.clear()
