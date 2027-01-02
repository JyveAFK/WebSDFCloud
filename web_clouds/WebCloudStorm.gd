class_name WebCloudStorm
extends WebCloudFront
## One thundercloud that you place, move and grow, drawn by WebCloudRenderer over
## whatever sky it has, or with no other clouds at all.
##
## Add it anywhere. Its position is the ground under the middle of the storm; it
## travels, and its anvil streams, along its -Z axis. fltGrowth takes it from a
## small heap (0) through a tower (0.5) to a full anvil (1); grow_to() does that
## over time. Its rain and the dark under it come with it, even when the
## renderer's resRain is empty. If resRain is set, its look settings are used.
##
## It shares the renderer's one slot with WebCloudFront: the nearest is drawn.

signal growth_finished

const strStagePathArray: Array[String] = [
	"res://web_clouds/baked/web_cloud_storm_heap.res",
	"res://web_clouds/baked/web_cloud_storm_tower.res",
	"res://web_clouds/baked/web_cloud_storm_anvil.res",
]

@export_group("Storm")
## 0 = a small heap, 0.5 = a tower, 1 = a full anvil.
@export_range(0.0, 1.0, 0.001) var fltGrowth: float = 1.0:
	set(value):
		fltGrowth = clampf(value, 0.0, 1.0)
		if bolReady:
			_apply_growth()
## How hard it rains and how dark it is underneath when fully grown. It rains
## less while it is small.
@export_range(0.0, 1.0, 0.01) var fltRain: float = 0.9
## The shapes it grows through, smallest first. Empty = the three that ship.
@export var resStageArray: Array[WebCloudStormData] = []

var _fltGrowTarget: float = -1.0
var _fltGrowRate: float = 0.0
var _vc2Rise: Vector2 = Vector2.ONE
var _resOwnRain: WebCloudRain


func _init() -> void:
	colDust = Color.WHITE
	fltExtinction = 0.035
	fltErosion = 0.6
	fltEdgeErosion = 0.35
	fltDetailScaleLow = 0.00072
	fltDetailScaleHigh = 0.0025
	fltSpeed = 12.0
	fltRollSpeed = 5.0
	# A cover of 0 keeps the other clouds dry.
	_resOwnRain = WebCloudRain.make(WebCloudRain.Preset.DOWNPOUR)
	_resOwnRain.fltCover = 0.0


func _ready() -> void:
	add_to_group(strGroup)
	if resStageArray.is_empty():
		for strPath in get_stage_paths():
			resStageArray.append(load(strPath))
	for resStage in resStageArray:
		if not resStage.is_baked() or not resStageArray[0].is_compatible_with(resStage):
			push_error("[WebClouds] Storm %s: a stage is not baked, or its box differs (tools/bake_clouds.gd -- storm)" % name)
			return
		# All on the GPU now, so no stage hitches as it starts.
		resStage.get_shape_texture()
	bolReady = true
	_apply_growth()
	print("[WebClouds] Storm %s ready, %d stages" % [name, resStageArray.size()])
	front_ready.emit()


func get_stage_paths() -> Array[String]:
	return strStagePathArray


## Grows (or shrinks) to a size over some seconds.
func grow_to(fltSize: float, fltSeconds: float = 60.0) -> void:
	_fltGrowTarget = clampf(fltSize, 0.0, 1.0)
	_fltGrowRate = absf(_fltGrowTarget - fltGrowth) / maxf(fltSeconds, 0.001)
	print("[WebClouds] Storm %s: growing to %d%% over %.0f s" % [name, roundi(_fltGrowTarget * 100.0), fltSeconds])


## Height of its highest cloud now, above its own ground (metres).
func get_top_height() -> float:
	return resFrontData.fltCumulusBase + ((resFrontData as WebCloudStormData).fltTopHeight - resFrontData.fltCumulusBase) * _vc2Rise.x


## Height of its flat base in the scene.
func get_base_height() -> float:
	return global_position.y + resFrontData.fltCumulusBase


