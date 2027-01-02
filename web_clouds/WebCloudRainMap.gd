class_name WebCloudRainMap
extends SubViewport
## The sky around the camera seen from above: how much light gets through the
## clouds and how stormy they are. WebCloudRenderer makes one when it has rain.
## It is only drawn again when something in it changes.

const intPixels := 512
## Width of sky covered, in metres.
const fltSize := 64000.0
## The camera may move this far before the map follows.
const fltFollowDistance := 2500.0
## And a WebCloudStorm this far before it is drawn in its new place.
const fltStormStep := 20.0

## Scene position of the middle. Kept on the map's own pixel grid in cloud
## space, so nothing shimmers when it moves.
var vc2Centre: Vector2 = Vector2.ZERO
## Times drawn so far, to check that it rests.
var intDrawn: int = 0

var _resMaterial: ShaderMaterial
var _bolPlaced: bool = false
var _dicLast: Dictionary = {}
var _varLastStorm: Variant = null
var _varLastEdge: Variant = null
var _resLastData: WebCloudData
var _vc3LastSun: Vector3 = Vector3.ZERO


func _init() -> void:
	name = "RainMap"
	size = Vector2i(8, 8)
	disable_3d = true
	transparent_bg = true
	render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	_resMaterial = ShaderMaterial.new()
	_resMaterial.shader = load("res://web_clouds/shaders/web_cloud_rain_map.gdshader")
	var nodRect := ColorRect.new()
	nodRect.set_anchors_preset(Control.PRESET_FULL_RECT)
	nodRect.material = _resMaterial
	add_child(nodRect)


## Draws the map again if it has to. Call once a frame.
func update(nodClouds: WebCloudRenderer, vc3CamPos: Vector3, vc3SunDir: Vector3) -> void:
	var bolDraw := false
	var vc2Cam := Vector2(vc3CamPos.x, vc3CamPos.z)
	if not _bolPlaced or vc2Cam.distance_to(vc2Centre) > fltFollowDistance:
		_bolPlaced = true
		var fltPixel := fltSize / intPixels
		vc2Centre = Vector2(
			snappedf(vc3CamPos.x + nodClouds.vc3WorldOffset.x, fltPixel) - nodClouds.vc3WorldOffset.x,
			snappedf(vc3CamPos.z + nodClouds.vc3WorldOffset.z, fltPixel) - nodClouds.vc3WorldOffset.z)
		bolDraw = true
	if nodClouds.get_cloud_data() != _resLastData:
		_resLastData = nodClouds.get_cloud_data()
		_resMaterial.set_shader_parameter("texShape", _resLastData.get_shape_texture())
		_resMaterial.set_shader_parameter("fltMostWater", _resLastData.fltMostWater)
		_resMaterial.set_shader_parameter("fltShadeScale", _resLastData.fltShadeScale)
		_resMaterial.set_shader_parameter("texWeather", _resLastData.get_weather_texture())
		bolDraw = true
	if vc3SunDir.angle_to(_vc3LastSun) > 0.002:
		_vc3LastSun = vc3SunDir
		bolDraw = true
	var resRain := nodClouds._get_rain_now()
	var dicHeights := nodClouds._get_rain_heights()
	var nodStorm := nodClouds.get_storm()
	var dicNow := {
		"fltCover": resRain.fltCover,
		"fltStrength": resRain.fltStrength,
		"bolTileClouds": nodClouds.bolCloudLayer,
		"fltMapPlane": dicHeights["fltPlane"],
		"fltMapRainTop": dicHeights["fltTop"],
		"fltTileRainTop": WebCloudWeather.get_rain_top(_resLastData) - nodClouds.vc3WorldOffset.y,
		"fltShadowDensity": nodClouds.fltShadowDensity,
		"bolNoRepeat": nodClouds.is_never_repeating(),
	}
	if nodStorm != null:
		dicNow["fltStormRain"] = snappedf(nodStorm.get_rain_strength(), 0.01)
		dicNow["fltStormBase"] = nodStorm.get_base_height()
	var nodEdge := nodClouds.get_edge()
	if nodEdge != null:
		dicNow["vc2EdgeRain"] = Vector2(nodEdge.fltRain, nodEdge.fltRainWidth)
	var varEdgeNow: Variant = null
	if nodEdge != null:
		varEdgeNow = nodEdge.get_state(nodClouds.vc3WorldOffset, fltStormStep)
	if varEdgeNow != _varLastEdge:
		_varLastEdge = varEdgeNow
		bolDraw = true
	# A storm on the move is drawn again every so many metres, or as it grows.
	var varStormNow: Variant = null
	if nodStorm != null:
		varStormNow = [nodStorm, (nodStorm.global_position + nodClouds.vc3WorldOffset).snappedf(fltStormStep), nodStorm.global_rotation.snappedf(0.005), snappedf(nodStorm.fltGrowth, 0.004), snappedf(nodStorm.fltStrength, 0.02), nodStorm.get_bend()]
	if varStormNow != _varLastStorm:
		_varLastStorm = varStormNow
		bolDraw = true
	if dicNow != _dicLast:
		_dicLast = dicNow
		bolDraw = true
	if not bolDraw:
		return
	size = Vector2i(intPixels, intPixels)
	nodClouds._set_volume_uniforms(_resMaterial)
	nodClouds._set_front_uniforms(_resMaterial, nodStorm)
	for strName: String in dicNow:
		_resMaterial.set_shader_parameter(strName, dicNow[strName])
	_resMaterial.set_shader_parameter("vc2MapCentre", vc2Centre)
	_resMaterial.set_shader_parameter("fltMapSize", fltSize)
	_resMaterial.set_shader_parameter("vc3SunDir", vc3SunDir)
	render_target_update_mode = SubViewport.UPDATE_ONCE
	intDrawn += 1


func set_uniforms(resMaterial: ShaderMaterial) -> void:
	resMaterial.set_shader_parameter("texRainMap", get_texture())
	resMaterial.set_shader_parameter("vc2RainMapCentre", vc2Centre)
	resMaterial.set_shader_parameter("fltRainMapSize", fltSize)


## The scene moved by -vc3Shift: the picture is still right, its place is not.
func shift_origin(vc3Shift: Vector3) -> void:
	vc2Centre -= Vector2(vc3Shift.x, vc3Shift.z)
