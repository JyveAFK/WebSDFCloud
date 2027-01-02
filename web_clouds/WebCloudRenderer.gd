class_name WebCloudRenderer
extends Node
## Web-safe volumetric clouds for the Compatibility renderer (WebGL 2).
##
## Add to a scene, point it at a Camera3D and a WebCloudData resource. It
## creates two reduced-resolution SubViewports that take turns (one renders the
## clouds this frame, the other holds last frame for temporal blending) and a
## full-screen composite quad that draws the clouds into the 3D scene, hidden
## or fogged by meshes using the rough cloud depth.
##
## If the data resource is not baked yet it bakes at runtime, spread across
## frames, and reports progress through bake_progress / bolReady.
##
## For a loading screen: wait for clouds_settled (or check bolSettled). It fires
## once the clouds have finished forming: baked, rendered for a few frames so
## temporal blending has settled, and faded in. get_forming_progress() gives 0..1
## for a progress bar, and skip_fade() finishes a fade at once when nobody can see it.

## Emitted during a runtime bake: the stage name and its progress 0..1.
signal bake_progress(strStage: String, fltProgress: float)
## Emitted once the data is baked and the render nodes exist (clouds start drawing).
signal ready_to_render
## Emitted once, when the clouds have finished forming: baked, drawn for at least
## intFadeDelayFrames frames and the startup fade-in complete. Check bolSettled
## first if you connect late.
signal clouds_settled
## Emitted when a fade (fade_in, fade_out or the startup fade) reaches its target.
signal fade_finished(fltOpacity: float)
## Emitted after the floating origin moved: the scene was shifted by -vc3Shift.
signal origin_shifted(vc3Shift: Vector3)

enum Quality { LOW, MEDIUM, HIGH }
enum CloudStyle { ANIME, FLUFFY, DUSTY }

## Camera to render clouds for. Leave empty to follow the viewport's active
## camera (re-checked every frame, so switching cameras works).
@export var nodCamera: Camera3D
## Sun light: its direction, colour and light_energy drive the cloud lighting.
## Leave empty to use the first DirectionalLight3D in the scene.
@export var nodSun: DirectionalLight3D
## Baked data. If empty or unbaked, a bake runs at startup.
@export var resCloudData: WebCloudData
## Where a runtime bake is saved when running from the editor (empty = don't save).
## A file that is already there is kept unless bolOverwriteBake is on.
@export var strBakeSavePath: String = "res://web_clouds/baked/web_cloud_data.res"
## Let a runtime bake replace an existing file at strBakeSavePath. Off = keep the
## file and show a warning. Turn it off again once the new bake is saved.
@export var bolOverwriteBake: bool = false

## Rain and storms. Empty = dry clouds at no extra cost. Its settings can change
## while running; WebCloudRain.make() gives ready-made weather.
@export var resRain: WebCloudRain
## With rain: turn down the sun's highlight (its light_specular) when cloud covers
## the place it reflects, or water keeps a bright patch under a storm.
@export var bolDimSunGlint: bool = true

@export_group("Quality")
## Ray march quality: steps per pixel (64 / 96 / 144) and shadow steps.
@export var intQuality: Quality = Quality.MEDIUM:
	set(value):
		intQuality = value
		_apply_quality()
## Cloud pass resolution relative to the screen.
@export_range(0.2, 1.0, 0.05) var fltResolutionScale: float = 0.75
## Work out a quarter of the cloud image each frame and keep the rest from the frames
## before: about a third of the cost for nearly the same look. Needs bolTemporal. Not done
## while a storm front, fog lights or pushers show, as those change too fast for it.
@export var bolSpread: bool = false:
	set(value):
		if value != bolSpread:
			bolSpread = value
			reset_history()
## Blend with last frame (reprojected) for smooth, low-noise clouds.
@export var bolTemporal: bool = true
## Store colour in half-float viewports (WebGL 2 needs EXT_color_buffer_half_float,
## available on practically all desktop browsers). Off = 8-bit with scaled colour.
@export var bolHdrStorage: bool = true

@export_group("Steady frame rate")
## Hold this many frames a second, 0 = off: caps the game there, and draws the
## clouds with less detail while frames run late. intQuality and
## fltResolutionScale are then the most it uses. Can change while running.
@export_range(0, 120, 1) var intHoldFps: int = 0:
	set(value):
		if value != intHoldFps:
			intHoldFps = value
			_restart_pace()
## Cap the whole game at intHoldFps (Engine.max_fps). Without a cap the rate
## swings above it. A cap set elsewhere is left alone.
@export var bolHoldCaps: bool = true
## In web exports, start with the three values below instead of the ones above.
@export var bolWebSettings: bool = true
@export_range(0, 120, 1) var intWebHoldFps: int = 30
@export var intWebQuality: Quality = Quality.MEDIUM
@export_range(0.2, 1.0, 0.05) var fltWebResolutionScale: float = 0.6

@export_group("Storm front and lights")
## Draw the repeating cloud tile. Off = only the dust front (a cloudless planet).
@export var bolCloudLayer: bool = true
## Most WebCloudLight lights drawn in the fog at once; the strongest near the
## camera win. Each one costs time wherever its glow shows.
@export_range(0, 6) var intMaxFogLights: int = 6
## The same limit in a web export.
@export_range(0, 6) var intMaxFogLightsWeb: int = 3
## How strongly fog dims light glows. Lower = lights show from deeper inside.
@export_range(0.05, 1.0, 0.01) var fltFogLightDimming: float = 0.35

@export_group("Fade")
## Seconds to fade the clouds in once they are ready (0 = appear at once).
@export_range(0.0, 30.0, 0.1) var fltFadeInSeconds: float = 2.5
## Frames to wait before the fade starts, so temporal blending has settled
## and the first visible frame is already smooth.
@export_range(0, 30) var intFadeDelayFrames: int = 4

@export_group("Depth")
## Soft: meshes fog in as they sink into a cloud. Hard: cloud entry depth cuts.
@export var bolSoftDepth: bool = true

@export_group("Floating origin")
## Recentre the scene automatically when the camera gets far from the origin:
## top-level Node3D children of nodWorldRoot move back by the camera's
## horizontal position and the clouds stay in step. Off = call shift_origin()
## yourself if your game already has its own floating origin.
@export var bolAutoFloatingOrigin: bool = false
## Horizontal distance from the origin that triggers a shift (metres).
@export var fltOriginShiftDistance: float = 5000.0
## Whose Node3D children are moved. Empty = the current scene's root.
@export var nodWorldRoot: Node

@export_group("Cloud shadows")
## Clouds shade the meshes below them (screen-space, in the composite pass).
## The whole lit colour is darkened, so emissive surfaces dim too.
@export var bolCloudShadows: bool = false
## 0..1 how dark full cloud cover makes a mesh in sunlight.
@export_range(0.0, 1.0) var fltShadowStrength: float = 0.6
## How quickly cloud density turns into shadow (per metre of base density).
@export_range(0.0, 0.02, 0.0001) var fltShadowDensity: float = 0.003
## Samples per pixel toward the sun (more = smoother shadow edges, slower).
@export_range(2, 16) var intShadowSteps: int = 6
## Haze or fog over the scene, per metre (like an Environment's fog_density). Shadows fade
## with it, as they darken the land behind the haze and not the haze itself.
@export var fltShadowHaze: float = 0.0
## There is see-through water at fltWaterHeight (scene height): shadows then lie on
## it instead of on the ground below.
@export var bolWater: bool = false
@export var fltWaterHeight: float = 0.0

@export_group("Debug")
## Off = fixed-step march with no empty-space skipping, to measure the SDF's benefit.
@export var bolUseSdf: bool = true
## Show the per-pixel step count instead of clouds (blue = few, yellow = many, red = hit the cap).
@export var bolDebugSteps: bool = false

@export_group("Look")
## Size of the clouds, whatever their type. They grow up and out from the height
## of their bases; fine detail grows less, so big clouds stay crisp. Changing it
## moves the clouds, so choose it for a scene rather than animating it.
@export_range(0.5, 4.0, 0.01) var fltCloudScale: float = 1.0:
	set(value):
		if value != fltCloudScale:
			fltCloudScale = value
			if bolReady:
				_resDrawn = resCloudData.get_scaled(value)
				reset_history()
## Never repeat the sky. Off = the same clouds come round every tile (20 km);
## on = each patch of sky has its own arrangement. Slower, so check your frame
## rate. Switching it moves the clouds, so choose before placing things. Has no
## effect on CUMULONIMBUS clouds, whose giants it would cut through.
@export var bolNoRepeat: bool = false:
	set(value):
		if value != bolNoRepeat:
			bolNoRepeat = value
			reset_history()
## How the clouds (and the dust wall) are drawn. FLUFFY = soft and realistic,
## ANIME = solid puffs in three flat tones, DUSTY = thin, hazy and tinted.
@export var intStyle: CloudStyle = CloudStyle.FLUFFY:
	set(value):
		if value != intStyle:
			intStyle = value
			reset_history()
