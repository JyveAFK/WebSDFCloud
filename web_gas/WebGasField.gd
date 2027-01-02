class_name WebGasField
extends Node3D
## Cel-shaded gas (tear gas, smoke) that spreads through a box of the scene and
## creeps around its geometry.
##
## Place it at the ground in the middle of the area. At start-up it notes which
## cells of the box are solid (anything with a collision shape). release() then
## fills outward from a point, always along the shortest way around walls, so
## gas turns corners, goes through doors and reaches further in tight streets.
##
## Up to 8 releases are live at once and merge into one cloud. Moving the node
## or the walls afterwards needs rescan(). Rotation and scale are ignored.
##
## WebGasCanister calls release() for you when it lands.

## Emitted while solid cells are being found, 0..1.
signal scan_progress(fltProgress: float)
## Emitted when the field can release gas.
signal field_ready
## Emitted when a release has cleared completely.
signal release_ended(intRelease: int)

enum GasType { TEAR_GAS, SMOKE, STEAM, SAND, CUSTOM }
enum GasStyle { ANIME, FLUFFY, DUSTY }

## Lit, middle, shade and ink colour of each type except CUSTOM.
const dicColorArray := {
	GasType.TEAR_GAS: [Color(0.80, 0.55, 0.45), Color(0.63, 0.39, 0.33), Color(0.46, 0.27, 0.23), Color(0.24, 0.12, 0.10)],
	GasType.SMOKE: [Color(0.42, 0.42, 0.45), Color(0.28, 0.28, 0.32), Color(0.17, 0.17, 0.21), Color(0.06, 0.06, 0.09)],
	GasType.STEAM: [Color(0.96, 0.97, 1.0), Color(0.72, 0.78, 0.90), Color(0.50, 0.58, 0.75), Color(0.18, 0.22, 0.36)],
	GasType.SAND: [Color(0.86, 0.68, 0.42), Color(0.69, 0.50, 0.29), Color(0.50, 0.34, 0.20), Color(0.26, 0.16, 0.09)],
}

const strGroup := "web_gas_fields"
const intMaxReleases := 8
const fltFar := 1000.0

## Size of the box in metres; the node is at the centre of its floor.
@export var vc3Size: Vector3 = Vector3(72.0, 18.0, 72.0)
## Size of a cell in metres. Walls should be at least half this thick. Halving it
## makes the scan and each release about 8 times more work.
@export_range(0.25, 3.0, 0.05) var fltCellSize: float = 0.75
## Physics layers that block gas.
@export_flags_3d_physics var intCollisionMask: int = 1

@export_group("Spread")
## How much harder it is for gas to go up than sideways (1 = same).
@export_range(1.0, 4.0, 0.1) var fltRiseCost: float = 1.5
## Seconds to reach about two thirds of the full volume.
@export var fltSpreadSeconds: float = 4.5
## Seconds a release takes to break up and vanish at the end.
@export var fltClearSeconds: float = 7.0

@export_group("Look")
## What the gas is: sets its colours. CUSTOM uses the four colours below.
@export var intType: GasType = GasType.TEAR_GAS
## How it is drawn. ANIME = flat tones and ink lines, FLUFFY = smooth round
## puffs with soft edges, DUSTY = hazy, low contrast, no clear edge.
@export var intStyle: GasStyle = GasStyle.ANIME
@export var colLit: Color = Color(0.80, 0.55, 0.45)
@export var colMid: Color = Color(0.63, 0.39, 0.33)
@export var colShade: Color = Color(0.46, 0.27, 0.23)
@export var colLine: Color = Color(0.24, 0.12, 0.10)
## Width of the ink lines in pixels.
@export_range(0.0, 5.0, 0.1) var fltLineWidth: float = 1.6
## Metres across a big puff on a freshly spreading cloud.
@export var fltPuffSize: float = 2.4
## How far puffs stand out, in metres.
@export var fltPuffHeight: float = 1.4
## How fast the puffs roll upward, metres per second.
@export var fltRollSpeed: float = 0.35
## How far you can see inside the gas, in metres.
@export var fltVisibility: float = 2.5
## Darkness of the gas's shadow on the scene, 0..1.
@export_range(0.0, 1.0) var fltShadow: float = 0.45
## Sun: its direction and energy light the gas. Empty = first DirectionalLight3D.
@export var nodSun: DirectionalLight3D
## Brightness of the gas with no sun at all.
@export_range(0.0, 1.0) var fltNightBrightness: float = 0.35

@export_group("Quality")
## Most steps a ray may take. Lower is faster, with rougher edges far away.
@export_range(24, 160) var intMaxSteps: int = 96
## Milliseconds per frame spent on finding solid cells, and on spreading when
## that cannot run in the background (web builds without threads).
@export var fltBudgetMsec: float = 3.0
## Work out how gas spreads on a background thread, where there are threads.
@export var bolUseThread: bool = true

@export_group("Files")
@export var resNoise: WebGasNoise = preload("res://web_gas/baked/web_gas_noise.res")

var bolReady: bool = false
## Cells along each axis.
var vc3iCells: Vector3i

var _intSolidArray := PackedByteArray()
var _objReleaseArray: Array[Release] = []
var _resTextureArray: Array[ImageTexture3D] = []
var _intBytesArray: Array[PackedByteArray] = []
var _nodMesh: MeshInstance3D
var _resMaterial: ShaderMaterial
var _fltTime: float = 0.0
var _intNextId: int = 1
var _intScanId: int = 0
## Ships, vehicles and blasts moving the gas this frame.
var _nodPusherArray: Array[WebPusher] = []
## Neighbour steps: cell offset, the same as an index step, and cost in metres.
var _vc3iStepArray: Array[Vector3i] = []
var _intStepArray := PackedInt32Array()
var _fltStepArray := PackedFloat32Array()
## 1 = open air with 26 open neighbours: no checks needed there.
var _intFreeArray := PackedByteArray()
## Per channel, the cells its last release wrote, to be wiped for the next one.
var _intTouchedArray: Array[PackedInt32Array] = []
## The release being worked out. One at a time: it owns the texture bytes.
var _objJob: Release
var _intTask: int = -1
var _bolWarming: bool = false


