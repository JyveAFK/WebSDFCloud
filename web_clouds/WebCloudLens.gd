class_name WebCloudLens
extends CanvasLayer
## Water on the camera: drops from rain and fine beads from cloud, which bend the
## picture behind them, run down the glass, or stream outward when you fly fast.
## Add it to the scene and set nodClouds. Costs nothing while the glass is dry.
##
## Drops are small quads, so only the pixels under them are drawn twice. It sits
## on layer -1: above the 3D view, below any interface on layer 0 or up.

@export var nodClouds: WebCloudRenderer
## How much water reaches the glass, 0 = none.
@export_range(0.0, 2.0, 0.01) var fltAmount: float = 1.0
## Size of the drops, 1 = up to about 4% of the screen's shorter side.
@export_range(0.3, 3.0, 0.01) var fltDropSize: float = 1.0
## How strongly drops bend the picture.
@export_range(0.0, 2.0, 0.01) var fltBend: float = 1.0
## Most drops at once.
@export_range(20, 600, 1) var intMaxDrops: int = 300
## Under a roof or in a cabin: no new water, what is there dries.
@export var bolSheltered: bool = false

## Sizes and places are in shares of the screen's shorter side, from its middle.
const fltSmallest := 0.0011
const fltLargest := 0.034
## Camera speed (m/s) at which the wind pushes as hard as gravity pulls.
const fltWindSpeed := 90.0
## A faster move than this is a jump to another place.
const fltJumpSpeed := 4000.0
const intFloats := 16  # of one instance in the MultiMesh buffer

## Rain and cloud at the camera now, 0..1.
var fltRainHere: float = 0.0
var fltCloudHere: float = 0.0

var _vc2PlaceArray := PackedVector2Array()
var _vc2SpeedArray := PackedVector2Array()
var _fltSizeArray := PackedFloat32Array()
## How hard each drop must be pushed before it lets go of the glass.
var _fltGripArray := PackedFloat32Array()
var _fltSeedArray := PackedFloat32Array()
var _fltAgeArray := PackedFloat32Array()
## How far it runs before it leaves the next bead behind.
var _fltTrailArray := PackedFloat32Array()
var _intFrame: int = 0
var _fltRainDue: float = 0.0
var _fltMistDue: float = 0.0
var _vc3LastCamera := Vector3.INF
var _nodLastCamera: Camera3D
var _vc3Wind := Vector3.ZERO
var _resMulti := MultiMesh.new()
var _resMaterial := ShaderMaterial.new()
var _fltBuffer := PackedFloat32Array()
var _objRandom := RandomNumberGenerator.new()


func _init() -> void:
	layer = -1


func _ready() -> void:
	process_priority = 1001  # after the renderer
	var resQuad := QuadMesh.new()
	resQuad.size = Vector2.ONE
	_resMulti.transform_format = MultiMesh.TRANSFORM_2D
	_resMulti.use_custom_data = true
	_resMulti.use_colors = true
	_resMulti.mesh = resQuad
	_resMaterial.shader = preload("res://web_clouds/shaders/web_cloud_lens.gdshader")
	var nodDrops := MultiMeshInstance2D.new()
	nodDrops.name = "Drops"
	nodDrops.multimesh = _resMulti
	nodDrops.material = _resMaterial
	add_child(nodDrops)
	visible = false
	print("[WebClouds] Drops on the camera ready, at most %d" % intMaxDrops)


func get_drop_count() -> int:
	return _fltSizeArray.size()


## Wipes the glass.
func clear() -> void:
	for varArray: Variant in [_vc2PlaceArray, _vc2SpeedArray, _fltSizeArray, _fltGripArray, _fltSeedArray, _fltAgeArray, _fltTrailArray]:
		varArray.clear()
	visible = false