## Strength of the outlines in the ANIME style, 0 = none.
@export_range(0.0, 1.0) var fltInkStrength: float = 0.6
@export var colInk: Color = Color(0.1, 0.14, 0.28)
## Tint of the clouds. Leave white for ordinary clouds.
@export var colCloud: Color = Color.WHITE
## Tint used instead of colCloud by the DUSTY style.
@export var colDusty: Color = Color(0.86, 0.72, 0.56)
## How quickly light is absorbed inside a cloud (higher = denser, darker cores).
@export_range(0.0, 0.2, 0.001) var fltExtinction: float = 0.035
## How much the detail noise eats into the base shape (higher = wispier clouds).
@export_range(0.0, 1.0) var fltErosion: float = 0.6
## Extra erosion at cloud edges, for ragged rims.
@export_range(0.0, 1.0) var fltEdgeErosion: float = 0.35
## Detail noise frequencies (1 / metres): billows and wisps.
@export var fltDetailScaleLow: float = 0.0011
@export var fltDetailScaleHigh: float = 0.0038
## Brightness of direct sunlight on the clouds.
@export var fltSunIntensity: float = 16.0
## Brightness of sky (ambient) light on the clouds.
@export var fltAmbientIntensity: float = 0.75
## The sun's light_energy that counts as full daylight. A sun at half this
## energy lights the clouds half as much (and the sky/ambient darken with it).
@export var fltFullDaylightEnergy: float = 1.0
## Ambient light left on the clouds when the sun is down or at zero energy
## (moon and starlight), as a fraction of daytime ambient.
@export_range(0.0, 1.0) var fltNightAmbient: float = 0.04
## Furthest distance clouds are drawn, in metres.
@export var fltMaxDistance: float = 45000.0
## Distance over which far clouds fade toward the horizon colour, in metres.
@export var fltFogDistance: float = 30000.0
## Slow drift of the detail noise, metres per second.
@export var vc3Wind: Vector3 = Vector3(6.0, 0.0, 2.0)
## If set, the sky colours follow the same sun so clouds and sky agree.
@export var resSkyMaterial: ProceduralSkyMaterial

var bolReady: bool = false
## resCloudData at fltCloudScale: what is drawn and asked about.
var _resDrawn: WebCloudData
## True once clouds_settled has fired: the clouds look finished.
var bolSettled: bool = false
var strBakeStage: String = ""
## Progress through a whole runtime bake, 0..1 (fltBakeProgress is per stage).
var fltBakeOverall: float = 0.0
var fltBakeProgress: float = 0.0
## Last frame's settings, for HUDs.
var vc2iCloudSize: Vector2i = Vector2i.ZERO
var intMaxSteps: int = 96

var _nodViewportArray: Array[SubViewport] = []
var _resMarchMaterialArray: Array[ShaderMaterial] = []
## With bolSpread: the quarter image drawn for each of the two viewports above.
var _nodSpreadArray: Array[SubViewport] = []
var _resResolveMaterialArray: Array[ShaderMaterial] = []
var _bolSpreading: bool = false
var _nodComposite: MeshInstance3D
var _resCompositeMaterial: ShaderMaterial
var _intFrame: int = 0
var _bolHistoryValid: bool = false
var _matPrevViewProj: Projection = Projection.IDENTITY
var _vc3PrevCamPos: Vector3 = Vector3.ZERO
var _vc3DetailOffset: Vector3 = Vector3.ZERO
var _nodLastCamera: Camera3D
var _nodFoundSun: DirectionalLight3D
## Current cloud opacity 0..1 (linear; eased when applied).
var fltOpacity: float = 0.0
## Total floating-origin shift so far: local position + vc3WorldOffset = the
## absolute position in cloud space. Kept in GDScript doubles.
var vc3WorldOffset: Vector3 = Vector3.ZERO
var _fltDaylight: float = 1.0
var _vc3SunDirCurrent: Vector3 = Vector3.UP
## Size of the light arrays in the march shader.
const intShaderLights := 6
## Billows on the front are stretched along the axes below 1.
const vc3FrontStretch := Vector3(1.0, 0.75, 1.0)
var _nodLastFront: WebCloudFront
var _nodGlintLight: DirectionalLight3D
var _fltGlintSaved: float = 1.0
var _fltGlint: float = -1.0
var _fltGlintTarget: float = 1.0
var _vc3LastFrontPos: Vector3 = Vector3.ZERO
## Ships and blasts pushing cloud about this frame.
var _nodPusherArray: Array[WebPusher] = []
## Last frame's fog lights by instance id: position, range, colour, core, shadows.
var _dicLastLights: Dictionary = {}
var _fltFadeTarget: float = 1.0
var _fltFadeSeconds: float = 2.5
var _bolFading: bool = false
var _bolChangingClouds: bool = false
## True while faded out completely: nothing is rendered.
var _bolHidden: bool = false
## Frame number before which a fade holds still.
var _intFadeStartFrame: int = 0
var _bolSkipStartupFade: bool = false
var _intLightSteps: int = 5
var _intRainSteps: int = 40
var _fltRainFall: float = 0.0
## Top-down weather map: tiny and never drawn until there is rain.
var _dicWetMap: Dictionary = {}
var _nodRainMap: WebCloudRainMap
var _fltStepBase: float = 70.0
var _objPace := WebCloudPace.new()
var _intLastFrameUsec: int = 0
## The cap it has put on Engine.max_fps, 0 = none.
var _intOwnCap: int = 0


func _ready() -> void:
	# Run after cameras and controllers have moved this frame.
	process_priority = 1000
	add_to_group(WebSight.strGroup)
	if bolWebSettings and OS.has_feature("web"):
		intQuality = intWebQuality
		fltResolutionScale = fltWebResolutionScale
		intHoldFps = intWebHoldFps
	_set_cap()
	if resCloudData == null:
		resCloudData = WebCloudData.new()
	if not resCloudData.is_baked():
		await _bake_at_runtime()
	_resDrawn = resCloudData.get_scaled(fltCloudScale)
	_build_nodes()
	_apply_quality()
	# Start invisible and fade in once the first few frames have rendered.
	fltOpacity = 0.0 if fltFadeInSeconds > 0.0 else 1.0
	_intFadeStartFrame = intFadeDelayFrames
	fade_to(1.0, 0.0 if _bolSkipStartupFade else fltFadeInSeconds)
	bolReady = true
	print("[WebClouds] Renderer ready: quality %s, scale %.2f, HDR storage %s" % [Quality.keys()[intQuality], fltResolutionScale, bolHdrStorage])
	if intHoldFps > 0:
		print("[WebClouds] Holding %d fps" % intHoldFps)
	ready_to_render.emit()


func _bake_at_runtime() -> void:
	var resBaker := WebCloudBaker.new(get_tree(), 12)
	resBaker.progress_changed.connect(_on_bake_progress)
	resBaker.progress_changed.connect(func(_strStage: String, _fltProgress: float) -> void: fltBakeOverall = resBaker.fltOverall)
	await resBaker.bake(resCloudData)
	if strBakeSavePath != "" and OS.has_feature("editor"):
		_save_bake()


## Saves the new bake, but never replaces an existing file unless bolOverwriteBake is on.
func _save_bake() -> void:
	var bolFileExists := ResourceLoader.exists(strBakeSavePath)
	if bolFileExists and not bolOverwriteBake:
		push_warning("[WebClouds] New bake NOT saved: %s already exists and was kept. To replace it, turn on bolOverwriteBake on the WebCloudRenderer node, or set strBakeSavePath to a new file." % strBakeSavePath)
		return
	var intError := ResourceSaver.save(resCloudData, strBakeSavePath, ResourceSaver.FLAG_COMPRESS)
	if intError != OK:
		push_error("[WebClouds] Could not save the bake to %s: %s" % [strBakeSavePath, error_string(intError)])
	elif bolFileExists:
		push_warning("[WebClouds] Replaced the existing bake at %s. Turn bolOverwriteBake off again to protect it." % strBakeSavePath)
	else:
		print("[WebClouds] Saved bake to %s" % strBakeSavePath)


func _on_bake_progress(strStage: String, fltProgress: float) -> void:
	strBakeStage = strStage
	fltBakeProgress = fltProgress
	bake_progress.emit(strStage, fltProgress)


func _set_cloud_textures(resMaterial: ShaderMaterial) -> void:
	resMaterial.set_shader_parameter("texShape", _resDrawn.get_shape_texture())
	resMaterial.set_shader_parameter("texDetailLow", _resDrawn.get_detail_low_texture())
	resMaterial.set_shader_parameter("texDetailHigh", _resDrawn.get_detail_high_texture())


## Swap to other clouds while running, such as another type. The old ones fade
## out and the new ones in, over fltSeconds each (0 = at once). Data that is not
## baked yet is baked first, with bake_progress. Await it to know when it is done.
func change_clouds(resData: WebCloudData, fltSeconds: float = 1.0) -> void:
	if resData == null or _bolChangingClouds or not bolReady:
		return
	_bolChangingClouds = true
	if not resData.is_baked():
		var resBaker := WebCloudBaker.new(get_tree(), 12)
		resBaker.progress_changed.connect(_on_bake_progress)
		await resBaker.bake(resData)
	var fltBefore := maxf(_fltFadeTarget, 0.0)
	if fltSeconds > 0.0 and fltOpacity > 0.0:
		fade_to(0.0, fltSeconds)
		while fltOpacity > 0.0 and _fltFadeTarget <= 0.0:
			await get_tree().process_frame
	resCloudData = resData
	_resDrawn = resData.get_scaled(fltCloudScale)
	for resMaterial in _resMarchMaterialArray:
		_set_cloud_textures(resMaterial)
	reset_history()
	print("[WebClouds] Clouds changed to %s" % WebCloudData.CloudType.keys()[resData.intType].to_lower())
	if fltSeconds > 0.0 and fltBefore > 0.0:
		fade_to(fltBefore, fltSeconds)
	_bolChangingClouds = false