## One puff of gas being released into one texture channel.
class Release:
	var intId: int = 0
	var intChannel: int = 0
	var vc3Source: Vector3          # field space
	var fltAge: float = 0.0
	var fltHoldSeconds: float = 20.0
	var intWantedCells: int = 0
	## Travel distance of every cell, fltFar if not reached.
	var fltReachArray := PackedFloat32Array()
	## Travel distances in the order cells were reached: how far N cells of gas go.
	var fltOrderArray := PackedFloat32Array()
	## The same as a smooth curve: share of the way in time -> metres of spread.
	var fltCurveArray := PackedFloat32Array()
	## Cells reached, in order.
	var intReachedArray := PackedInt32Array()
	## Cells waiting, in buckets of rising distance.
	var intBucketArray: Array[PackedInt32Array] = []
	var intBucket: int = 0
	var intInBucket: int = 0
	## How far the work is: WIPE .. DONE, and the place within that stage.
	var intStage: int = 0
	var intPlace: int = 0
	var intSolidArray := PackedInt32Array()
	var resSliceArray: Array[Image] = []
	var intWorkUsec: int = 0
	## Ended before it was worked out.
	var bolCancel: bool = false
	## Worked out, uploaded and visible.
	var bolSpreadDone: bool = false
	var fltSpread: float = 0.0
	var fltBroken: float = 0.0
	var vc3iLow: Vector3i
	var vc3iHigh: Vector3i


enum Stage { WIPE, SPREAD, EDGES, WALLS, WALLS_DEEP, SLICES, DONE }


func _ready() -> void:
	add_to_group(strGroup)
	add_to_group(WebSight.strGroup)
	_build_steps()
	_build_mesh()
	rescan()


func _exit_tree() -> void:
	_stop_job()


func _build_steps() -> void:
	for intZ in range(-1, 2):
		for intY in range(-1, 2):
			for intX in range(-1, 2):
				if intX == 0 and intY == 0 and intZ == 0:
					continue
				# Up is harder; down is easy, gas pours.
				var fltY := intY * (fltRiseCost if intY > 0 else 0.8)
				_vc3iStepArray.append(Vector3i(intX, intY, intZ))
				_fltStepArray.append(Vector3(intX, fltY, intZ).length() * fltCellSize)


func _build_mesh() -> void:
	_resMaterial = ShaderMaterial.new()
	_resMaterial.shader = preload("res://web_gas/shaders/web_gas.gdshader")
	# After the clouds, which would otherwise draw over gas in front of the sky.
	_resMaterial.render_priority = Material.RENDER_PRIORITY_MAX
	_nodMesh = MeshInstance3D.new()
	_nodMesh.name = "Gas"
	_nodMesh.mesh = BoxMesh.new()
	_nodMesh.material_override = _resMaterial
	_nodMesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_nodMesh.top_level = true
	_nodMesh.visible = false
	add_child(_nodMesh)


## Lowest corner of the box in the scene.
func get_origin() -> Vector3:
	return global_position - Vector3(vc3Size.x * 0.5, 0.0, vc3Size.z * 0.5)


# ---------------------------------------------------------------------------
# Solid cells
# ---------------------------------------------------------------------------

## Look for solid cells again, after walls or this node have moved. Gas that is
## already out is removed. Spread over frames; bolReady is false meanwhile.
func rescan() -> void:
	bolReady = false
	_intScanId += 1
	var intScan := _intScanId
	clear_all()
	_stop_job()
	vc3iCells = Vector3i((vc3Size / fltCellSize).ceil())
	_intSolidArray = PackedByteArray()
	_intSolidArray.resize(vc3iCells.x * vc3iCells.y * vc3iCells.z)
	print("[WebGas] Finding solid cells: %dx%dx%d" % [vc3iCells.x, vc3iCells.y, vc3iCells.z])
	# Collision shapes added this frame only exist after a physics step.
	for intFrame in 2:
		await get_tree().physics_frame
	var intStart := Time.get_ticks_msec()
	# Big blocks first: open air is dismissed eight cells at a time per axis.
	const intBlock := 8
	var intBlocksDone := 0
	var vc3iBlocks := Vector3i((Vector3(vc3iCells) / intBlock).ceil())
	var intBlockCount := vc3iBlocks.x * vc3iBlocks.y * vc3iBlocks.z
	var intFrameStart := Time.get_ticks_usec()
	for intBz in vc3iBlocks.z:
		for intBy in vc3iBlocks.y:
			for intBx in vc3iBlocks.x:
				_scan_box(Vector3i(intBx, intBy, intBz) * intBlock, intBlock)
				intBlocksDone += 1
				if Time.get_ticks_usec() - intFrameStart > maxf(fltBudgetMsec, 6.0) * 1000.0:
					scan_progress.emit(float(intBlocksDone) / intBlockCount)
					# Physics may only be asked during the physics step.
					await get_tree().physics_frame
					if intScan != _intScanId:
						return
					intFrameStart = Time.get_ticks_usec()
	_find_free_cells()
	_make_textures()
	await _warm_up()
	if intScan != _intScanId:
		return
	bolReady = true
	print("[WebGas] Field ready: %.1f%% solid, %d ms" % [100.0 * _intSolidArray.count(1) / _intSolidArray.size(), Time.get_ticks_msec() - intStart])
	scan_progress.emit(1.0)
	field_ready.emit()