func _process(fltDelta: float) -> void:
	if nodClouds == null or not nodClouds.bolReady:
		return
	var nodCamera := nodClouds.get_render_camera()
	if nodCamera == null:
		return
	fltDelta = minf(fltDelta, 0.1)
	_follow_camera(nodCamera, fltDelta)
	_add_water(nodCamera, fltDelta)
	if _fltSizeArray.is_empty():
		visible = false
		return
	var vc2Screen := get_viewport().get_visible_rect().size
	var fltShort := minf(vc2Screen.x, vc2Screen.y)
	_move_drops(vc2Screen / fltShort * 0.5, fltDelta)
	_draw_drops(vc2Screen * 0.5, fltShort)


## The air rushing at the camera, in camera space, and the water in it.
func _follow_camera(nodCamera: Camera3D, fltDelta: float) -> void:
	# With the world offset, so that a shift of the origin is no movement.
	var vc3Here := nodCamera.global_position + nodClouds.vc3WorldOffset
	var vc3Air := Vector3.ZERO
	if nodCamera == _nodLastCamera and fltDelta > 0.0 and vc3Here.distance_to(_vc3LastCamera) < fltJumpSpeed * fltDelta:
		vc3Air = (_vc3LastCamera - vc3Here) / fltDelta * nodCamera.global_basis.orthonormalized()
	_vc3LastCamera = vc3Here
	_nodLastCamera = nodCamera
	_vc3Wind = _vc3Wind.lerp(vc3Air, 1.0 - exp(-fltDelta * 5.0))
	fltRainHere = nodClouds.get_rain(nodCamera.global_position) * nodClouds.fltOpacity
	fltCloudHere = nodClouds.get_cloud_water(nodCamera.global_position) * nodClouds.fltOpacity


func _add_water(nodCamera: Camera3D, fltDelta: float) -> void:
	if bolSheltered or fltAmount <= 0.0:
		return
	# Flying forward scoops water up; flying backward keeps the glass in the lee.
	var fltForward := clampf(_vc3Wind.z / fltWindSpeed, -1.0, 2.5)
	var fltCatch := maxf(1.0 + fltForward, 0.0)
	# Rain falls on glass that looks up, and misses glass that looks down.
	var fltUpward := clampf(0.55 - nodCamera.global_basis.z.y, 0.1, 1.5)
	var fltRain := smoothstep(0.1, 0.9, fltRainHere)
	_fltRainDue += fltDelta * fltAmount * fltRain * 30.0 * (fltUpward + maxf(fltForward, 0.0)) * minf(fltCatch, 1.0)
	_fltMistDue += fltDelta * fltAmount * smoothstep(0.02, 0.5, fltCloudHere) * 45.0 * minf(fltCatch, 2.0)
	var vc2Screen := get_viewport().get_visible_rect().size
	var vc2Half := vc2Screen / minf(vc2Screen.x, vc2Screen.y) * 0.5
	while _fltRainDue >= 1.0:
		_fltRainDue -= 1.0
		# Many small, few large.
		_add_drop(_random_place(vc2Half), lerpf(0.0035, 0.024, pow(_objRandom.randf(), 3.0)) * fltDropSize)
	while _fltMistDue >= 1.0:
		_fltMistDue -= 1.0
		_add_drop(_random_place(vc2Half), lerpf(0.0018, 0.0065, pow(_objRandom.randf(), 2.0)) * fltDropSize)


func _random_place(vc2Half: Vector2) -> Vector2:
	return Vector2(_objRandom.randf_range(-vc2Half.x, vc2Half.x), _objRandom.randf_range(-vc2Half.y, vc2Half.y))


func _add_drop(vc2Place: Vector2, fltSize: float) -> void:
	if _fltSizeArray.size() >= intMaxDrops:
		# Full: takes the place of the smallest of a few.
		var intSmall := _objRandom.randi_range(0, _fltSizeArray.size() - 1)
		for intTry in 6:
			var intOther := _objRandom.randi_range(0, _fltSizeArray.size() - 1)
			if _fltSizeArray[intOther] < _fltSizeArray[intSmall]:
				intSmall = intOther
		if _fltSizeArray[intSmall] > fltSize:
			return
		_remove_drop(intSmall)
	_vc2PlaceArray.append(vc2Place)
	_vc2SpeedArray.append(Vector2.ZERO)
	_fltSizeArray.append(fltSize)
	_fltGripArray.append(_objRandom.randf_range(0.8, 1.7))
	_fltSeedArray.append(_objRandom.randf())
	_fltAgeArray.append(0.0)
	_fltTrailArray.append(_objRandom.randf_range(0.02, 0.06))


