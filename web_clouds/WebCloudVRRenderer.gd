class_name WebCloudVRRenderer
extends WebCloudRenderer
## VR version of WebCloudRenderer.
##
## Clouds are far away compared with the distance between the eyes, so they
## are raymarched ONCE per frame from the head, with a field of view wide
## enough to cover both eyes. The composite then runs per eye (multiview) and
## looks up the shared cloud image by each pixel's world direction, while the
## depth test against meshes still uses each eye's own depth.
##
## One render instead of two: about half the cost of per-eye clouds, and both
## eyes see identical noise (per-eye noise reads as shimmer in a headset).
##
## With no active XR interface it renders for the camera's own view, so the
## same scene also runs on a flat screen. Everything else (baking, lighting,
## fade, gameplay queries) is inherited unchanged.

@export_group("VR")
## Extra view around both eyes (fraction of the combined width), so a head turn
## between the cloud render and display never shows the image edge.
@export_range(0.0, 0.5, 0.01) var fltFovMargin: float = 0.08
## Lighter settings for standalone headsets (Quest and similar): LOW quality
## and a 0.3 cloud scale. Applied at startup.
@export var bolStandalonePreset: bool = false

## True while rendering for an XR headset (false = flat-screen fallback).
var bolXrActive: bool = false
## Combined view of both eyes in tangent space: x = left, y = right, z = bottom, w = top.
var vc4ViewTangents: Vector4 = Vector4.ZERO

const fltMaxTangent := 4.0
const intMaxCloudSize := 4096


func _ready() -> void:
	if bolStandalonePreset:
		intQuality = Quality.LOW
		fltResolutionScale = 0.3
		print("[WebClouds VR] Standalone preset: quality LOW, scale 0.30")
	await super._ready()


func _build_nodes() -> void:
	super._build_nodes()
	_resCompositeMaterial.shader = load("res://web_clouds/shaders/web_cloud_composite_vr.gdshader")


## The XR interface to render for, or null when not in XR.
func get_xr_interface() -> XRInterface:
	if not get_viewport().use_xr:
		return null
	var objInterface := XRServer.primary_interface
	if objInterface == null or not objInterface.is_initialized():
		return null
	return objInterface


## Combined tangent-space bounds of several eye frusta as seen from the head.
## matEyeProjectionArray[i] is eye i's projection; trnEyeToHeadArray[i] maps eye
## space into head space (only the rotation matters for directions).
## Returns Vector4(left, right, bottom, top), expanded by fltMargin of the width.
static func compute_view_tangents(matEyeProjectionArray: Array[Projection], trnEyeToHeadArray: Array[Transform3D], fltMargin: float) -> Vector4:
	var fltLeft := INF
	var fltRight := -INF
	var fltBottom := INF
	var fltTop := -INF
	for intEye in matEyeProjectionArray.size():
		var matInverse := matEyeProjectionArray[intEye].inverse()
		var trnBasis := trnEyeToHeadArray[intEye].basis
		# Corners and edge midpoints of the eye's image, pushed into head space.
		for vc2Ndc in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1), Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0)]:
			var vc4View: Vector4 = matInverse * Vector4(vc2Ndc.x, vc2Ndc.y, 0.0, 1.0)
			var vc3Dir := trnBasis * (Vector3(vc4View.x, vc4View.y, vc4View.z) / vc4View.w)
			var fltForward := maxf(-vc3Dir.z, 0.05)
			fltLeft = minf(fltLeft, vc3Dir.x / fltForward)
			fltRight = maxf(fltRight, vc3Dir.x / fltForward)
			fltBottom = minf(fltBottom, vc3Dir.y / fltForward)
			fltTop = maxf(fltTop, vc3Dir.y / fltForward)
	var fltPadX := (fltRight - fltLeft) * fltMargin * 0.5
	var fltPadY := (fltTop - fltBottom) * fltMargin * 0.5
	return Vector4(
		clampf(fltLeft - fltPadX, -fltMaxTangent, fltMaxTangent),
		clampf(fltRight + fltPadX, -fltMaxTangent, fltMaxTangent),
		clampf(fltBottom - fltPadY, -fltMaxTangent, fltMaxTangent),
		clampf(fltTop + fltPadY, -fltMaxTangent, fltMaxTangent))