func _scan_box(vc3iLow: Vector3i, intSize: int) -> void:
	if vc3iLow.x >= vc3iCells.x or vc3iLow.y >= vc3iCells.y or vc3iLow.z >= vc3iCells.z:
		return
	var resBox := BoxShape3D.new()
	# A hair smaller, so a wall that only touches the cell does not fill it.
	resBox.size = Vector3.ONE * (intSize * fltCellSize - 0.04)
	if intSize == 1:
		# Only what fills the middle of a cell counts, so kerbs do not block gas.
		resBox.size = Vector3.ONE * fltCellSize * 0.5
	var objQuery := PhysicsShapeQueryParameters3D.new()
	objQuery.shape = resBox
	objQuery.collision_mask = intCollisionMask
	objQuery.transform.origin = get_origin() + (Vector3(vc3iLow) + Vector3.ONE * intSize * 0.5) * fltCellSize
	var dicHitArray := get_world_3d().direct_space_state.intersect_shape(objQuery, 8)
	var bolSolid := false
	for dicHit in dicHitArray:
		# Thrown canisters and other loose things are not walls.
		if not dicHit["collider"] is RigidBody3D:
			bolSolid = true
			break
	if not bolSolid:
		return
	if intSize == 1:
		_intSolidArray[(vc3iLow.z * vc3iCells.y + vc3iLow.y) * vc3iCells.x + vc3iLow.x] = 1
		return
	var intHalf := intSize >> 1
	for intCorner in 8:
		_scan_box(vc3iLow + Vector3i(intCorner & 1, (intCorner >> 1) & 1, intCorner >> 2) * intHalf, intHalf)


## Mark the open cells that need no checks: no wall and no edge beside them.
func _find_free_cells() -> void:
	_intStepArray.clear()
	for vc3iStep in _vc3iStepArray:
		_intStepArray.append((vc3iStep.z * vc3iCells.y + vc3iStep.y) * vc3iCells.x + vc3iStep.x)
	_intFreeArray.resize(_intSolidArray.size())
	_intFreeArray.fill(0)
	for intZ in range(1, vc3iCells.z - 1):
		for intY in range(1, vc3iCells.y - 1):
			var intRow := (intZ * vc3iCells.y + intY) * vc3iCells.x
			for intX in range(intRow + 1, intRow + vc3iCells.x - 1):
				_intFreeArray[intX] = 1
	var intSolid := _intSolidArray.find(1)
	while intSolid >= 0:
		for intStep in _intStepArray:
			var intNext := intSolid + intStep
			if intNext >= 0 and intNext < _intFreeArray.size():
				_intFreeArray[intNext] = 0
		_intFreeArray[intSolid] = 0
		intSolid = _intSolidArray.find(1, intSolid + 1)


## Draw one speck of gas and of canister trail in front of the camera, so their
## shaders are compiled now and not when the first canister goes off.
func _warm_up() -> void:
	var nodCamera := get_viewport().get_camera_3d()
	if nodCamera == null or not is_visible_in_tree():
		return
	var vc3Spot := nodCamera.global_position - nodCamera.global_transform.basis.z * maxf(nodCamera.near * 2.0, 0.5)
	var nodCanister := WebGasCanister.make_speck(self, vc3Spot)
	_update_shader()
	_bolWarming = true
	(_nodMesh.mesh as BoxMesh).size = Vector3.ONE * 0.002
	_nodMesh.global_position = vc3Spot
	_nodMesh.visible = true
	_resMaterial.set_shader_parameter("intReleaseCount", 0)
	for intFrame in 3:
		await get_tree().process_frame
	_bolWarming = false
	_nodMesh.visible = false
	nodCanister.queue_free()
	print("[WebGas] Shaders warmed up")


func _make_textures() -> void:
	_resTextureArray.clear()
	_intBytesArray.clear()
	_intTouchedArray.clear()
	_intTouchedArray.resize(intMaxReleases)
	for intTexture in 2:
		var intByteArray := PackedByteArray()
		intByteArray.resize(_intSolidArray.size() * 8)
		# One value, then doubled until the array is full.
		intByteArray.encode_half(0, fltFar)
		intByteArray = intByteArray.slice(0, 2)
		while intByteArray.size() < _intSolidArray.size() * 8:
			intByteArray.append_array(intByteArray)
		intByteArray.resize(_intSolidArray.size() * 8)
		_intBytesArray.append(intByteArray)
		var resTexture := ImageTexture3D.new()
		resTexture.create(Image.FORMAT_RGBAH, vc3iCells.x, vc3iCells.y, vc3iCells.z, false, _get_slices(intTexture))
		_resTextureArray.append(resTexture)
	_resMaterial.set_shader_parameter("texReachA", _resTextureArray[0])
	_resMaterial.set_shader_parameter("texReachB", _resTextureArray[1])
	_resMaterial.set_shader_parameter("texPuffs", resNoise.get_texture())


func _get_slices(intTexture: int) -> Array[Image]:
	var resImageArray: Array[Image] = []
	var intSlice := vc3iCells.x * vc3iCells.y * 8
	for intZ in vc3iCells.z:
		resImageArray.append(Image.create_from_data(vc3iCells.x, vc3iCells.y, false, Image.FORMAT_RGBAH, _intBytesArray[intTexture].slice(intZ * intSlice, (intZ + 1) * intSlice)))
	return resImageArray


# ---------------------------------------------------------------------------
# Releasing gas
# ---------------------------------------------------------------------------