func _remove_drop(intAt: int) -> void:
	var intLast := _fltSizeArray.size() - 1
	for varArray: Variant in [_vc2PlaceArray, _vc2SpeedArray, _fltSizeArray, _fltGripArray, _fltSeedArray, _fltAgeArray, _fltTrailArray]:
		varArray[intAt] = varArray[intLast]
		varArray.resize(intLast)


func _move_drops(vc2Half: Vector2, fltDelta: float) -> void:
	var fltWet := maxf(smoothstep(0.1, 0.5, fltRainHere), smoothstep(0.02, 0.4, fltCloudHere)) if not bolSheltered else 0.0
	var fltWind := _vc3Wind.length() / fltWindSpeed
	# In cloud beads grow; in dry air they shrink, faster in the wind.
	var fltGrowth := (lerpf(-0.0016 * (1.0 + minf(fltWind, 3.0)), 0.0005, fltWet)) * fltDelta
	var fltForward := maxf(_vc3Wind.z, 0.0) / fltWindSpeed
	var vc2Across := Vector2(_vc3Wind.x, -_vc3Wind.y) / fltWindSpeed
	_intFrame += 1
	var fltFollow := 1.0 - exp(-fltDelta * 7.0)
	var fltGiven := 0.0155 * fltDropSize
	for intDrop in range(_fltSizeArray.size() - 1, -1, -1):
		var fltSize := _fltSizeArray[intDrop] + fltGrowth
		var vc2Place := _vc2PlaceArray[intDrop]
		_fltAgeArray[intDrop] += fltDelta
		# Weight grows with the drop faster than its hold on the glass does; the wind
		# takes smaller ones too.
		var fltShare := fltSize / fltGiven
		var vc2Push := Vector2(0.0, fltShare * fltShare) + (vc2Place * 2.4 * fltForward + vc2Across) * sqrt(fltShare)
		var fltPush := vc2Push.length()
		var vc2Wanted := Vector2.ZERO
		if fltPush > _fltGripArray[intDrop]:
			# Water never runs evenly: it stops, starts and swerves.
			var fltTurn := _fltAgeArray[intDrop] * 5.0 + _fltSeedArray[intDrop] * 40.0
			var fltPace := minf((fltPush - _fltGripArray[intDrop]) * 0.35, 2.2) * (0.65 + 0.35 * sin(fltTurn * 0.7))
			vc2Wanted = (vc2Push / fltPush).rotated(sin(fltTurn) * 0.35) * fltPace
		var vc2Speed := _vc2SpeedArray[intDrop].lerp(vc2Wanted, fltFollow)
		var fltRan := vc2Speed.length() * fltDelta
		if fltRan > 0.0001:
			vc2Place += vc2Speed * fltDelta
			# It leaves water behind as it goes, and takes up what it meets.
			_fltTrailArray[intDrop] -= fltRan
			if _fltTrailArray[intDrop] <= 0.0 and fltSize > 0.0065 * fltDropSize:
				_fltTrailArray[intDrop] = _objRandom.randf_range(0.02, 0.07)
				var fltBead := fltSize * _objRandom.randf_range(0.2, 0.42)
				fltSize = pow(maxf(fltSize * fltSize * fltSize - fltBead * fltBead * fltBead * 2.0, 0.0), 1.0 / 3.0)
				if _fltSizeArray.size() < intMaxDrops:
					_add_drop(vc2Place - vc2Speed.normalized() * fltSize * 2.0, fltBead)
			# Looking for others is the slow part: each drop takes its turn.
			if (intDrop + _intFrame) % 5 == 0 and fltSize > fltGiven * 0.35:
				fltSize = _take_up(intDrop, vc2Place, fltSize)
		_vc2PlaceArray[intDrop] = vc2Place
		_vc2SpeedArray[intDrop] = vc2Speed
		_fltSizeArray[intDrop] = minf(fltSize, fltLargest * fltDropSize)
		if fltSize < fltSmallest * minf(fltDropSize, 1.0) or absf(vc2Place.x) > vc2Half.x + 0.05 or absf(vc2Place.y) > vc2Half.y + 0.05:
			_fltSizeArray[intDrop] = 0.0
	for intDrop in range(_fltSizeArray.size() - 1, -1, -1):
		if _fltSizeArray[intDrop] <= 0.0:
			_remove_drop(intDrop)
	# Resting drops that touch flow together too, a few looked at each frame.
	for intTry in mini(3, _fltSizeArray.size()):
		var intDrop := (_intFrame * 3 + intTry) % _fltSizeArray.size()
		if _fltSizeArray[intDrop] > 0.0:
			_fltSizeArray[intDrop] = minf(_take_up(intDrop, _vc2PlaceArray[intDrop], _fltSizeArray[intDrop]), fltLargest * fltDropSize)