func _build_nodes() -> void:
	# First, as viewports are drawn in the order they join and the clouds read it.
	_nodRainMap = WebCloudRainMap.new()
	add_child(_nodRainMap)
	var resMarchShader: Shader = load("res://web_clouds/shaders/web_cloud_march.gdshader")
	for intIndex in 2:
		var nodViewport := SubViewport.new()
		nodViewport.name = "CloudViewport%d" % intIndex
		nodViewport.transparent_bg = true
		nodViewport.use_hdr_2d = bolHdrStorage
		nodViewport.disable_3d = true
		nodViewport.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		nodViewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		nodViewport.size = Vector2i(8, 8)
		var nodRect := ColorRect.new()
		nodRect.name = "MarchRect"
		nodRect.set_anchors_preset(Control.PRESET_FULL_RECT)
		var resMaterial := ShaderMaterial.new()
		resMaterial.shader = resMarchShader
		_set_cloud_textures(resMaterial)
		nodRect.material = resMaterial
		nodViewport.add_child(nodRect)
		add_child(nodViewport)
		_nodViewportArray.append(nodViewport)
		_resMarchMaterialArray.append(resMaterial)
	# Each viewport reads the other as history.
	_resMarchMaterialArray[0].set_shader_parameter("texHistory", _nodViewportArray[1].get_texture())
	_resMarchMaterialArray[1].set_shader_parameter("texHistory", _nodViewportArray[0].get_texture())

	if bolSpread:
		_build_spread()
	_resCompositeMaterial = ShaderMaterial.new()
	_resCompositeMaterial.shader = load("res://web_clouds/shaders/web_cloud_composite.gdshader")
	_resCompositeMaterial.render_priority = Material.RENDER_PRIORITY_MAX
	var resQuad := QuadMesh.new()
	resQuad.size = Vector2(2.0, 2.0)
	_nodComposite = MeshInstance3D.new()
	_nodComposite.name = "CloudComposite"
	_nodComposite.mesh = resQuad
	_nodComposite.material_override = _resCompositeMaterial
	_nodComposite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nodComposite.custom_aabb = AABB(Vector3(-1.0e6, -1.0e6, -1.0e6), Vector3(2.0e6, 2.0e6, 2.0e6))
	_nodComposite.extra_cull_margin = 16384.0
	add_child(_nodComposite)


## The viewports for bolSpread. Each sits inside the one it is for, so it is drawn first.
func _build_spread() -> void:
	for intIndex: int in 2:
		var nodSpread: SubViewport = SubViewport.new()
		nodSpread.name = "SpreadViewport"
		nodSpread.transparent_bg = true
		nodSpread.use_hdr_2d = bolHdrStorage
		nodSpread.disable_3d = true
		nodSpread.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
		nodSpread.render_target_update_mode = SubViewport.UPDATE_DISABLED
		nodSpread.size = Vector2i(8, 8)
		_nodViewportArray[intIndex].add_child(nodSpread)
		_nodSpreadArray.append(nodSpread)
		var resMaterial: ShaderMaterial = ShaderMaterial.new()
		resMaterial.shader = load("res://web_clouds/shaders/web_cloud_resolve.gdshader")
		resMaterial.set_shader_parameter("texMarch", nodSpread.get_texture())
		resMaterial.set_shader_parameter("texHistory", _nodViewportArray[1 - intIndex].get_texture())
		_resResolveMaterialArray.append(resMaterial)


## Changes between drawing the whole image each frame and a quarter of it: the
## march moves into the small viewport, and the resolve takes its place.
func _set_spreading(bolOn: bool) -> void:
	if bolOn == _bolSpreading:
		return
	_bolSpreading = bolOn
	_bolHistoryValid = false
	if _nodSpreadArray.is_empty():
		_build_spread()
	for intIndex: int in 2:
		var nodMarch: Node = (_nodSpreadArray[intIndex] if not bolOn else _nodViewportArray[intIndex]).get_node("MarchRect")
		nodMarch.reparent(_nodSpreadArray[intIndex] if bolOn else _nodViewportArray[intIndex], false)
		if bolOn:
			var nodResolve: ColorRect = ColorRect.new()
			nodResolve.name = "ResolveRect"
			nodResolve.set_anchors_preset(Control.PRESET_FULL_RECT)
			nodResolve.material = _resResolveMaterialArray[intIndex]
			_nodViewportArray[intIndex].add_child(nodResolve)
		else:
			_nodViewportArray[intIndex].get_node("ResolveRect").free()


func _enter_tree() -> void:
	if bolReady:
		_set_cap()


## Puts the cap on, or takes its own off. One set by the game or the project stays.
func _set_cap() -> void:
	var intWanted := intHoldFps if bolHoldCaps else 0
	if Engine.max_fps == _intOwnCap or Engine.max_fps == 0:
		Engine.max_fps = intWanted
		_intOwnCap = intWanted


func _restart_pace() -> void:
	_objPace.restart()
	_intLastFrameUsec = 0
	if is_inside_tree():
		_set_cap()
	if bolReady:
		_apply_quality()
		print("[WebClouds] %s" % ("Holding %d fps" % intHoldFps if intHoldFps > 0 else "Holding no frame rate"))


## Less or more detail, going by how long the last frames took.
func _update_pace() -> void:
	if intHoldFps <= 0:
		return
	var intNow := Time.get_ticks_usec()
	var fltSeconds := (intNow - _intLastFrameUsec) / 1000000.0
	var bolFirst := _intLastFrameUsec == 0
	_intLastFrameUsec = intNow
	if bolFirst or not bolSettled or _bolFading or _bolChangingClouds:
		_objPace.skip()
		return
	# A cap below the wanted rate is the best there is.
	var fltWanted := float(intHoldFps if Engine.max_fps <= 0 else mini(intHoldFps, Engine.max_fps))
	if _objPace.update(fltSeconds, fltWanted):
		_apply_quality()
	if _objPace.strNews != "":
		print("[WebClouds] Holding %d fps: %s (clouds at %.2f, %s)" % [intHoldFps, _objPace.strNews, get_drawn_scale(), Quality.keys()[get_drawn_quality()].to_lower()])


## fltResolutionScale and intQuality as drawn now, after what was given up to
## hold intHoldFps.
func get_drawn_scale() -> float:
	return maxf(fltResolutionScale * WebCloudPace.varLevelArray[_objPace.intLevel][0], minf(fltResolutionScale, 0.2))


func get_drawn_quality() -> Quality:
	return maxi(intQuality - WebCloudPace.varLevelArray[_objPace.intLevel][1], Quality.LOW) as Quality


## For a line on screen: "holding 30 fps, clouds at 0.60 medium".
func describe_pace() -> String:
	if intHoldFps <= 0:
		return "holding no frame rate"
	var bolLate := _objPace.fltMeasuredFps > 0.0 and _objPace.fltMeasuredFps < intHoldFps * WebCloudPace.fltLateShare
	return "%s %d fps, clouds at %.2f %s" % ["can't hold" if bolLate else "holding", intHoldFps, get_drawn_scale(), Quality.keys()[get_drawn_quality()].to_lower()]


func _apply_quality() -> void:
	match get_drawn_quality():
		Quality.LOW:
			intMaxSteps = 64
			_intLightSteps = 3
			_intRainSteps = 26
			_fltStepBase = 110.0
		Quality.MEDIUM:
			intMaxSteps = 96
			_intLightSteps = 4
			_intRainSteps = 40
			_fltStepBase = 80.0
		Quality.HIGH:
			intMaxSteps = 144
			_intLightSteps = 6
			_intRainSteps = 64
			_fltStepBase = 55.0
	_bolHistoryValid = false


## The clouds as they are now, at their present scale: for looking up sizes,
## heights and distances. Don't change it; change resCloudData and bake.
func get_cloud_data() -> WebCloudData:
	return _resDrawn if _resDrawn != null else resCloudData


## bolNoRepeat, where it can be used: it cuts the sky into patches, and would cut
## through giant thunderclouds. Their tile is 40 km wide, so a copy is far off.
func is_never_repeating() -> bool:
	return bolNoRepeat and resCloudData != null and resCloudData.intGiantCount == 0


## The camera the clouds are drawn for: nodCamera if set, otherwise the
## viewport's current Camera3D.
func get_render_camera() -> Camera3D:
	if nodCamera != null and is_instance_valid(nodCamera):
		return nodCamera
	return get_viewport().get_camera_3d()


## Fade the clouds in (to fully visible) over fltSeconds.
func fade_in(fltSeconds: float = fltFadeInSeconds) -> void:
	fade_to(1.0, fltSeconds)


## Fade the clouds out (to invisible) over fltSeconds. Once invisible they cost
## almost nothing until the next fade.
func fade_out(fltSeconds: float = fltFadeInSeconds) -> void:
	fade_to(0.0, fltSeconds)


## Fade to any opacity 0..1 over fltSeconds (0 = jump).
func fade_to(fltTarget: float, fltSeconds: float) -> void:
	_fltFadeTarget = clampf(fltTarget, 0.0, 1.0)
	_fltFadeSeconds = maxf(fltSeconds, 0.0)
	_bolFading = true


func _update_fade(fltDelta: float) -> void:
	# Hold at the starting opacity until the clouds have rendered a few frames.
	if not _bolFading or _intFrame < _intFadeStartFrame:
		return
	if _fltFadeSeconds <= 0.0:
		fltOpacity = _fltFadeTarget
	else:
		fltOpacity = move_toward(fltOpacity, _fltFadeTarget, fltDelta / _fltFadeSeconds)
	if is_equal_approx(fltOpacity, _fltFadeTarget):
		fltOpacity = _fltFadeTarget
		_bolFading = false
		print("[WebClouds] Fade finished at opacity %.2f" % fltOpacity)
		fade_finished.emit(fltOpacity)
		if not bolSettled:
			bolSettled = true
			print("[WebClouds] Clouds settled after %d frames" % (_intFrame + 1))
			clouds_settled.emit()


## Finish the current fade at once (it still waits for intFadeDelayFrames, so
## the first visible frame is smooth). For a loading screen covering the view:
## the clouds are complete when it lifts instead of still fading in.
func skip_fade() -> void:
	if _bolFading:
		_fltFadeSeconds = 0.0
	if not bolReady:
		# Called before the startup fade has begun: it will start finished.
		_bolSkipStartupFade = true