## Release gas at a scene position. fltVolume is in cubic metres (a canister:
## about 800 to 2000), fltHoldSeconds how long it stays before clearing. Returns
## an id, or 0 if the field is not ready or the point is outside it. If all 8
## channels are busy the oldest release makes room.
func release(vc3ScenePos: Vector3, fltVolume: float = 1200.0, fltHoldSeconds: float = 20.0) -> int:
	if not bolReady:
		return 0
	var vc3Local := vc3ScenePos - get_origin()
	var vc3iCell := _find_open_cell(Vector3i((vc3Local / fltCellSize).floor()))
	if vc3iCell.x < 0:
		return 0
	if _objReleaseArray.size() >= intMaxReleases:
		_end_release(_objReleaseArray[0])
	var objRelease := Release.new()
	objRelease.intId = _intNextId
	_intNextId += 1
	while _objReleaseArray.any(func(objOther: Release) -> bool: return objOther.intChannel == objRelease.intChannel):
		objRelease.intChannel += 1
	objRelease.vc3Source = (Vector3(vc3iCell) + Vector3.ONE * 0.5) * fltCellSize
	objRelease.fltHoldSeconds = fltHoldSeconds
	# The puffs stand proud of the front and make up the rest.
	objRelease.intWantedCells = maxi(int(fltVolume * 0.75 / pow(fltCellSize, 3.0)), 8)
	objRelease.fltReachArray.resize(_intSolidArray.size())
	objRelease.fltReachArray.fill(fltFar)
	var intIndex := _get_index(vc3iCell)
	objRelease.fltReachArray[intIndex] = 0.0
	objRelease.intBucketArray.append(PackedInt32Array([intIndex]))
	objRelease.vc3iLow = vc3iCell
	objRelease.vc3iHigh = vc3iCell
	_objReleaseArray.append(objRelease)
	print("[WebGas] Release %d: %.0f m3 at %s" % [objRelease.intId, fltVolume, vc3ScenePos])
	return objRelease.intId


## Start clearing a release now.
func stop_release(intRelease: int) -> void:
	for objRelease in _objReleaseArray:
		if objRelease.intId == intRelease:
			objRelease.fltHoldSeconds = minf(objRelease.fltHoldSeconds, objRelease.fltAge)


## Remove all gas at once.
func clear_all() -> void:
	for objRelease: Release in _objReleaseArray.duplicate():
		_end_release(objRelease)


func get_release_count() -> int:
	return _objReleaseArray.size()


func _end_release(objRelease: Release) -> void:
	_objReleaseArray.erase(objRelease)
	objRelease.bolCancel = true
	release_ended.emit(objRelease.intId)


func _get_index(vc3iCell: Vector3i) -> int:
	return (vc3iCell.z * vc3iCells.y + vc3iCell.y) * vc3iCells.x + vc3iCell.x


func _is_inside(vc3iCell: Vector3i) -> bool:
	return vc3iCell.x >= 0 and vc3iCell.y >= 0 and vc3iCell.z >= 0 and vc3iCell.x < vc3iCells.x and vc3iCell.y < vc3iCells.y and vc3iCell.z < vc3iCells.z


## A canister lies in the cell of the floor it rests on, so look around for air.
func _find_open_cell(vc3iCell: Vector3i) -> Vector3i:
	for vc3iOffset: Vector3i in [Vector3i.ZERO, Vector3i.UP, Vector3i.UP * 2, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK, Vector3i(1, 1, 0), Vector3i(-1, 1, 0), Vector3i(0, 1, 1), Vector3i(0, 1, -1)]:
		var vc3iTry := vc3iCell + vc3iOffset
		if _is_inside(vc3iTry) and _intSolidArray[_get_index(vc3iTry)] == 0:
			return vc3iTry
	return Vector3i(-1, -1, -1)


# ---------------------------------------------------------------------------
# Working out a release: on a background thread, or a slice every frame
# ---------------------------------------------------------------------------

## Do some of the work, until intDeadlineUsec. Returns true once all is done.
## Touches nothing but the release and the texture bytes, so it can run on a
## thread; _objJob makes sure there is only one at a time.
func _work(objRelease: Release, intDeadlineUsec: int) -> bool:
	var intStart := Time.get_ticks_usec()
	while objRelease.intStage != Stage.DONE and Time.get_ticks_usec() < intDeadlineUsec:
		if objRelease.bolCancel and objRelease.intStage != Stage.DONE:
			# Remember what was written, so the next one wipes it.
			_intTouchedArray[objRelease.intChannel].append_array(objRelease.intReachedArray)
			_intTouchedArray[objRelease.intChannel].append_array(objRelease.intSolidArray)
			objRelease.intStage = Stage.DONE
			break
		var bolStageDone := false
		match objRelease.intStage:
			Stage.WIPE:
				bolStageDone = _wipe_channel(objRelease)
			Stage.SPREAD:
				bolStageDone = _spread(objRelease, intDeadlineUsec)
			Stage.EDGES:
				bolStageDone = _find_walls(objRelease)
			Stage.WALLS:
				bolStageDone = _fill_walls(objRelease)
			Stage.WALLS_DEEP:
				bolStageDone = _fill_walls_deeper(objRelease)
			Stage.SLICES:
				bolStageDone = _cut_slices(objRelease)
		if bolStageDone:
			objRelease.intStage += 1
			objRelease.intPlace = 0
	objRelease.intWorkUsec += Time.get_ticks_usec() - intStart
	return objRelease.intStage == Stage.DONE


## Wait for the thread, if it is busy, and drop what it was doing.
func _stop_job() -> void:
	if _objJob != null:
		_objJob.bolCancel = true
	if _intTask >= 0:
		WorkerThreadPool.wait_for_task_completion(_intTask)
		_intTask = -1
	_objJob = null


func _can_use_thread() -> bool:
	return bolUseThread and not OS.has_feature("nothreads") and not (OS.has_feature("web") and not OS.has_feature("threads"))


## Cells handled between two looks at the clock.
const intChunk := 256


func _wipe_channel(objRelease: Release) -> bool:
	var intTexture := objRelease.intChannel >> 2
	var intOffset := (objRelease.intChannel % 4) * 2
	var intByteArray := _intBytesArray[intTexture]
	_intBytesArray[intTexture] = PackedByteArray()  # no copy while it is edited
	var intCellArray := _intTouchedArray[objRelease.intChannel]
	var intEnd := mini(objRelease.intPlace + intChunk * 8, intCellArray.size())
	for intPlace in range(objRelease.intPlace, intEnd):
		intByteArray.encode_half(intCellArray[intPlace] * 8 + intOffset, fltFar)
	_intBytesArray[intTexture] = intByteArray
	objRelease.intPlace = intEnd
	if intEnd < intCellArray.size():
		return false
	_intTouchedArray[objRelease.intChannel] = PackedInt32Array()
	return true