## Smaller drops in the way of a running one become part of it.
func _take_up(intDrop: int, vc2Place: Vector2, fltSize: float) -> float:
	for intOther in _fltSizeArray.size():
		var fltOther := _fltSizeArray[intOther]
		if intOther == intDrop or fltOther <= 0.0 or fltOther > fltSize or _fltAgeArray[intOther] < 0.15:
			continue
		var fltReach := fltSize * 1.1 + fltOther * 0.6
		if vc2Place.distance_squared_to(_vc2PlaceArray[intOther]) < fltReach * fltReach:
			fltSize = pow(fltSize * fltSize * fltSize + fltOther * fltOther * fltOther, 1.0 / 3.0)
			_fltSizeArray[intOther] = 0.0
	return fltSize


func _draw_drops(vc2Middle: Vector2, fltShort: float) -> void:
	var intCount := _fltSizeArray.size()
	visible = intCount > 0
	if intCount == 0:
		return
	if _resMulti.instance_count != intMaxDrops:
		_resMulti.instance_count = intMaxDrops
		_fltBuffer.resize(intMaxDrops * intFloats)
	intCount = mini(intCount, intMaxDrops)
	_resMulti.visible_instance_count = intCount
	for intDrop in intCount:
		var vc2Speed := _vc2SpeedArray[intDrop]
		var fltStretch := 1.0 + minf(vc2Speed.length() * 2.6, 4.0)
		# A drop that has just landed spreads for a moment.
		var fltFresh := clampf(_fltAgeArray[intDrop] * 9.0, 0.0, 1.0)
		var fltRadius := maxf(_fltSizeArray[intDrop] * fltShort, 0.8) * lerpf(1.35, 1.0, fltFresh)
		var fltWide := fltRadius * fltStretch * 2.3
		var vc2Place := vc2Middle + _vc2PlaceArray[intDrop] * fltShort
		var intAt := intDrop * intFloats
		_fltBuffer[intAt] = fltWide
		_fltBuffer[intAt + 1] = 0.0
		_fltBuffer[intAt + 3] = vc2Place.x
		_fltBuffer[intAt + 4] = 0.0
		_fltBuffer[intAt + 5] = fltWide
		_fltBuffer[intAt + 7] = vc2Place.y
		# Colour: radius in pixels, how solid. Custom: seed, stretch, which way it runs.
		_fltBuffer[intAt + 8] = fltRadius
		_fltBuffer[intAt + 9] = fltFresh
		_fltBuffer[intAt + 12] = _fltSeedArray[intDrop]
		_fltBuffer[intAt + 13] = fltStretch
		var vc2Way := vc2Speed.normalized() if vc2Speed.length_squared() > 1e-8 else Vector2.DOWN
		_fltBuffer[intAt + 14] = vc2Way.x
		_fltBuffer[intAt + 15] = vc2Way.y
	_resMulti.buffer = _fltBuffer
	_resMaterial.set_shader_parameter("fltBend", fltBend)