## How far the clouds are through forming, 0..1, for a progress bar: the bake
## (if one runs) up to 0.8, then the startup frames and fade-in up to 1.
func get_forming_progress() -> float:
	if bolSettled:
		return 1.0
	if not bolReady:
		return 0.8 * fltBakeOverall
	var fltFrames := float(mini(_intFrame, intFadeDelayFrames)) / float(maxi(intFadeDelayFrames, 1))
	return 0.8 + 0.1 * fltFrames + 0.1 * fltOpacity


func reset_history() -> void:
	_bolHistoryValid = false


func _process(fltDelta: float) -> void:
	if not bolReady:
		return
	var nodActiveCamera := get_render_camera()
	if nodActiveCamera == null:
		return
	if nodActiveCamera != _nodLastCamera:
		# A different camera: last frame's clouds no longer line up.
		print("[WebClouds] Rendering clouds for camera %s%s" % [nodActiveCamera.get_path(), "" if nodActiveCamera == nodCamera else " (active camera)"])
		_nodLastCamera = nodActiveCamera
		_bolHistoryValid = false
	if bolAutoFloatingOrigin:
		_auto_shift_origin(nodActiveCamera)
	_vc3DetailOffset += vc3Wind * fltDelta

	# Faded out: nothing to see, so don't march. The sky still follows the sun.
	var bolHidden := fltOpacity <= 0.0 and not _bolFading
	if bolHidden != _bolHidden:
		_bolHidden = bolHidden
		_nodComposite.visible = not bolHidden
		_bolHistoryValid = false
		# Coming back: let the blending settle again before anything shows.
		_intFadeStartFrame = _intFrame + intFadeDelayFrames
		print("[WebClouds] %s" % ("Faded out: cloud rendering paused" if bolHidden else "Cloud rendering resumed"))
	if bolHidden:
		_restore_sun_glint()
		_apply_lighting(_resMarchMaterialArray[0])
		return

	_update_pace()
	var vc3Eye: Vector3 = nodActiveCamera.global_position
	_set_spreading(bolSpread and bolTemporal and not bolDebugSteps and get_front(vc3Eye) == null and _dicLastLights.is_empty()
		and get_tree().get_node_count_in_group(WebCloudLight.strGroup) == 0 and WebPusher.collect(self, vc3Eye, false).is_empty())
	var dicView := _compute_view(nodActiveCamera)
	var vc2iWanted: Vector2i = dicView["vc2iSize"]
	if vc2iWanted != vc2iCloudSize:
		vc2iCloudSize = vc2iWanted
		for nodViewport in _nodViewportArray:
			# Colour, with half-size depth beside it (see web_cloud_march).
			nodViewport.size = Vector2i(vc2iCloudSize.x + ((vc2iCloudSize.x + 1) >> 1), vc2iCloudSize.y)
		_bolHistoryValid = false
	if _bolSpreading:
		var vc2iQuarter: Vector2i = Vector2i((vc2iCloudSize.x + 1) >> 1, (vc2iCloudSize.y + 1) >> 1)
		for nodSpread: SubViewport in _nodSpreadArray:
			# With rain, its image goes below the depth.
			nodSpread.size = Vector2i(vc2iQuarter.x * 2, vc2iCloudSize.y if _get_rain_now() != null else vc2iQuarter.y)

	var intCurrent := _intFrame % 2
	var nodViewport := _nodViewportArray[intCurrent]
	var resMaterial := _resMarchMaterialArray[intCurrent]

	var trnCam: Transform3D = dicView["trnHead"]
	var matProjection: Projection = dicView["matProjection"]
	var matViewProj := matProjection * Projection(trnCam.affine_inverse())

	_set_volume_uniforms(resMaterial)
	resMaterial.set_shader_parameter("vc2iColorSize", vc2iCloudSize)
	resMaterial.set_shader_parameter("vc3CamPos", trnCam.origin)
	resMaterial.set_shader_parameter("matCamBasis", trnCam.basis.orthonormalized())
	resMaterial.set_shader_parameter("matInvProjection", matProjection.inverse())
	resMaterial.set_shader_parameter("matPrevViewProj", _matPrevViewProj)
	resMaterial.set_shader_parameter("vc3PrevCamPos", _vc3PrevCamPos)
	resMaterial.set_shader_parameter("intFrame", _intFrame)
	resMaterial.set_shader_parameter("bolHistoryValid", bolTemporal and _bolHistoryValid)
	# A wall fills far more of the view, over a longer way, than other clouds.
	var bolWall := is_instance_valid(_nodLastFront) and _nodLastFront.get_repeat() > 0.0
	resMaterial.set_shader_parameter("intMaxSteps", mini(roundi(intMaxSteps * 1.6), 256) if bolWall else intMaxSteps)
	resMaterial.set_shader_parameter("intLightSteps", _intLightSteps)
	resMaterial.set_shader_parameter("fltStepBase", _fltStepBase * _resDrawn.fltStepFactor)
	resMaterial.set_shader_parameter("fltShadeScale", _resDrawn.fltShadeScale)
	var bolDusty := intStyle == CloudStyle.DUSTY
	var colTint := colDusty if bolDusty else colCloud
	resMaterial.set_shader_parameter("bolAnime", intStyle == CloudStyle.ANIME)
	resMaterial.set_shader_parameter("vc3CloudColor", Vector3(colTint.r, colTint.g, colTint.b))
	resMaterial.set_shader_parameter("fltExtinction", fltExtinction * (0.2 if bolDusty else 1.0))
	resMaterial.set_shader_parameter("fltErosion", fltErosion * _resDrawn.fltErosionFactor)
	resMaterial.set_shader_parameter("fltEdgeErosion", fltEdgeErosion)
	var fltScaleLow := fltDetailScaleLow * _resDrawn.fltDetailFactor
	var fltScaleHigh := fltDetailScaleHigh * _resDrawn.fltDetailFactor
	resMaterial.set_shader_parameter("fltDetailScaleLow", fltScaleLow)
	resMaterial.set_shader_parameter("fltDetailScaleHigh", fltScaleHigh)
	resMaterial.set_shader_parameter("vc3DetailOffsetLow", _wrap_offset(vc3WorldOffset + _vc3DetailOffset, 1.0 / fltScaleLow))
	resMaterial.set_shader_parameter("vc3DetailOffsetHigh", _wrap_offset(vc3WorldOffset + _vc3DetailOffset * 2.0, 1.0 / fltScaleHigh))
	resMaterial.set_shader_parameter("fltMaxDistance", fltMaxDistance)
	resMaterial.set_shader_parameter("fltFogDistance", fltFogDistance)
	resMaterial.set_shader_parameter("fltColorEncode", 1.0 if bolHdrStorage else 0.25)
	resMaterial.set_shader_parameter("bolUseSdf", bolUseSdf)
	resMaterial.set_shader_parameter("bolDebugSteps", bolDebugSteps)
	_apply_lighting(resMaterial)
	var nodFront := get_front(trnCam.origin)
	_set_front_uniforms(resMaterial, nodFront)
	_set_front_look_uniforms(resMaterial, nodFront)
	_set_light_uniforms(resMaterial, trnCam.origin)
	_update_rain(resMaterial, trnCam.origin, fltDelta)
	_nodPusherArray = WebPusher.collect(self, trnCam.origin, false)
	WebPusher.set_uniforms(resMaterial, _nodPusherArray)

	resMaterial.set_shader_parameter("bolSpread", _bolSpreading)
	if _bolSpreading:
		# Across, so that two frames already touch every row and column.
		var vc2iPixel: Vector2i = [Vector2i(0, 0), Vector2i(1, 1), Vector2i(1, 0), Vector2i(0, 1)][_intFrame % 4]
		resMaterial.set_shader_parameter("vc2iSpreadPixel", vc2iPixel)
		var resResolve: ShaderMaterial = _resResolveMaterialArray[intCurrent]
		resResolve.set_shader_parameter("vc2iSpreadPixel", vc2iPixel)
		resResolve.set_shader_parameter("vc2iColorSize", vc2iCloudSize)
		resResolve.set_shader_parameter("vc3CamPos", trnCam.origin)
		resResolve.set_shader_parameter("matCamBasis", trnCam.basis.orthonormalized())
		resResolve.set_shader_parameter("matInvProjection", matProjection.inverse())
		resResolve.set_shader_parameter("matPrevViewProj", _matPrevViewProj)
		resResolve.set_shader_parameter("bolHistoryValid", _bolHistoryValid)
		resResolve.set_shader_parameter("fltMaxDistance", fltMaxDistance)
		_nodSpreadArray[intCurrent].render_target_update_mode = SubViewport.UPDATE_ONCE
	nodViewport.render_target_update_mode = SubViewport.UPDATE_ONCE

	_resCompositeMaterial.set_shader_parameter("texCloud", nodViewport.get_texture())
	_resCompositeMaterial.set_shader_parameter("vc2iColorSize", vc2iCloudSize)
	_resCompositeMaterial.set_shader_parameter("fltColorDecode", 1.0 if bolHdrStorage else 4.0)
	_resCompositeMaterial.set_shader_parameter("fltCameraFar", nodActiveCamera.far)
	_resCompositeMaterial.set_shader_parameter("bolSoftDepth", bolSoftDepth)
	_resCompositeMaterial.set_shader_parameter("bolWater", bolWater)
	_resCompositeMaterial.set_shader_parameter("fltWaterHeight", fltWaterHeight)
	_resCompositeMaterial.set_shader_parameter("fltShadowHaze", fltShadowHaze)
	_resCompositeMaterial.set_shader_parameter("fltInkStrength", fltInkStrength if intStyle == CloudStyle.ANIME and not bolDebugSteps else 0.0)
	_resCompositeMaterial.set_shader_parameter("vc3InkColor", Vector3(colInk.r, colInk.g, colInk.b) * lerpf(0.25, 1.0, _fltDaylight))
	_set_shadow_uniforms(nodFront)
	_set_composite_view_uniforms(dicView)
	# Before _update_fade(): it sends signals, and what they call may reset this.
	_matPrevViewProj = matViewProj
	_vc3PrevCamPos = trnCam.origin
	_bolHistoryValid = true
	_update_fade(fltDelta)
	# Smoothstep easing: starts and ends gently.
	_resCompositeMaterial.set_shader_parameter("fltCloudOpacity", fltOpacity * fltOpacity * (3.0 - 2.0 * fltOpacity))
	_intFrame += 1