## Work outward from the source, nearest cells first (Dijkstra with buckets one
## third of a cell wide), until the wanted volume and a margin are reached.
func _spread(objRelease: Release, intDeadlineUsec: int) -> bool:
	var fltBucketSize := fltCellSize / 3.0
	var fltReachArray := objRelease.fltReachArray
	objRelease.fltReachArray = PackedFloat32Array()  # no copy while it is edited
	var intTexture := objRelease.intChannel >> 2
	var intOffset := (objRelease.intChannel % 4) * 2
	var intByteArray := _intBytesArray[intTexture]
	_intBytesArray[intTexture] = PackedByteArray()
	# Puffs stand proud of the front, so distances are needed well beyond it.
	var fltMargin := fltPuffHeight * 3.0 + fltCellSize * 2.0
	var intCx := vc3iCells.x
	var intCy := vc3iCells.y
	var intCxy := intCx * intCy
	var bolDone := false
	var bolPause := false
	while objRelease.intBucket < objRelease.intBucketArray.size() and not bolPause:
		var intCellArray := objRelease.intBucketArray[objRelease.intBucket]
		var intEnd := intCellArray.size()
		while objRelease.intInBucket < intEnd:
			if objRelease.intInBucket % 64 == 63 and (Time.get_ticks_usec() > intDeadlineUsec or objRelease.bolCancel):
				bolPause = true  # after this cell, so there is always some progress
			var intIndex := intCellArray[objRelease.intInBucket]
			objRelease.intInBucket += 1
			var fltHere := fltReachArray[intIndex]
			# Not if it was reached by a shorter way since, or is done already.
			if int(fltHere / fltBucketSize) == objRelease.intBucket and intByteArray.decode_half(intIndex * 8 + intOffset) >= fltFar - 1.0:
				objRelease.fltOrderArray.append(fltHere)
				objRelease.intReachedArray.append(intIndex)
				intByteArray.encode_half(intIndex * 8 + intOffset, fltHere)
				if _intFreeArray[intIndex] == 1:
					# Open air all round, which is most of it: no checks.
					for intStep in 26:
						var intNext := intIndex + _intStepArray[intStep]
						var fltNext := fltHere + _fltStepArray[intStep]
						if fltNext < fltReachArray[intNext]:
							fltReachArray[intNext] = fltNext
							var intBucket := int(fltNext / fltBucketSize)
							while objRelease.intBucketArray.size() <= intBucket:
								objRelease.intBucketArray.append(PackedInt32Array())
							objRelease.intBucketArray[intBucket].append(intNext)
				else:
					@warning_ignore("integer_division")
					var vc3iHere := Vector3i(intIndex % intCx, (intIndex / intCx) % intCy, intIndex / intCxy)
					for intStep in 26:
						var vc3iStep := _vc3iStepArray[intStep]
						if not _is_inside(vc3iHere + vc3iStep):
							continue
						var intNext := intIndex + _intStepArray[intStep]
						var fltNext := fltHere + _fltStepArray[intStep]
						if fltNext >= fltReachArray[intNext] or _intSolidArray[intNext] == 1:
							continue
						# No squeezing diagonally between two solid cells.
						if vc3iStep.x != 0 and _intSolidArray[intIndex + vc3iStep.x] == 1:
							continue
						if vc3iStep.y != 0 and _intSolidArray[intIndex + vc3iStep.y * intCx] == 1:
							continue
						if vc3iStep.z != 0 and _intSolidArray[intIndex + vc3iStep.z * intCxy] == 1:
							continue
						fltReachArray[intNext] = fltNext
						var intBucket := int(fltNext / fltBucketSize)
						while objRelease.intBucketArray.size() <= intBucket:
							objRelease.intBucketArray.append(PackedInt32Array())
						objRelease.intBucketArray[intBucket].append(intNext)
			if bolPause:
				break
		if objRelease.intInBucket < intEnd:
			break
		objRelease.intInBucket = 0
		objRelease.intBucket += 1
		if objRelease.fltOrderArray.size() >= objRelease.intWantedCells and objRelease.intBucket * fltBucketSize > objRelease.fltOrderArray[objRelease.intWantedCells - 1] + fltMargin:
			bolDone = true
			break
	if objRelease.intBucket >= objRelease.intBucketArray.size():
		bolDone = true  # everywhere it can get to
	objRelease.fltReachArray = fltReachArray
	_intBytesArray[intTexture] = intByteArray
	if bolDone:
		_make_curve(objRelease)
		objRelease.intBucketArray.clear()
	return bolDone


## Distances rise in steps from ring of cells to ring of cells. Read directly,
## the gas would stand still and jump; this makes one smooth curve of them.
func _make_curve(objRelease: Release) -> void:
	const intPoints := 64
	var fltLast := minf(objRelease.intWantedCells, objRelease.fltOrderArray.size() - 1.0)
	var fltCurveArray := PackedFloat32Array()
	for intPoint in intPoints + 1:
		# Even steps of radius rather than of volume, about.
		var fltCells := fltLast * pow(float(intPoint) / intPoints, 3.0)
		# The first cells come in lumps; a ball of the same volume does not.
		var fltBall := pow(fltCells * pow(fltCellSize, 3.0) * 0.64, 1.0 / 3.0)
		fltCurveArray.append(maxf(lerpf(fltBall, objRelease.fltOrderArray[int(fltCells)], smoothstep(15.0, 150.0, fltCells)), fltBall * 0.5))
	for intPass in 12:
		var fltBeforeArray := fltCurveArray.duplicate()
		for intPoint in range(1, intPoints):
			fltCurveArray[intPoint] = (fltBeforeArray[intPoint - 1] + fltBeforeArray[intPoint] * 2.0 + fltBeforeArray[intPoint + 1]) * 0.25
	objRelease.fltCurveArray = fltCurveArray


