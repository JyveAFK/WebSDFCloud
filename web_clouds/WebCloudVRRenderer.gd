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
## fade, floating origin, cloud shadows, gameplay queries) is inherited.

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


## The shared view for both eyes (or the flat camera view without XR).
## Overrides WebCloudRenderer._compute_view; the base class does the rest of
## the frame, including the floating origin and cloud shadows.
func _compute_view(nodCamera3d: Camera3D) -> Dictionary:
	var trnHead := nodCamera3d.global_transform
	var objInterface := get_xr_interface()
	var bolXrNow := objInterface != null
	if bolXrNow != bolXrActive:
		bolXrActive = bolXrNow
		_bolHistoryValid = false
		print("[WebClouds VR] %s" % ("XR active: one shared cloud render for both eyes" if bolXrActive else "No XR: rendering for the flat camera view"))
	if not bolXrNow:
		return super._compute_view(nodCamera3d)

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
	if not vc4Tan.is_equal_approx(vc4ViewTangents):
		vc4ViewTangents = vc4Tan

	# Keep the headset's pixel density: pixels per unit tangent of one eye.
	var vc4EyeTan := compute_view_tangents([matEyeArray[0]] as Array[Projection], [Transform3D.IDENTITY] as Array[Transform3D], 0.0)
	var fltPixelsPerTanX := vc2RenderSize.x / maxf(vc4EyeTan.y - vc4EyeTan.x, 0.01)
	var fltPixelsPerTanY := vc2RenderSize.y / maxf(vc4EyeTan.w - vc4EyeTan.z, 0.01)
	var vc2iSize := Vector2i(
		clampi(roundi((vc4Tan.y - vc4Tan.x) * fltPixelsPerTanX * fltResolutionScale), 16, intMaxCloudSize / 2),
		clampi(roundi((vc4Tan.w - vc4Tan.z) * fltPixelsPerTanY * fltResolutionScale), 16, intMaxCloudSize))
	if vc2iSize != vc2iCloudSize:
		print("[WebClouds VR] Cloud image %dx%d (view tangents %s)" % [vc2iSize.x, vc2iSize.y, vc4Tan])

	var fltNear := 0.1
	var matProjection := Projection.create_frustum(vc4Tan.x * fltNear, vc4Tan.y * fltNear, vc4Tan.z * fltNear, vc4Tan.w * fltNear, fltNear, 100000.0)
	return {"trnHead": trnHead, "matProjection": matProjection, "vc2iSize": vc2iSize}


## Direction-only cloud projection for the composite: no translation, so a
## world direction maps straight to a spot in the shared cloud image.
func _set_composite_view_uniforms(dicView: Dictionary) -> void:
	var trnHead: Transform3D = dicView["trnHead"]
	var matProjection: Projection = dicView["matProjection"]
	_resCompositeMaterial.set_shader_parameter("matCloudViewProjDir", matProjection * Projection(Transform3D(trnHead.basis.orthonormalized().inverse(), Vector3.ZERO)))