## The view the clouds are raymarched for this frame. Override for other
## setups (the VR renderer uses one wide view covering both eyes).
## Returns trnHead (Transform3D), matProjection (Projection), vc2iSize (cloud
## image size, Vector2i).
func _compute_view(nodActiveCamera: Camera3D) -> Dictionary:
	var vc2Screen := get_viewport().get_visible_rect().size
	var fltScale := get_drawn_scale()
	return {
		"trnHead": nodActiveCamera.global_transform,
		"matProjection": nodActiveCamera.get_camera_projection(),
		"vc2iSize": Vector2i(maxi(roundi(vc2Screen.x * fltScale), 16), maxi(roundi(vc2Screen.y * fltScale), 16)),
	}


## Extra composite uniforms that depend on the view (none for a flat camera).
func _set_composite_view_uniforms(_dicView: Dictionary) -> void:
	pass


## Cloud volume placement, shared by the march and the shadow pass. Slab
## heights become local; X/Z offset is wrapped to one tile so float32 stays
## precise however far the world has been shifted.
func _set_volume_uniforms(resMaterial: ShaderMaterial) -> void:
	resMaterial.set_shader_parameter("bolCloudLayer", bolCloudLayer)
	resMaterial.set_shader_parameter("fltTileSize", _resDrawn.fltTileSize)
	resMaterial.set_shader_parameter("fltCloudBottom", _resDrawn.fltCloudBottom - vc3WorldOffset.y)
	resMaterial.set_shader_parameter("fltCloudTop", _resDrawn.fltCloudTop - vc3WorldOffset.y)
	resMaterial.set_shader_parameter("vc2ShapeOffset", Vector2(fposmod(vc3WorldOffset.x, _resDrawn.fltTileSize), fposmod(vc3WorldOffset.z, _resDrawn.fltTileSize)))
	resMaterial.set_shader_parameter("fltShapeSizeY", float(_resDrawn.intSizeY))
	resMaterial.set_shader_parameter("fltSdfRange", _resDrawn.fltSdfRange)
	resMaterial.set_shader_parameter("fltSdfMargin", _resDrawn.get_sdf_margin())
	resMaterial.set_shader_parameter("bolNoRepeat", is_never_repeating())
	if is_never_repeating():
		WebCloudPatches.set_uniforms(resMaterial, _resDrawn, vc3WorldOffset)
	var nodEdge := get_edge()
	resMaterial.set_shader_parameter("bolEdge", nodEdge != null)
	if nodEdge != null:
		nodEdge.set_uniforms(resMaterial)


## The WebCloudEdge that cuts the clouds off, or null: the first visible one.
func get_edge() -> WebCloudEdge:
	if not is_inside_tree():
		return null
	for nodEach: WebCloudEdge in get_tree().get_nodes_in_group(WebCloudEdge.strGroup):
		if nodEach.is_visible_in_tree() and not nodEach.is_queued_for_deletion():
			return nodEach
	return null


func _set_shadow_uniforms(nodFront: WebCloudFront) -> void:
	_resCompositeMaterial.set_shader_parameter("bolCloudShadows", bolCloudShadows)
	if not bolCloudShadows:
		return
	if _get_rain_now() == null:
		_set_volume_uniforms(_resCompositeMaterial)
	_set_front_uniforms(_resCompositeMaterial, nodFront)
	WebPusher.set_uniforms(_resCompositeMaterial, _nodPusherArray)
	_resCompositeMaterial.set_shader_parameter("texShape", _resDrawn.get_shape_texture())
	_resCompositeMaterial.set_shader_parameter("vc3SunDir", _vc3SunDirCurrent)
	# Shadows only matter while the sun is actually lighting the scene.
	_resCompositeMaterial.set_shader_parameter("fltShadowStrength", fltShadowStrength * _fltDaylight)
	_resCompositeMaterial.set_shader_parameter("fltShadowDensity", fltShadowDensity)
	_resCompositeMaterial.set_shader_parameter("intShadowSteps", intShadowSteps)


## Rain this frame: keeps the weather map up to date and hands it to the march
## and the composite.
func _update_rain(resMaterial: ShaderMaterial, vc3CamPos: Vector3, fltDelta: float) -> void:
	var resNow := _get_rain_now()
	var bolRain := resNow != null
	resMaterial.set_shader_parameter("bolRain", bolRain)
	_resCompositeMaterial.set_shader_parameter("bolRain", bolRain)
	_update_sun_glint(vc3CamPos, fltDelta, bolRain)
	if not bolRain:
		return
	var dicHeights := _get_rain_heights()
	_set_volume_uniforms(_resCompositeMaterial)
	_resCompositeMaterial.set_shader_parameter("vc3SunDir", _vc3SunDirCurrent)
	_nodRainMap.update(self, vc3CamPos, _vc3SunDirCurrent)
	# Rain falls about 9 m/s; the streaks show it a good deal faster than life
	# would from afar, or they would seem to hang still.
	_fltRainFall = fposmod(_fltRainFall + fltDelta * 40.0, 26000.0)
	var vc2Downwind := Vector2(vc3Wind.x, vc3Wind.z).normalized() if vc3Wind.length_squared() > 0.0001 else Vector2.RIGHT
	for resEach: ShaderMaterial in [resMaterial, _resCompositeMaterial]:
		_nodRainMap.set_uniforms(resEach)
		resEach.set_shader_parameter("fltRainPlane", dicHeights["fltPlane"])
		resEach.set_shader_parameter("fltRainBase", dicHeights["fltBase"])
		resEach.set_shader_parameter("fltRainTop", dicHeights["fltTop"])
		resEach.set_shader_parameter("fltRainFloor", resNow.fltGroundHeight - vc3WorldOffset.y)
		resEach.set_shader_parameter("fltRainThickness", resNow.fltRainThickness)
		resEach.set_shader_parameter("vc2RainSlant", vc2Downwind * resNow.fltSlant)
		resEach.set_shader_parameter("vc3RainSunDir", _vc3SunDirCurrent)
	resMaterial.set_shader_parameter("intRainSteps", _intRainSteps)
	resMaterial.set_shader_parameter("fltStormDark", resNow.fltCloudDarkness)
	resMaterial.set_shader_parameter("fltAirDark", resNow.fltAirDarkness)
	resMaterial.set_shader_parameter("fltRainGlow", resNow.fltSunGlow)
	resMaterial.set_shader_parameter("fltRainStreaks", resNow.fltStreaks)
	resMaterial.set_shader_parameter("vc3StreakOffset", Vector3(fposmod(vc3WorldOffset.x / 2600.0, 1.0), _fltRainFall / 26000.0, fposmod(vc3WorldOffset.z / 2600.0, 1.0)))
	_resCompositeMaterial.set_shader_parameter("fltGroundDark", resNow.fltGroundDarkness * _fltDaylight)


## For a ground shader that gets wet: the weather map and how to read it, or an
## empty Dictionary before the first rain. Once it stops, the last map stays.
## "texture" (B = storm strength, R = sunlight that gets through), "centre" (scene
## x, z), "size" (metres), "plane" (height it is drawn for), "top" and "slant" (rain
## at a height lands slant * (top - height) downwind), "travel" (metres a second the
## weather moves) and "raining".
func get_wet_map() -> Dictionary:
	if _nodRainMap == null or _nodRainMap.intDrawn == 0:
		return {}
	var resNow := _get_rain_now()
	if resNow != null:
		var dicHeights := _get_rain_heights()
		var vc2Wind := Vector2(vc3Wind.x, vc3Wind.z)
		var vc2Downwind := vc2Wind.normalized() if vc3Wind.length_squared() > 0.0001 else Vector2.RIGHT
		var nodStorm := get_storm()
		if nodStorm != null:
			var vc3Way := -nodStorm.get_front_transform().basis.z * nodStorm.fltSpeed if nodStorm.bolMoving else Vector3.ZERO
			vc2Wind = Vector2(vc3Way.x, vc3Way.z)
		_dicWetMap = {"texture": _nodRainMap.get_texture(), "size": WebCloudRainMap.fltSize, "plane": dicHeights["fltPlane"],
			"top": dicHeights["fltTop"], "slant": vc2Downwind * resNow.fltSlant, "travel": vc2Wind}
	_dicWetMap["centre"] = _nodRainMap.vc2Centre
	_dicWetMap["raining"] = resNow != null
	return _dicWetMap


## The rain settings in force: resRain, or a single storm's own when there are
## none. Null = dry.
func _get_rain_now() -> WebCloudRain:
	var nodStorm := get_storm()
	if resRain != null and (bolCloudLayer or nodStorm != null):
		return resRain
	if nodStorm != null:
		return nodStorm.get_rain_look()
	var nodEdge := get_edge()
	return nodEdge.get_rain_look() if nodEdge != null and nodEdge.fltRain > 0.0 and bolCloudLayer else null


## The WebCloudStorm being drawn, or null.
func get_storm() -> WebCloudStorm:
	return _nodLastFront as WebCloudStorm if is_instance_valid(_nodLastFront) else null