## Head transform, cloud projection and cloud image size for this frame.
func _compute_view(nodCamera3d: Camera3D) -> Dictionary:
	var trnHead := nodCamera3d.global_transform
	var objInterface := get_xr_interface()
	if objInterface == null:
		var vc2Screen := get_viewport().get_visible_rect().size
		return {
			"trnHead": trnHead,
			"matProjection": nodCamera3d.get_camera_projection(),
			"vc2iSize": Vector2i(maxi(roundi(vc2Screen.x * fltResolutionScale), 16), maxi(roundi(vc2Screen.y * fltResolutionScale), 16)),
			"bolXr": false,
		}

	var vc2RenderSize := objInterface.get_render_target_size()
	var fltAspect := vc2RenderSize.x / maxf(vc2RenderSize.y, 1.0)
	var trnWorldOrigin := XRServer.world_origin
	var trnHeadInverse := trnHead.affine_inverse()
	var matEyeArray: Array[Projection] = []
	var trnEyeArray: Array[Transform3D] = []
	for intView in objInterface.get_view_count():
		matEyeArray.append(objInterface.get_projection_for_view(intView, fltAspect, nodCamera3d.near, nodCamera3d.far))
		trnEyeArray.append(trnHeadInverse * objInterface.get_transform_for_view(intView, trnWorldOrigin))
	var vc4Tan := compute_view_tangents(matEyeArray, trnEyeArray, fltFovMargin)
	vc4ViewTangents = vc4Tan

	# Keep the headset's pixel density: pixels per unit tangent of one eye.
	var vc4EyeTan := compute_view_tangents([matEyeArray[0]] as Array[Projection], [Transform3D.IDENTITY] as Array[Transform3D], 0.0)
	var fltPixelsPerTanX := vc2RenderSize.x / maxf(vc4EyeTan.y - vc4EyeTan.x, 0.01)
	var fltPixelsPerTanY := vc2RenderSize.y / maxf(vc4EyeTan.w - vc4EyeTan.z, 0.01)
	var vc2iSize := Vector2i(
		clampi(roundi((vc4Tan.y - vc4Tan.x) * fltPixelsPerTanX * fltResolutionScale), 16, intMaxCloudSize / 2),
		clampi(roundi((vc4Tan.w - vc4Tan.z) * fltPixelsPerTanY * fltResolutionScale), 16, intMaxCloudSize))

	var fltNear := 0.1
	var matProjection := Projection.create_frustum(vc4Tan.x * fltNear, vc4Tan.y * fltNear, vc4Tan.z * fltNear, vc4Tan.w * fltNear, fltNear, 100000.0)
	return {"trnHead": trnHead, "matProjection": matProjection, "vc2iSize": vc2iSize, "bolXr": true}