## Spread in metres for a share 0..1 of the full volume.
func _read_curve(objRelease: Release, fltShare: float) -> float:
	var fltPoint := pow(clampf(fltShare, 0.0, 1.0), 1.0 / 3.0) * (objRelease.fltCurveArray.size() - 1)
	var intPoint := mini(int(fltPoint), objRelease.fltCurveArray.size() - 2)
	return lerpf(objRelease.fltCurveArray[intPoint], objRelease.fltCurveArray[intPoint + 1], fltPoint - intPoint)


## Solid cells beside the gas, and the box around it.
func _find_walls(objRelease: Release) -> bool:
	var intCx := vc3iCells.x
	var intCy := vc3iCells.y
	var intCxy := intCx * intCy
	var intCount := _intSolidArray.size()
	var intSideArray := PackedInt32Array([-1, 1, -intCx, intCx, -intCxy, intCxy])
	var intEnd := mini(objRelease.intPlace + intChunk, objRelease.intReachedArray.size())
	for intPlace in range(objRelease.intPlace, intEnd):
		var intIndex := objRelease.intReachedArray[intPlace]
		@warning_ignore("integer_division")
		var vc3iCell := Vector3i(intIndex % intCx, (intIndex / intCx) % intCy, intIndex / intCxy)
		objRelease.vc3iLow = objRelease.vc3iLow.min(vc3iCell)
		objRelease.vc3iHigh = objRelease.vc3iHigh.max(vc3iCell)
		if _intFreeArray[intIndex] == 1:
			continue
		for intSide in intSideArray:
			var intNext := intIndex + intSide
			if intNext >= 0 and intNext < intCount and _intSolidArray[intNext] == 1:
				objRelease.intSolidArray.append(intNext)
	objRelease.intPlace = intEnd
	return intEnd >= objRelease.intReachedArray.size()


## Solid cells take a value from the open cells beside them, so gas touches
## walls instead of stopping short.
func _fill_walls(objRelease: Release) -> bool:
	var intTexture := objRelease.intChannel >> 2
	var intOffset := (objRelease.intChannel % 4) * 2
	var intByteArray := _intBytesArray[intTexture]
	_intBytesArray[intTexture] = PackedByteArray()
	var fltReachArray := objRelease.fltReachArray
	var intCx := vc3iCells.x
	var intCxy := intCx * vc3iCells.y
	var intSideArray := PackedInt32Array([-1, 1, -intCx, intCx, -intCxy, intCxy])
	var intEnd := mini(objRelease.intPlace + intChunk, objRelease.intSolidArray.size())
	for intPlace in range(objRelease.intPlace, intEnd):
		var intIndex := objRelease.intSolidArray[intPlace]
		var fltLow := fltFar
		var fltHigh := 0.0
		for intSide in intSideArray:
			var intNext := intIndex + intSide
			if intNext >= 0 and intNext < fltReachArray.size() and fltReachArray[intNext] < fltFar:
				fltLow = minf(fltLow, fltReachArray[intNext])
				fltHigh = maxf(fltHigh, fltReachArray[intNext])
		if fltLow < fltFar:
			# A thin wall with fresh gas on one side only must not leak.
			intByteArray.encode_half(intIndex * 8 + intOffset, fltLow + fltCellSize * 0.5 if fltHigh - fltLow < fltCellSize * 4.0 else fltHigh)
	_intBytesArray[intTexture] = intByteArray
	objRelease.intPlace = intEnd
	return intEnd >= objRelease.intSolidArray.size()


## One cell further in, so gas fits snugly round things a few cells wide.
func _fill_walls_deeper(objRelease: Release) -> bool:
	var intTexture := objRelease.intChannel >> 2
	var intOffset := (objRelease.intChannel % 4) * 2
	var intByteArray := _intBytesArray[intTexture]
	_intBytesArray[intTexture] = PackedByteArray()
	var intCx := vc3iCells.x
	var intCxy := intCx * vc3iCells.y
	var intSideArray := PackedInt32Array([-1, 1, -intCx, intCx, -intCxy, intCxy])
	var intDeepArray := PackedInt32Array()
	var intEnd := mini(objRelease.intPlace + intChunk, objRelease.intSolidArray.size())
	for intPlace in range(objRelease.intPlace, intEnd):
		var intIndex := objRelease.intSolidArray[intPlace]
		var fltValue := intByteArray.decode_half(intIndex * 8 + intOffset) + fltCellSize
		for intSide in intSideArray:
			var intNext := intIndex + intSide
			if intNext >= 0 and intNext < _intSolidArray.size() and _intSolidArray[intNext] == 1 and intByteArray.decode_half(intNext * 8 + intOffset) >= fltFar - 1.0:
				intByteArray.encode_half(intNext * 8 + intOffset, fltValue)
				intDeepArray.append(intNext)
	_intBytesArray[intTexture] = intByteArray
	_intTouchedArray[objRelease.intChannel].append_array(intDeepArray)
	objRelease.intPlace = intEnd
	return intEnd >= objRelease.intSolidArray.size()


## Get the texture's slices ready, so that only the upload is left.
func _cut_slices(objRelease: Release) -> bool:
	var intSlice := vc3iCells.x * vc3iCells.y * 8
	var intZ := objRelease.intPlace
	objRelease.resSliceArray.append(Image.create_from_data(vc3iCells.x, vc3iCells.y, false, Image.FORMAT_RGBAH, _intBytesArray[objRelease.intChannel >> 2].slice(intZ * intSlice, (intZ + 1) * intSlice)))
	objRelease.intPlace += 1
	if objRelease.intPlace < vc3iCells.z:
		return false
	_intTouchedArray[objRelease.intChannel].append_array(objRelease.intReachedArray)
	_intTouchedArray[objRelease.intChannel].append_array(objRelease.intSolidArray)
	return true