## Scene heights the weather map works with: fltPlane = below every cloud,
## fltBase = the lowest bases, fltTop = no rain starts higher.
func _get_rain_heights() -> Dictionary:
	var fltPlane := INF
	var fltBase := INF
	var fltTop := -INF
	if bolCloudLayer:
		fltPlane = _resDrawn.fltCloudBottom - vc3WorldOffset.y
		fltBase = _resDrawn.fltCumulusBase - vc3WorldOffset.y
		fltTop = WebCloudWeather.get_rain_top(_resDrawn) - vc3WorldOffset.y
	var nodStorm := get_storm()
	if nodStorm != null:
		fltPlane = minf(fltPlane, nodStorm.get_base_height() - 400.0)
		fltBase = minf(fltBase, nodStorm.get_base_height())
		fltTop = maxf(fltTop, nodStorm.get_base_height() + 400.0)
	return {"fltPlane": fltPlane, "fltBase": fltBase, "fltTop": fltTop}


## Storm strength 0..1 of the rain at a scene position: 0 = dry. Worked out on
## the CPU from the same map, for sounds, drops on the camera and so on.
func get_rain(vc3ScenePos: Vector3) -> float:
	var resNow := _get_rain_now()
	if resNow == null or _resDrawn == null:
		return 0.0
	var fltTop: float = _get_rain_heights()["fltTop"]
	var vc2Downwind := Vector2(vc3Wind.x, vc3Wind.z).normalized() if vc3Wind.length_squared() > 0.0001 else Vector2.RIGHT
	var vc2Back := vc2Downwind * resNow.fltSlant * maxf(fltTop - vc3ScenePos.y, 0.0)
	var vc3Source := vc3ScenePos - Vector3(vc2Back.x, 0.0, vc2Back.y)
	var fltStorm := 0.0
	var fltBase := 0.0
	if bolCloudLayer:
		var vc2Source := Vector2(vc3Source.x + vc3WorldOffset.x, vc3Source.z + vc3WorldOffset.z)
		var colMap := WebCloudPatches.sample_weather(_resDrawn, vc2Source) if is_never_repeating() else WebCloudWeather.sample(_resDrawn, vc2Source)
		var fltBand := 0.0
		var nodEdge := get_edge()
		if nodEdge != null:
			var fltBehind := nodEdge.get_behind(vc3Source)
			colMap.r *= nodEdge.get_kept(fltBehind)
			colMap.b *= sqrt(nodEdge.get_kept(fltBehind))
			fltBand = nodEdge.get_band_rain(fltBehind)
		fltStorm = maxf(resNow.storm_of_rank(colMap.g), fltBand) * WebCloudWeather.get_core(_resDrawn, colMap)
		fltBase = lerpf(_resDrawn.fltCloudBottom, WebCloudWeather.get_rain_top(_resDrawn), colMap.a) - vc3WorldOffset.y
	var nodStorm := get_storm()
	if nodStorm != null:
		var fltOwn := nodStorm.get_core(vc3Source) * nodStorm.get_rain_strength()
		if fltOwn > fltStorm:
			fltStorm = fltOwn
			fltBase = nodStorm.get_base_height()
	return maxf(fltStorm - 0.1, 0.0) / 0.9 * (1.0 - smoothstep(fltBase - 400.0, fltBase + 150.0, vc3ScenePos.y))


## Share of the sunlight that gets through the clouds to a scene position, 0..1.
func get_sunlight(vc3ScenePos: Vector3) -> float:
	if _resDrawn == null or _vc3SunDirCurrent.y <= 0.02:
		return 0.0
	var fltOptical := 0.0
	if bolCloudLayer:
		var fltFrom := maxf((_resDrawn.fltCloudBottom - vc3WorldOffset.y - vc3ScenePos.y) / _vc3SunDirCurrent.y, 0.0)
		var fltTo := minf((_resDrawn.fltCloudTop - vc3WorldOffset.y - vc3ScenePos.y) / _vc3SunDirCurrent.y, fltFrom + 20000.0)
		var fltStep := maxf(fltTo - fltFrom, 0.0) / 14.0
		var nodEdge := get_edge()
		for intI in 14:
			var vc3At := vc3ScenePos + vc3WorldOffset + _vc3SunDirCurrent * (fltFrom + (intI + 0.5) * fltStep)
			# The bake itself, as the weather map reads it, not the visible surface.
			var fltRaw := WebCloudPatches.sample(_resDrawn, vc3At).y if is_never_repeating() else _resDrawn._sample_bytes(_resDrawn.intShapeByteArray, 2, 1, vc3At)
			fltOptical += _cut_density(fltRaw, vc3At - vc3WorldOffset, nodEdge) * fltStep
	var nodFront := _nodLastFront if is_instance_valid(_nodLastFront) else null
	if nodFront != null:
		for intI in 20:
			fltOptical += nodFront.get_front_density(vc3ScenePos + _vc3SunDirCurrent * (intI + 0.5) * 1500.0) * 1500.0
	return exp(-fltOptical * fltShadowDensity)


## The sun's reflection on water is drawn by the scene, which knows nothing of
## the clouds, and darkening the picture afterwards leaves a flat grey patch. So
## the sun's highlight is turned down by the cloud over the place it shows.
func _update_sun_glint(vc3CamPos: Vector3, fltDelta: float, bolOn: bool) -> void:
	var nodLight := get_sun_light()
	if nodLight != _nodGlintLight:
		_restore_sun_glint()
	if not bolOn or not bolDimSunGlint or nodLight == null:
		_restore_sun_glint()
		return
	if _nodGlintLight == null:
		_nodGlintLight = nodLight
		_fltGlintSaved = nodLight.light_specular
		_fltGlint = -1.0
	if _intFrame % 6 == 0 or _fltGlint < 0.0:
		var fltHigh := maxf(vc3CamPos.y - (_get_rain_now().fltGroundHeight - vc3WorldOffset.y), 0.0)
		var vc3There := vc3CamPos + Vector3(_vc3SunDirCurrent.x, 0.0, _vc3SunDirCurrent.z) * (fltHigh / maxf(_vc3SunDirCurrent.y, 0.05))
		vc3There.y -= fltHigh
		_fltGlintTarget = get_sunlight(vc3There)
	_fltGlint = _fltGlintTarget if _fltGlint < 0.0 else move_toward(_fltGlint, _fltGlintTarget, fltDelta * 1.5)
	nodLight.light_specular = _fltGlintSaved * _fltGlint


func _exit_tree() -> void:
	if _intOwnCap > 0 and Engine.max_fps == _intOwnCap:
		Engine.max_fps = 0
	_intOwnCap = 0
	_restore_sun_glint()


func _restore_sun_glint() -> void:
	if _nodGlintLight != null and is_instance_valid(_nodGlintLight):
		_nodGlintLight.light_specular = _fltGlintSaved
	_nodGlintLight = null


## Wraps each axis into 0..fltPeriod (noise and tile patterns repeat there).
func _wrap_offset(vc3Offset: Vector3, fltPeriod: float) -> Vector3:
	return Vector3(fposmod(vc3Offset.x, fltPeriod), fposmod(vc3Offset.y, fltPeriod), fposmod(vc3Offset.z, fltPeriod))


# ---------------------------------------------------------------------------
# Storm front and fog lights
# ---------------------------------------------------------------------------

## The front that is drawn: the nearest visible WebCloudFront or WebCloudStorm, or null.
func get_front(vc3Near: Vector3) -> WebCloudFront:
	var nodBest: WebCloudFront = null
	var fltBest := INF
	for nodEach in get_tree().get_nodes_in_group(WebCloudFront.strGroup):
		var nodFront := nodEach as WebCloudFront
		if nodFront == null or not nodFront.bolReady or not nodFront.is_visible_in_tree() or nodFront.fltStrength <= 0.0:
			continue
		var fltDistance := nodFront.global_position.distance_squared_to(vc3Near)
		if fltDistance < fltBest:
			fltBest = fltDistance
			nodBest = nodFront
	return nodBest


## Where the front is and which shape it has: used by the march and the shadows.
func _set_front_uniforms(resMaterial: ShaderMaterial, nodFront: WebCloudFront) -> void:
	resMaterial.set_shader_parameter("bolFront", nodFront != null)
	if nodFront == null:
		return
	var resData := nodFront.resFrontData
	resMaterial.set_shader_parameter("texFrontA", resData.get_shape_texture())
	resMaterial.set_shader_parameter("texFrontB", (nodFront.resNextData if nodFront.resNextData != null else resData).get_shape_texture())
	resMaterial.set_shader_parameter("fltFrontMorph", nodFront.get_morph_blend())
	resMaterial.set_shader_parameter("bolFrontSolidMorph", nodFront is WebCloudStorm)
	resMaterial.set_shader_parameter("matFrontInv", Projection(nodFront.get_front_transform().affine_inverse()))
	var objBox := nodFront.get_draw_box()
	resMaterial.set_shader_parameter("vc3FrontBoxMin", objBox.position)
	resMaterial.set_shader_parameter("vc3FrontBoxSize", objBox.size)
	resMaterial.set_shader_parameter("vc3FrontBakeMin", resData.get_box_min())
	resMaterial.set_shader_parameter("vc3FrontBakeSize", resData.get_box_size())
	resMaterial.set_shader_parameter("fltFrontRepeat", nodFront.get_repeat())
	resMaterial.set_shader_parameter("vc4FrontBend", nodFront.get_bend())
	resMaterial.set_shader_parameter("fltFrontSdfRange", resData.fltSdfRange)
	resMaterial.set_shader_parameter("fltFrontStrength", nodFront.fltStrength)
	resMaterial.set_shader_parameter("vc2FrontRise", nodFront.get_rise())
	resMaterial.set_shader_parameter("fltFrontBase", resData.fltCumulusBase)