func _process(fltDelta: float) -> void:
	if not bolReady:
		return
	var nodActiveCamera := get_render_camera()
	if nodActiveCamera == null:
		return
	if nodActiveCamera != _nodLastCamera:
		print("[WebClouds VR] Rendering clouds for camera %s" % nodActiveCamera.get_path())
		_nodLastCamera = nodActiveCamera
		_bolHistoryValid = false

	var dicView := _compute_view(nodActiveCamera)
	if dicView["bolXr"] != bolXrActive:
		bolXrActive = dicView["bolXr"]
		_bolHistoryValid = false
		print("[WebClouds VR] %s" % ("XR active: one shared cloud render for both eyes" if bolXrActive else "No XR: rendering for the flat camera view"))
	var vc2iWanted: Vector2i = dicView["vc2iSize"]
	if vc2iWanted != vc2iCloudSize:
		vc2iCloudSize = vc2iWanted
		for nodViewport in _nodViewportArray:
			nodViewport.size = Vector2i(vc2iCloudSize.x * 2, vc2iCloudSize.y)
		_bolHistoryValid = false
		print("[WebClouds VR] Cloud image %dx%d%s" % [vc2iCloudSize.x, vc2iCloudSize.y, " (view tangents %s)" % vc4ViewTangents if bolXrActive else ""])

	_vc3DetailOffset += vc3Wind * fltDelta
	var intCurrent := _intFrame % 2
	var nodViewport := _nodViewportArray[intCurrent]
	var resMaterial := _resMarchMaterialArray[intCurrent]

	var trnHead: Transform3D = dicView["trnHead"]
	var matProjection: Projection = dicView["matProjection"]
	var matViewProj := matProjection * Projection(trnHead.affine_inverse())
	# Direction-only version for the composite: no translation, so a world
	# direction maps straight to a spot in the shared cloud image.
	var matViewProjDir := matProjection * Projection(Transform3D(trnHead.basis.orthonormalized().inverse(), Vector3.ZERO))

	resMaterial.set_shader_parameter("fltTileSize", resCloudData.fltTileSize)
	resMaterial.set_shader_parameter("fltCloudBottom", resCloudData.fltCloudBottom)
	resMaterial.set_shader_parameter("fltCloudTop", resCloudData.fltCloudTop)
	resMaterial.set_shader_parameter("fltShapeSizeY", float(resCloudData.intSizeY))
	resMaterial.set_shader_parameter("fltSdfRange", resCloudData.fltSdfRange)
	resMaterial.set_shader_parameter("fltSdfMargin", resCloudData.get_sdf_margin())
	resMaterial.set_shader_parameter("vc3CamPos", trnHead.origin)
	resMaterial.set_shader_parameter("matCamBasis", trnHead.basis.orthonormalized())
	resMaterial.set_shader_parameter("matInvProjection", matProjection.inverse())
	resMaterial.set_shader_parameter("matPrevViewProj", _matPrevViewProj)
	resMaterial.set_shader_parameter("vc3PrevCamPos", _vc3PrevCamPos)
	resMaterial.set_shader_parameter("intFrame", _intFrame)
	resMaterial.set_shader_parameter("bolHistoryValid", bolTemporal and _bolHistoryValid)
	resMaterial.set_shader_parameter("intMaxSteps", intMaxSteps)
	resMaterial.set_shader_parameter("intLightSteps", _intLightSteps)
	resMaterial.set_shader_parameter("fltStepBase", _fltStepBase)
	resMaterial.set_shader_parameter("fltExtinction", fltExtinction)
	resMaterial.set_shader_parameter("fltErosion", fltErosion)
	resMaterial.set_shader_parameter("fltEdgeErosion", fltEdgeErosion)
	resMaterial.set_shader_parameter("fltMaxDistance", fltMaxDistance)
	resMaterial.set_shader_parameter("fltFogDistance", fltFogDistance)
	resMaterial.set_shader_parameter("vc3DetailOffset", _vc3DetailOffset)
	resMaterial.set_shader_parameter("fltColorEncode", 1.0 if bolHdrStorage else 0.25)
	resMaterial.set_shader_parameter("bolUseSdf", bolUseSdf)
	resMaterial.set_shader_parameter("bolDebugSteps", bolDebugSteps)
	_apply_lighting(resMaterial)

	nodViewport.render_target_update_mode = SubViewport.UPDATE_ONCE

	_resCompositeMaterial.set_shader_parameter("texCloud", nodViewport.get_texture())
	_resCompositeMaterial.set_shader_parameter("matCloudViewProjDir", matViewProjDir)
	_resCompositeMaterial.set_shader_parameter("fltColorDecode", 1.0 if bolHdrStorage else 4.0)
	_resCompositeMaterial.set_shader_parameter("fltCameraFar", nodActiveCamera.far)
	_resCompositeMaterial.set_shader_parameter("bolSoftDepth", bolSoftDepth)
	_update_fade(fltDelta)
	_resCompositeMaterial.set_shader_parameter("fltCloudOpacity", fltOpacity * fltOpacity * (3.0 - 2.0 * fltOpacity))

	_matPrevViewProj = matViewProj
	_vc3PrevCamPos = trnHead.origin
	_bolHistoryValid = true
	_intFrame += 1