## Rain strength 0..1 now: it starts once the heap is a good size.
func get_rain_strength() -> float:
	return fltRain * smoothstep(0.12, 0.6, fltGrowth) * fltStrength


## How much of that reaches a place, 0..1: full under the thick of the base.
## Keep in step with storm_core() in web_cloud_rain_map.gdshader.
func get_core(vc3ScenePos: Vector3) -> float:
	var fltSum := 0.0
	for intI in 4:
		fltSum += _base_density(Vector3(vc3ScenePos.x, get_base_height() + 300.0 + 600.0 * intI, vc3ScenePos.z))
	return smoothstep(0.05, 0.65, fltSum * 0.25)


func get_rain_look() -> WebCloudRain:
	return _resOwnRain


func get_rise() -> Vector2:
	return _vc2Rise


func get_morph_blend() -> float:
	return fltMorph


## Solid cloud whose surface moves. Keep in step with solid_morph() in
## web_cloud_front.gdshaderinc.
func _mix_density(fltNow: float, fltNext: float, vc3ScenePos: Vector3) -> float:
	var fltSolid := maxf(fltNow, fltNext) * smoothstep(100.0, -200.0, get_front_distance(vc3ScenePos))
	var fltShare := smoothstep(0.0, 0.08, fltMorph) * (1.0 - smoothstep(0.92, 1.0, fltMorph))
	return lerpf(lerpf(fltNow, fltNext, fltMorph), fltSolid, fltShare)


func morph_to(_resData: WebCloudFrontData, _fltSeconds: float = fltMorphSeconds) -> bool:
	push_warning("[WebClouds] A WebCloudStorm changes shape with fltGrowth or grow_to()")
	return false


## Which two stages show, how blended, and how far each is stretched upward so
## both are as tall as the storm is now: it climbs, rather than fading in.
func _apply_growth() -> void:
	var fltAt := fltGrowth * (resStageArray.size() - 1)
	var intFrom := clampi(floori(fltAt), 0, maxi(resStageArray.size() - 2, 0))
	var resFrom := resStageArray[intFrom]
	var resTo := resStageArray[mini(intFrom + 1, resStageArray.size() - 1)]
	resFrontData = resFrom
	resNextData = resTo
	fltMorph = clampf(fltAt - intFrom, 0.0, 1.0)
	if fltMorph >= 1.0:
		# Exactly at a stage: only one shape to read, which is quicker.
		resFrom = resTo
		resFrontData = resTo
		fltMorph = 0.0
	var fltFromTall := resFrom.fltTopHeight - resFrom.fltCumulusBase
	var fltToTall := resTo.fltTopHeight - resTo.fltCumulusBase
	var fltTall := lerpf(fltFromTall, fltToTall, fltMorph)
	_vc2Rise = Vector2(fltTall / fltFromTall, fltTall / fltToTall)


func _update_morph(fltDelta: float) -> void:
	if _fltGrowTarget < 0.0:
		return
	fltGrowth = move_toward(fltGrowth, _fltGrowTarget, _fltGrowRate * fltDelta)
	if is_equal_approx(fltGrowth, _fltGrowTarget):
		_fltGrowTarget = -1.0
		print("[WebClouds] Storm %s: finished growing, %.1f km tall" % [name, get_top_height() / 1000.0])
		growth_finished.emit()


## Density as the shaders read it, without the visible-surface threshold.
func _base_density(vc3ScenePos: Vector3) -> float:
	var vc3Local := get_front_transform().affine_inverse() * vc3ScenePos
	var fltSum := 0.0
	for intShape in 2:
		var resData := resFrontData if intShape == 0 else resNextData
		var vc3In := _lower(vc3Local, _vc2Rise[intShape])
		if AABB(resData.get_box_min(), resData.get_box_size()).has_point(vc3In):
			fltSum += resData._sample_bytes(resData.intShapeByteArray, 2, 1, resData._to_volume(vc3In)) * (1.0 - fltMorph if intShape == 0 else fltMorph)
	return fltSum * fltStrength * _get_share(vc3Local)