## Dust colour, billows and motion: only the march needs these.
func _set_front_look_uniforms(resMaterial: ShaderMaterial, nodFront: WebCloudFront) -> void:
	if nodFront != _nodLastFront:
		_nodLastFront = nodFront
		_vc3LastFrontPos = nodFront.global_position if nodFront != null else Vector3.ZERO
		print("[WebClouds] Storm front: %s" % (str(nodFront.get_path()) if nodFront != null else "none"))
	if nodFront == null:
		return
	resMaterial.set_shader_parameter("fltFrontSdfMargin", nodFront.resFrontData.get_sdf_margin())
	# A storm is cloud, so it takes the tint and haze of the clouds round it. A
	# dust wall keeps its own.
	var colFront := nodFront.colDust
	if nodFront is WebCloudStorm:
		colFront *= colDusty if intStyle == CloudStyle.DUSTY else colCloud
	resMaterial.set_shader_parameter("vc3FrontColor", Vector3(colFront.r, colFront.g, colFront.b))
	resMaterial.set_shader_parameter("fltFrontExtinction", _get_front_thickness(nodFront))
	resMaterial.set_shader_parameter("fltFrontErosion", nodFront.fltErosion)
	resMaterial.set_shader_parameter("fltFrontEdgeErosion", nodFront.fltEdgeErosion)
	resMaterial.set_shader_parameter("fltFrontScaleLow", nodFront.fltDetailScaleLow)
	resMaterial.set_shader_parameter("fltFrontScaleHigh", nodFront.fltDetailScaleHigh)
	resMaterial.set_shader_parameter("bolFrontStorm", nodFront is WebCloudStorm)
	resMaterial.set_shader_parameter("fltFrontShade", 1260.0 if nodFront is WebCloudStorm else 350.0)
	resMaterial.set_shader_parameter("vc3FrontStretch", vc3FrontStretch)
	resMaterial.set_shader_parameter("vc3FrontRollLow", nodFront.get_roll_offset(nodFront.fltDetailScaleLow, vc3FrontStretch, 1.0))
	resMaterial.set_shader_parameter("vc3FrontRollHigh", nodFront.get_roll_offset(nodFront.fltDetailScaleHigh, vc3FrontStretch, 1.6))
	resMaterial.set_shader_parameter("vc3FrontMotion", nodFront.global_position - _vc3LastFrontPos)
	_vc3LastFrontPos = nodFront.global_position


## How thick a dust wall or storm is, in the style being drawn.
func _get_front_thickness(nodFront: WebCloudFront) -> float:
	return nodFront.fltExtinction * (0.2 if intStyle == CloudStyle.DUSTY and nodFront is WebCloudStorm else 1.0)


## Sends the strongest WebCloudLight nodes near the camera to the march. A light
## that jumps in brightness, or has just gone, is flagged for one frame so the
## blending with last frame lets go of it there.
func _set_light_uniforms(resMaterial: ShaderMaterial, vc3CamPos: Vector3) -> void:
	var intLimit := mini(intMaxFogLightsWeb if OS.has_feature("web") else intMaxFogLights, intShaderLights)
	var dicFoundArray: Array[Dictionary] = []
	for nodEach in get_tree().get_nodes_in_group(WebCloudLight.strGroup):
		var nodLight := nodEach as WebCloudLight
		if nodLight == null:
			continue
		var vc3Color := nodLight.get_fog_color()
		var fltPower := maxf(vc3Color.x, maxf(vc3Color.y, vc3Color.z))
		var fltRange := nodLight.get_fog_range()
		if fltPower <= 0.0001 or fltRange <= 0.0:
			continue
		var fltDistance := maxf(nodLight.global_position.distance_to(vc3CamPos) - fltRange, fltRange)
		dicFoundArray.append({"intId": nodLight.get_instance_id(), "vc3Pos": nodLight.global_position, "fltRange": fltRange, "vc3Color": vc3Color, "fltPower": fltPower, "fltCore": maxf(nodLight.fltFogCoreSize, 1.0), "bolShadow": nodLight.bolFogShadows, "fltScore": fltPower * fltRange / fltDistance})
	if dicFoundArray.size() > intLimit:
		dicFoundArray.sort_custom(func(dicA: Dictionary, dicB: Dictionary) -> bool: return dicA["fltScore"] > dicB["fltScore"])
		dicFoundArray.resize(intLimit)

	var dicNow := {}
	for dicLight in dicFoundArray:
		dicNow[dicLight["intId"]] = dicLight
		var fltBefore: float = _dicLastLights[dicLight["intId"]]["fltPower"] if _dicLastLights.has(dicLight["intId"]) else 0.0
		var fltJump: float = absf(dicLight["fltPower"] - fltBefore) / maxf(dicLight["fltPower"], fltBefore)
		dicLight["fltChange"] = smoothstep(0.08, 0.3, fltJump)
	# Lights that went out since last frame: black for one frame, blending off.
	for intId: int in _dicLastLights:
		if not dicNow.has(intId) and dicFoundArray.size() < intShaderLights:
			var dicGone: Dictionary = _dicLastLights[intId].duplicate()
			dicGone["vc3Color"] = Vector3.ZERO
			dicGone["bolShadow"] = false
			dicGone["fltChange"] = 1.0
			dicFoundArray.append(dicGone)
	_dicLastLights = dicNow

	resMaterial.set_shader_parameter("intLightCount", dicFoundArray.size())
	if dicFoundArray.is_empty():
		return
	var vc4PosArray := PackedVector4Array()
	var vc4ColorArray := PackedVector4Array()
	var vc4FlagArray := PackedVector4Array()
	for dicLight in dicFoundArray:
		var vc3Pos: Vector3 = dicLight["vc3Pos"]
		var vc3Color: Vector3 = dicLight["vc3Color"]
		vc4PosArray.append(Vector4(vc3Pos.x, vc3Pos.y, vc3Pos.z, dicLight["fltRange"]))
		vc4ColorArray.append(Vector4(vc3Color.x, vc3Color.y, vc3Color.z, dicLight["fltCore"]))
		vc4FlagArray.append(Vector4(1.0 if dicLight["bolShadow"] else 0.0, dicLight["fltChange"], 0.0, 0.0))
	vc4PosArray.resize(intShaderLights)
	vc4ColorArray.resize(intShaderLights)
	vc4FlagArray.resize(intShaderLights)
	resMaterial.set_shader_parameter("vc4LightPosArray", vc4PosArray)
	resMaterial.set_shader_parameter("vc4LightColorArray", vc4ColorArray)
	resMaterial.set_shader_parameter("vc4LightFlagArray", vc4FlagArray)
	resMaterial.set_shader_parameter("fltLightReach", fltFogLightDimming)


# ---------------------------------------------------------------------------
# Floating origin
# ---------------------------------------------------------------------------

## Tell the clouds the scene was moved by -vc3Shift (everything that was at P
## is now at P - vc3Shift). Call this from your own floating-origin code right
## after moving the scene; the clouds and the frame-to-frame blending stay
## seamless. Not needed when bolAutoFloatingOrigin does the moving.
func shift_origin(vc3Shift: Vector3) -> void:
	vc3WorldOffset += vc3Shift
	# Last frame's matrices expect old coordinates: old = new + shift.
	_matPrevViewProj = _matPrevViewProj * Projection(Transform3D(Basis.IDENTITY, vc3Shift))
	_vc3PrevCamPos -= vc3Shift
	_vc3LastFrontPos -= vc3Shift
	for nodEach in get_tree().get_nodes_in_group(WebPusher.strGroup):
		(nodEach as WebPusher).shift_origin(vc3Shift)
	for dicLight: Dictionary in _dicLastLights.values():
		dicLight["vc3Pos"] -= vc3Shift
	if _nodRainMap != null:
		_nodRainMap.shift_origin(vc3Shift)
	print("[WebClouds] Origin shifted by %s, total offset %s" % [vc3Shift, vc3WorldOffset])
	origin_shifted.emit(vc3Shift)


func _auto_shift_origin(nodActiveCamera: Camera3D) -> void:
	var vc3Cam := nodActiveCamera.global_position
	if Vector2(vc3Cam.x, vc3Cam.z).length() < fltOriginShiftDistance:
		return
	var vc3Shift := Vector3(vc3Cam.x, 0.0, vc3Cam.z)
	var nodRoot := nodWorldRoot if nodWorldRoot != null else get_tree().current_scene
	if nodRoot == null:
		return
	var intMoved := 0
	for nodChild in nodRoot.get_children():
		if nodChild is Node3D:
			(nodChild as Node3D).global_position -= vc3Shift
			intMoved += 1
	print("[WebClouds] Auto floating origin: moved %d nodes" % intMoved)
	shift_origin(vc3Shift)