## Start the next release, or see whether the one being worked out is done.
func _run_jobs() -> void:
	if _objJob == null:
		for objRelease in _objReleaseArray:
			if objRelease.intStage != Stage.DONE:
				_objJob = objRelease
				break
		if _objJob == null:
			return
		if _can_use_thread():
			_intTask = WorkerThreadPool.add_task(_work.bind(_objJob, 9223372036854775807), false, "WebGas release")
			return
	if _intTask >= 0:
		if not WorkerThreadPool.is_task_completed(_intTask):
			return
		WorkerThreadPool.wait_for_task_completion(_intTask)
		_intTask = -1
	elif not _work(_objJob, Time.get_ticks_usec() + int(fltBudgetMsec * 1000.0)):
		return
	var objDone := _objJob
	_objJob = null
	if objDone.bolCancel:
		return
	var intStart := Time.get_ticks_usec()
	_resTextureArray[objDone.intChannel >> 2].update(objDone.resSliceArray)
	print("[WebGas] Release %d: %d cells worked out in %.0f ms %s, uploaded in %.1f ms" % [objDone.intId, objDone.intReachedArray.size(), objDone.intWorkUsec / 1000.0, "in the background" if _can_use_thread() else "spread over frames", (Time.get_ticks_usec() - intStart) / 1000.0])
	objDone.resSliceArray.clear()
	objDone.intReachedArray = PackedInt32Array()
	objDone.intSolidArray = PackedInt32Array()
	objDone.fltAge = 0.0
	objDone.bolSpreadDone = true


func _process(fltDelta: float) -> void:
	if not bolReady:
		return
	# After a hitch from anywhere, carry on rather than jump.
	fltDelta = minf(fltDelta, 0.05)
	_fltTime += fltDelta
	_run_jobs()
	for objRelease: Release in _objReleaseArray.duplicate():
		if not objRelease.bolSpreadDone:
			continue
		# Quick at first, then slower and slower: by volume, not by radius.
		objRelease.fltSpread = _read_curve(objRelease, 1.0 - exp(-objRelease.fltAge / maxf(fltSpreadSeconds, 0.01)))
		var fltLeft := objRelease.fltAge - objRelease.fltHoldSeconds
		objRelease.fltBroken = clampf(fltLeft / maxf(fltClearSeconds, 0.01), 0.0, 1.0)
		objRelease.fltAge += fltDelta
		if objRelease.fltBroken >= 1.0:
			_end_release(objRelease)
	_update_shader()


func _update_shader() -> void:
	if _bolWarming:
		return
	_nodMesh.visible = not _objReleaseArray.is_empty() and is_visible_in_tree()
	if not _nodMesh.visible:
		return
	var vc4SourceArray := PackedVector4Array()
	var vc4StateArray := PackedVector4Array()
	vc4SourceArray.resize(intMaxReleases)
	vc4StateArray.resize(intMaxReleases)
	var intCount := 0
	var vc3Low := Vector3.INF
	var vc3High := -Vector3.INF
	for objRelease in _objReleaseArray:
		intCount = maxi(intCount, objRelease.intChannel + 1)
		var fltSpread := objRelease.fltSpread
		# Puffs start small and swell as they are carried outward.
		var fltScale := pow(4.0 / maxf(fltSpread, 0.4), 0.55)
		var fltHeight := minf(fltPuffHeight / fltScale, fltSpread * 0.6)
		vc4SourceArray[objRelease.intChannel] = Vector4(objRelease.vc3Source.x, objRelease.vc3Source.y, objRelease.vc3Source.z, fltSpread)
		vc4StateArray[objRelease.intChannel] = Vector4(fltScale, objRelease.fltBroken, fltHeight, 0.0)
		if fltSpread <= 0.0:
			continue
		var vc3Reach := Vector3.ONE * (fltSpread * 1.25 + fltHeight * 1.4)
		vc3Low = vc3Low.min((objRelease.vc3Source - vc3Reach).max(Vector3(objRelease.vc3iLow - Vector3i.ONE) * fltCellSize))
		vc3High = vc3High.max((objRelease.vc3Source + vc3Reach).min(Vector3(objRelease.vc3iHigh + Vector3i.ONE * 2) * fltCellSize))
	if vc3Low.x > vc3High.x:
		_nodMesh.visible = false
		return
	var vc3Origin := get_origin()
	# Things pushing the gas can move it past where it would have stopped.
	_nodPusherArray = _collect_pushers(AABB(vc3Origin + vc3Low, vc3High - vc3Low))
	var fltPushed := 0.0
	for nodPusher in _nodPusherArray:
		fltPushed = maxf(fltPushed, nodPusher.fltRadius * nodPusher.fltStrength)
	WebPusher.set_uniforms(_resMaterial, _nodPusherArray, vc3Origin)
	vc3Low = (vc3Low - Vector3.ONE * fltPushed).max(Vector3.ZERO)
	vc3High = (vc3High + Vector3.ONE * fltPushed).min(Vector3(vc3iCells) * fltCellSize)
	(_nodMesh.mesh as BoxMesh).size = vc3High - vc3Low
	_nodMesh.global_position = vc3Origin + (vc3Low + vc3High) * 0.5
	_resMaterial.set_shader_parameter("intReleaseCount", intCount)
	_resMaterial.set_shader_parameter("vc4SourceArray", vc4SourceArray)
	_resMaterial.set_shader_parameter("vc4StateArray", vc4StateArray)
	_resMaterial.set_shader_parameter("vc3FieldOrigin", vc3Origin)
	_resMaterial.set_shader_parameter("vc3FieldSize", Vector3(vc3iCells) * fltCellSize)
	_resMaterial.set_shader_parameter("vc3BoundsMin", vc3Low)
	_resMaterial.set_shader_parameter("vc3BoundsMax", vc3High)
	_resMaterial.set_shader_parameter("fltCellSize", fltCellSize)
	_resMaterial.set_shader_parameter("fltPuffSize", fltPuffSize)
	_resMaterial.set_shader_parameter("vc3Churn", Vector3(0.0, fposmod(_fltTime * fltRollSpeed, fltPuffSize * 6.0), 0.0))
	_resMaterial.set_shader_parameter("intStyle", intStyle)
	_resMaterial.set_shader_parameter("fltLineWidth", fltLineWidth)
	_resMaterial.set_shader_parameter("fltVisibility", fltVisibility)
	_resMaterial.set_shader_parameter("fltShadow", fltShadow)
	_resMaterial.set_shader_parameter("intMaxSteps", intMaxSteps)
	apply_look(_resMaterial)