## Sun direction, brightness and sky colours from the sun light (or a default
## high sun). Both the sun's height and its light_energy count: a sun that is
## up but dimmed (a night scene, a moon) dims the clouds too.
func _apply_lighting(resMaterial: ShaderMaterial) -> void:
	var vc3SunDir := Vector3(0.4, 0.55, 0.3).normalized()
	var colSun := Color(1.0, 0.97, 0.92)
	var fltSunEnergy := fltFullDaylightEnergy
	var nodLight := get_sun_light()
	if nodLight != null:
		vc3SunDir = nodLight.global_transform.basis.z.normalized()
		colSun = nodLight.light_color
		fltSunEnergy = nodLight.light_energy if nodLight.is_visible_in_tree() else 0.0
	# 1 = full daylight; above 1 the sun gets brighter, colours stay at daylight.
	var fltLight := maxf(fltSunEnergy / maxf(fltFullDaylightEnergy, 0.0001), 0.0)
	var fltElevation := vc3SunDir.y
	# Warmer, dimmer sun near the horizon; fades out below it.
	var fltDay := smoothstep(-0.12, 0.1, fltElevation)
	# How "daytime" the scene looks: sun height and sun energy together.
	var fltDaylight := fltDay * minf(fltLight, 1.0)
	var colWarm := Color(1.0, 0.55, 0.3).lerp(Color(1.0, 0.96, 0.9), smoothstep(0.0, 0.45, fltElevation))
	var vc3Sun := Vector3(colSun.r * colWarm.r, colSun.g * colWarm.g, colSun.b * colWarm.b) * fltSunIntensity * fltDay * fltLight
	var colSkyTop := Color(0.36, 0.55, 0.95).lerp(Color(0.12, 0.16, 0.3), 1.0 - fltDaylight)
	var colHorizon := Color(0.72, 0.8, 0.92).lerp(Color(1.0, 0.62, 0.42), (1.0 - smoothstep(0.05, 0.35, fltElevation)) * fltDaylight)
	colHorizon = colHorizon.lerp(Color(0.1, 0.12, 0.2), 1.0 - fltDaylight)
	if resRain != null and bolCloudLayer:
		# Storms all round leave little blue to see.
		var fltGrey := resRain.fltSkyGrey * smoothstep(0.1, 1.0, resRain.fltCover) * resRain.fltStrength
		var colGrey := Color(0.5, 0.54, 0.6) * lerpf(fltNightAmbient, 1.0, fltDaylight)
		colSkyTop = colSkyTop.lerp(colGrey, fltGrey)
		colHorizon = colHorizon.lerp(colGrey.lightened(0.15 * fltDaylight), fltGrey * 0.6)
	var colAmbientBottom := colHorizon.lerp(Color(0.22, 0.24, 0.3), 0.6)
	# Ambient never drops to zero: fltNightAmbient is the moon/starlight floor.
	var fltAmbient := fltAmbientIntensity * lerpf(fltNightAmbient, 1.0, fltDaylight)
	_vc3SunDirCurrent = vc3SunDir
	_fltDaylight = fltDaylight
	resMaterial.set_shader_parameter("vc3SunDir", vc3SunDir)
	resMaterial.set_shader_parameter("vc3SunColor", vc3Sun)
	resMaterial.set_shader_parameter("vc3AmbientTop", Vector3(colSkyTop.r, colSkyTop.g, colSkyTop.b) * fltAmbient)
	resMaterial.set_shader_parameter("vc3AmbientBottom", Vector3(colAmbientBottom.r, colAmbientBottom.g, colAmbientBottom.b) * fltAmbient)
	# Far clouds fade toward this colour, so it must darken at night too.
	resMaterial.set_shader_parameter("vc3HorizonColor", Vector3(colHorizon.r, colHorizon.g, colHorizon.b) * lerpf(fltNightAmbient, 1.0, fltDaylight))
	if resSkyMaterial != null:
		resSkyMaterial.sky_top_color = colSkyTop
		resSkyMaterial.sky_horizon_color = colHorizon
		resSkyMaterial.ground_horizon_color = colHorizon
		resSkyMaterial.ground_bottom_color = colSkyTop.lerp(colHorizon, 0.5).darkened(0.35)


## The light that drives cloud lighting: nodSun if set, otherwise the first
## DirectionalLight3D found in the scene (cached; re-searched if it goes away).
func get_sun_light() -> DirectionalLight3D:
	if nodSun != null and is_instance_valid(nodSun):
		return nodSun
	if _nodFoundSun == null or not is_instance_valid(_nodFoundSun) or not _nodFoundSun.is_inside_tree():
		_nodFoundSun = null
		var nodRoot := get_tree().current_scene if get_tree().current_scene else get_tree().root
		var nodLightArray := nodRoot.find_children("*", "DirectionalLight3D", true, false)
		if nodLightArray.size() > 0:
			_nodFoundSun = nodLightArray[0] as DirectionalLight3D
			print("[WebClouds] Using %s as the sun (no sun assigned)" % _nodFoundSun.get_path())
	return _nodFoundSun


# ---------------------------------------------------------------------------
# Gameplay queries (CPU, base shape; cheap enough to call every frame).
# ---------------------------------------------------------------------------

## Signed distance in metres to the nearest cloud or storm front (negative
## inside). vc3WorldPos is a scene position; the floating-origin offset is
## added for you.
func get_cloud_distance(vc3WorldPos: Vector3) -> float:
	return _distance_at(vc3WorldPos, _get_pushers(vc3WorldPos), get_front(vc3WorldPos))


## Pushers near a point. Cheap, but ask once when sampling many points.
func _get_pushers(vc3WorldPos: Vector3) -> Array[WebPusher]:
	return WebPusher.collect(self, vc3WorldPos, false, 0.02)


func _distance_at(vc3WorldPos: Vector3, nodPusherArray: Array[WebPusher], nodFront: WebCloudFront) -> float:
	var fltDistance := 1.0e9
	var fltHole := -1.0e9
	if not nodPusherArray.is_empty():
		var vc4From := WebPusher.look_up(vc3WorldPos, nodPusherArray)
		vc3WorldPos = Vector3(vc4From.x, vc4From.y, vc4From.z)
		fltHole = vc4From.w
	if _resDrawn and bolCloudLayer:
		fltDistance = WebCloudPatches.sample(_resDrawn, vc3WorldPos + vc3WorldOffset).x if is_never_repeating() else _resDrawn.get_signed_distance(vc3WorldPos + vc3WorldOffset)
		var nodEdge := get_edge()
		if nodEdge != null:
			var fltBehind := nodEdge.get_behind(vc3WorldPos)
			# Shrunk clouds near the line are further off than their full shape.
			fltDistance = maxf(fltDistance + (1.0 - nodEdge.get_kept(fltBehind)) * 300.0, -fltBehind * 0.7)
	if nodFront != null:
		fltDistance = minf(fltDistance, nodFront.get_front_distance(vc3WorldPos))
	return maxf(fltDistance, fltHole)


## Rough density 0..1 of cloud or dust at a scene position.
func get_cloud_density(vc3WorldPos: Vector3) -> float:
	return _density_at(vc3WorldPos, _get_pushers(vc3WorldPos), get_front(vc3WorldPos))


## Like get_cloud_density(), but only cloud that is wet: no dust walls, and
## nothing in the DUSTY style.
func get_cloud_water(vc3WorldPos: Vector3) -> float:
	if intStyle == CloudStyle.DUSTY:
		return 0.0
	return _density_at(vc3WorldPos, _get_pushers(vc3WorldPos), get_storm())


## Density of the repeating clouds as left by an edge, like sample_shape().
func _cut_density(fltDensity: float, vc3ScenePos: Vector3, nodEdge: WebCloudEdge) -> float:
	if nodEdge == null or fltDensity <= 0.0:
		return fltDensity
	var fltKept := nodEdge.get_kept(nodEdge.get_behind(vc3ScenePos))
	return maxf(fltDensity - 1.0 + fltKept, 0.0) / maxf(fltKept, 0.4)


func _density_at(vc3WorldPos: Vector3, nodPusherArray: Array[WebPusher], nodFront: WebCloudFront) -> float:
	var fltDensity := 0.0
	if not nodPusherArray.is_empty():
		var vc4From := WebPusher.look_up(vc3WorldPos, nodPusherArray)
		if vc4From.w > 0.0:
			return 0.0
		vc3WorldPos = Vector3(vc4From.x, vc4From.y, vc4From.z)
	if _resDrawn and bolCloudLayer:
		fltDensity = WebCloudPatches.sample(_resDrawn, vc3WorldPos + vc3WorldOffset).y if is_never_repeating() else _resDrawn.get_density(vc3WorldPos + vc3WorldOffset)
		fltDensity = _cut_density(fltDensity, vc3WorldPos, get_edge())
	if nodFront != null:
		fltDensity = maxf(fltDensity, nodFront.get_front_density(vc3WorldPos))
	return fltDensity


## How much can be seen between two scene positions through cloud and dust:
## 1 = clear air, 0 = nothing. Uses the base shapes, so thin wisps are missed.
## WebSight.get_visibility() adds gas from WebGasField.
func get_visibility(vc3From: Vector3, vc3To: Vector3) -> float:
	var fltLength := vc3From.distance_to(vc3To)
	if fltLength < 0.01 or not bolReady:
		return 1.0
	var vc3Dir := (vc3To - vc3From) / fltLength
	var nodFront := get_front(vc3From.lerp(vc3To, 0.5))
	# Pushers near either end or anywhere between: judge them from the middle.
	var nodPusherArray := WebPusher.collect(self, vc3From.lerp(vc3To, 0.5), false, 0.0)
	var fltOptical := 0.0
	var fltThickness := fltExtinction * (0.2 if intStyle == CloudStyle.DUSTY else 1.0)
	var fltT := 0.0
	for intStep in 512:
		if fltT >= fltLength:
			break
		var vc3P := vc3From + vc3Dir * fltT
		var fltDistance := _distance_at(vc3P, nodPusherArray, nodFront)
		if fltDistance > 40.0:
			# Clear air: jump. Pushed cloud may be nearer than its distance says.
			fltT += maxf(fltDistance / (WebPusher.fltStretch if not nodPusherArray.is_empty() else 1.0) * 0.9, 20.0)
			continue
		var fltStep := minf(20.0, fltLength - fltT)
		var fltDensity := _density_at(vc3P + vc3Dir * fltStep * 0.5, nodPusherArray, null)
		fltOptical += fltDensity * fltThickness * fltStep
		if nodFront != null:
			fltOptical += _dust_density_at(vc3P + vc3Dir * fltStep * 0.5, nodPusherArray, nodFront) * _get_front_thickness(nodFront) * fltStep
		if fltOptical > 6.0:
			return 0.0
		fltT += fltStep
	return exp(-fltOptical)


func _dust_density_at(vc3WorldPos: Vector3, nodPusherArray: Array[WebPusher], nodFront: WebCloudFront) -> float:
	var vc4From := WebPusher.look_up(vc3WorldPos, nodPusherArray)
	return 0.0 if vc4From.w > 0.0 else nodFront.get_front_density(Vector3(vc4From.x, vc4From.y, vc4From.z))