## Pushers whose push reaches into a box of the scene.
func _collect_pushers(objBox: AABB) -> Array[WebPusher]:
	return WebPusher.collect(self, objBox.get_center(), true, 0.0).filter(func(nodPusher: WebPusher) -> bool:
		var vc4Tail := nodPusher.get_tail()
		var fltPushed := nodPusher.fltRadius * nodPusher.fltStrength * WebPusher.fltReach
		return objBox.grow(fltPushed).intersects_segment(nodPusher.global_position, Vector3(vc4Tail.x, vc4Tail.y, vc4Tail.z)) != null or objBox.grow(fltPushed).has_point(nodPusher.global_position))


## Colours, light direction and brightness; shared with canister trails.
func apply_look(resMaterial: ShaderMaterial) -> void:
	var nodLight := _get_sun()
	var vc3Dir := Vector3(0.4, 0.8, 0.3).normalized()
	var fltSun := 1.0
	if nodLight != null:
		vc3Dir = nodLight.global_transform.basis.z.normalized()
		fltSun = clampf(nodLight.light_energy, 0.0, 1.0) if nodLight.is_visible_in_tree() else 0.0
	resMaterial.set_shader_parameter("vc3LightDir", vc3Dir)
	resMaterial.set_shader_parameter("fltBrightness", lerpf(fltNightBrightness, 1.0, fltSun))
	var colToneArray: Array = dicColorArray.get(intType, [colLit, colMid, colShade, colLine])
	var strNameArray: Array[String] = ["vc3ColorLit", "vc3ColorMid", "vc3ColorShade", "vc3ColorLine"]
	for intTone in 4:
		var colTone: Color = colToneArray[intTone]
		resMaterial.set_shader_parameter(strNameArray[intTone], Vector3(colTone.r, colTone.g, colTone.b))


func _get_sun() -> DirectionalLight3D:
	if nodSun == null or not is_instance_valid(nodSun):
		var nodRoot := get_tree().current_scene if get_tree().current_scene else get_tree().root
		var nodLightArray := nodRoot.find_children("*", "DirectionalLight3D", true, false)
		nodSun = nodLightArray[0] as DirectionalLight3D if not nodLightArray.is_empty() else null
	return nodSun


# ---------------------------------------------------------------------------
# Gameplay queries (scene positions)
# ---------------------------------------------------------------------------

## Is this point inside the gas?
func is_in_gas(vc3ScenePos: Vector3) -> bool:
	return get_gas_depth(vc3ScenePos) > 0.0


## How deep a point is in the gas, in metres; 0 or less = outside.
func get_gas_depth(vc3ScenePos: Vector3) -> float:
	if _objReleaseArray.is_empty():
		return -fltFar
	var vc3iCell := Vector3i(((vc3ScenePos - get_origin()) / fltCellSize).floor())
	if not _is_inside(vc3iCell):
		return -fltFar
	var intIndex := _get_index(vc3iCell)
	# Pushed gas: look where it came from, as long as it could have got here.
	var intFrom := intIndex
	var fltPushed := 0.0
	var vc4From := WebPusher.look_up(vc3ScenePos, _nodPusherArray)
	if vc4From.w > 0.0:
		return -vc4From.w
	var vc3From := Vector3(vc4From.x, vc4From.y, vc4From.z)
	if vc3From != vc3ScenePos:
		var vc3iFrom := Vector3i(((vc3From - get_origin()) / fltCellSize).floor())
		if not _is_inside(vc3iFrom):
			return -fltFar
		intFrom = _get_index(vc3iFrom)
		fltPushed = vc3From.distance_to(vc3ScenePos) * 1.6 + fltCellSize
	var fltDepth := -fltFar
	for objRelease in _objReleaseArray:
		if objRelease.bolSpreadDone and objRelease.fltBroken < 0.6 and objRelease.fltSpread > 0.0:
			# Puffs stand proud of the front by about half their height.
			fltDepth = maxf(fltDepth, objRelease.fltSpread + fltPuffHeight * 0.5 - maxf(objRelease.fltReachArray[intFrom], objRelease.fltReachArray[intIndex] - fltPushed))
	return fltDepth


## How much can be seen between two points through the gas: 1 = clear, 0 = nothing.
## Only counts gas; check walls with a raycast.
func get_visibility(vc3From: Vector3, vc3To: Vector3) -> float:
	if _objReleaseArray.is_empty():
		return 1.0
	var fltLength := vc3From.distance_to(vc3To)
	# Only the part inside the field matters.
	var objBox := AABB(get_origin(), Vector3(vc3iCells) * fltCellSize)
	if not objBox.has_point(vc3From) and not objBox.has_point(vc3To) and objBox.intersects_segment(vc3From, vc3To) == null:
		return 1.0
	var intSamples := maxi(ceili(fltLength / fltCellSize), 1)
	var fltGas := 0.0
	for intSample in intSamples:
		if is_in_gas(vc3From.lerp(vc3To, (intSample + 0.5) / intSamples)):
			fltGas += fltLength / intSamples
			if fltGas > fltVisibility * 3.0:
				return 0.0
	return exp(-fltGas / fltVisibility * 1.4)


## The field covering a scene position, or null.
static func find_field(nodAny: Node, vc3ScenePos: Vector3) -> WebGasField:
	for nodEach in nodAny.get_tree().get_nodes_in_group(strGroup):
		var nodField := nodEach as WebGasField
		if nodField != null and AABB(nodField.get_origin(), nodField.vc3Size).has_point(vc3ScenePos):
			return nodField
	return null
