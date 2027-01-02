class_name WebCloudBaker
extends RefCounted
## Bakes a WebCloudData: scatters cloud blobs from a seed, splats them into a
## base density volume, builds a periodic signed distance field with a
## separable exact Euclidean distance transform, and generates tileable detail
## noise.
##
## Runs as a coroutine: pass a SceneTree and a frame budget so it yields every
## few milliseconds (needed on single-threaded web exports, where a long loop
## would freeze the page). Pass no tree to run in one go (offline baking).

signal progress_changed(strStage: String, fltProgress: float)

const fltBig := 1.0e20
## Loops over every voxel offer to yield each time index & this is 0.
const intYieldMask := 4095

var nodTree: SceneTree
## Milliseconds of work per frame before yielding (0 = never yield).
var intFrameBudgetMsec: int = 12
## Set to true to give up early; the data is then incomplete. For quitting
## while a bake runs on a thread.
var bolCancel: bool = false
var strStage: String = ""
var fltProgress: float = 0.0
## Progress through the whole bake 0..1 (fltProgress restarts for every stage).
var fltOverall: float = 0.0

## Stages in each kind of bake, for fltOverall: 12 distance passes plus the rest.
const intCloudStages := 18
const intFrontStages := 15
var _intStageCount: int = intCloudStages
var _intStage: int = 0


var _intLastYieldMsec: int = 0
var _intLastLogMsec: int = 0


func _init(nodSceneTree: SceneTree = null, intBudgetMsec: int = 12) -> void:
	nodTree = nodSceneTree
	intFrameBudgetMsec = intBudgetMsec


## Fills resData in place. Await it: `await resBaker.bake(resData)`.
func bake(resData: WebCloudData) -> void:
	var intStartMsec := Time.get_ticks_msec()
	_intLastYieldMsec = intStartMsec
	var intCount := resData.intSizeX * resData.intSizeY * resData.intSizeZ
	_intStageCount = intCloudStages
	_intStage = 0
	fltOverall = 0.0
	print("[WebClouds] Bake start: %s, seed %d, volume %dx%dx%d (%d voxels), tile %.0f m" % [WebCloudData.CloudType.keys()[resData.intType].to_lower(), resData.intSeed, resData.intSizeX, resData.intSizeY, resData.intSizeZ, intCount, resData.fltTileSize])

	var fltFieldArray := PackedFloat32Array()
	fltFieldArray.resize(intCount)
	fltFieldArray.fill(0.0)

	match resData.intType:
		WebCloudData.CloudType.STRATOCUMULUS:
			await _lay_sheet(resData, fltFieldArray)
		WebCloudData.CloudType.ALTOCUMULUS:
			await _lay_puff_rows(resData, fltFieldArray)
		WebCloudData.CloudType.CUMULONIMBUS:
			await _build_giants(resData, fltFieldArray)
			await _scatter_and_splat(resData, fltFieldArray)
			await _add_deck(resData, fltFieldArray)
		_:
			await _scatter_and_splat(resData, fltFieldArray)
			await _add_deck(resData, fltFieldArray)
	await _build_sdf(resData, fltFieldArray)
	await _build_detail_noise(resData)

	resData.resShapeTexture = null
	resData.resDetailLowTexture = null
	resData.resDetailHighTexture = null
	resData.resWeatherTexture = null
	resData.intWeatherByteArray = WebCloudWeather.make(resData)
	_set_progress("Done", 1.0, true)
	print("[WebClouds] Bake finished in %.1f s" % ((Time.get_ticks_msec() - intStartMsec) / 1000.0))


## Fills a storm front's shape volume in place (no detail noise: the front
## borrows the renderer's). Await it: `await resBaker.bake_front(resFront)`.
func bake_front(resFront: WebCloudFrontData) -> void:
	var intStartMsec := Time.get_ticks_msec()
	_intLastYieldMsec = intStartMsec
	var intCount := resFront.intSizeX * resFront.intSizeY * resFront.intSizeZ
	_intStageCount = intFrontStages
	_intStage = 0
	fltOverall = 0.0
	print("[WebClouds] Front bake start: seed %d, volume %dx%dx%d (%d voxels)" % [resFront.intSeed, resFront.intSizeX, resFront.intSizeY, resFront.intSizeZ, intCount])
	var fltFieldArray := PackedFloat32Array()
	fltFieldArray.resize(intCount)
	fltFieldArray.fill(0.0)
	await _shape_front(resFront, fltFieldArray)
	await _build_sdf(resFront, fltFieldArray)
	resFront.resShapeTexture = null
	_set_progress("Done", 1.0, true)
	print("[WebClouds] Front bake finished in %.1f s" % ((Time.get_ticks_msec() - intStartMsec) / 1000.0))


## One stage of a single thundercloud. Await it: `await resBaker.bake_storm(resStorm)`.
func bake_storm(resStorm: WebCloudStormData) -> void:
	var intStartMsec := Time.get_ticks_msec()
	_intLastYieldMsec = intStartMsec
	_intStageCount = intFrontStages
	_intStage = 0
	fltOverall = 0.0
	print("[WebClouds] Storm bake start: %s, seed %d, volume %dx%dx%d" % [WebCloudStormData.Stage.keys()[resStorm.intStage], resStorm.intSeed, resStorm.intSizeX, resStorm.intSizeY, resStorm.intSizeZ])
	var fltFieldArray := PackedFloat32Array()
	fltFieldArray.resize(resStorm.intSizeX * resStorm.intSizeY * resStorm.intSizeZ)
	fltFieldArray.fill(0.0)
	_set_progress("Building the storm", 0.0, true)
	var resRng := RandomNumberGenerator.new()
	resRng.seed = resStorm.intSeed + 7
	# The same seed at every stage, so each grows out of the one before.
	if resStorm.bolWall:
		await _build_wall(resStorm, fltFieldArray)
	else:
		await _build_giant(resStorm, fltFieldArray, resRng, Vector2(resStorm.fltTileSize * 0.5, resStorm.fltFrontMargin), Vector2(0.0, -1.0), resStorm.fltGiantSize, resStorm.intStage == WebCloudStormData.Stage.ANVIL)
	# How tall it came out.
	var intRow := resStorm.intSizeX
	for intY in range(resStorm.intSizeY - 1, -1, -1):
		var fltMost := 0.0
		for intZ in resStorm.intSizeZ:
			for intX in intRow:
				fltMost = maxf(fltMost, fltFieldArray[(intZ * resStorm.intSizeY + intY) * intRow + intX])
		if fltMost > 0.25:
			resStorm.fltTopHeight = resStorm.fltCloudBottom + (intY + 1.0) * resStorm.get_voxel_size().y
			break
	await _build_sdf(resStorm, fltFieldArray)
	resStorm.resShapeTexture = null
	_set_progress("Done", 1.0, true)
	print("[WebClouds] Storm bake finished in %.1f s: %.1f km tall" % [(Time.get_ticks_msec() - intStartMsec) / 1000.0, resStorm.fltTopHeight / 1000.0])


## Storm wall: a sloping body behind a curved leading edge, with stacked bulges
## on the face. Works in box space (X and Z from 0, Y in the front's own height).
func _shape_front(resFront: WebCloudFrontData, fltFieldArray: PackedFloat32Array) -> void:
	_set_progress("Front: body", 0.0, true)
	var resNoise := FastNoiseLite.new()
	resNoise.seed = resFront.intSeed
	resNoise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	resNoise.frequency = 1.0 / 2600.0
	resNoise.fractal_octaves = 3
	var vc3Voxel := resFront.get_voxel_size()
	var fltHalfWidth := resFront.fltTileSize * 0.5
	# Leading edge (box Z) and wall height for every X voxel. Both ends round
	# off well inside the box, so its sides are always empty.
	var fltEdgeArray := PackedFloat32Array()
	var fltHeightArray := PackedFloat32Array()
	for intX in resFront.intSizeX:
		var fltX := (intX + 0.5) * vc3Voxel.x
		var fltSide := absf(fltX - fltHalfWidth) / fltHalfWidth
		var fltNoise := resNoise.get_noise_2d(fltX, 0.0)
		# Bulges stand about 500 m proud of this line, which puts the visible
		# face near the front's own z = 0.
		fltEdgeArray.append(resFront.fltFrontMargin + 500.0 + resFront.fltCurve * fltSide * fltSide + fltNoise * 450.0)
		var fltEnd := sqrt(maxf(1.0 - pow(minf(fltSide / 0.9, 1.0), 4.0), 0.0))
		fltHeightArray.append(resFront.fltWallHeight * fltEnd * (0.88 + 0.35 * resNoise.get_noise_2d(fltX, 9000.0)))

	for intZ in resFront.intSizeZ:
		var fltZ := (intZ + 0.5) * vc3Voxel.z
		# The trailing layer thins to nothing before the back of the box.
		var fltRear := smoothstep(0.0, 1500.0, resFront.fltDepth - vc3Voxel.z * 2.0 - fltZ)
		for intX in resFront.intSizeX:
			var fltBehind := fltZ - fltEdgeArray[intX]
			if fltBehind <= 0.0:
				continue
			var fltWall := fltHeightArray[intX]
			var fltLayer := minf(resFront.fltLayerHeight * (1.0 + 0.6 * resNoise.get_noise_2d(intX * vc3Voxel.x, fltZ + 20000.0)), fltWall)
			var fltTop := lerpf(fltWall * 0.92, fltLayer, smoothstep(300.0, 300.0 + resFront.fltSlopeLength, fltBehind)) * fltRear
			for intY in resFront.intSizeY:
				var fltY := resFront.fltCloudBottom + (intY + 0.5) * vc3Voxel.y
				var fltInside := minf(fltTop - fltY, fltBehind)
				if fltInside <= 0.0:
					break
				fltFieldArray[(intZ * resFront.intSizeY + intY) * resFront.intSizeX + intX] = minf(fltInside / 350.0, 1.0) * fltRear
		if intZ % 4 == 0:
			_set_progress("Front: body", float(intZ) / resFront.intSizeZ)
			await _maybe_yield()

	_set_progress("Front: bulges", 0.0, true)
	var resRng := RandomNumberGenerator.new()
	resRng.seed = resFront.intSeed
	var fltSpacing := resFront.fltBulgeSize * 0.62
	var intColumns := int(resFront.fltTileSize / fltSpacing)
	var intBulges := 0
	for intColumn in intColumns:
		var fltX := (intColumn + resRng.randf()) * fltSpacing
		var intX := clampi(int(fltX / vc3Voxel.x), 0, resFront.intSizeX - 1)
		var fltWall := fltHeightArray[intX]
		if fltWall < 150.0:
			continue
		# Each column leans out by its own amount: vertical ribs on the face.
		var fltRib := resRng.randf_range(-0.35, 0.55) * resFront.fltBulgeSize
		var fltY := 0.0
		while fltY < fltWall:
			var fltUp := fltY / fltWall
			var fltR := resFront.fltBulgeSize * resRng.randf_range(0.6, 1.15) * lerpf(1.0, 0.8, fltUp)
			fltR = minf(fltR, fltWall * 0.6)
			# The face bellies out at mid height and falls back at the crest.
			var fltBelly := sin(clampf(fltUp * 0.9 + 0.15, 0.0, 1.0) * PI) * 260.0 - fltUp * fltUp * 520.0
			var fltZ := fltEdgeArray[intX] + fltR * 0.45 - fltRib - fltBelly + resRng.randf_range(-90.0, 90.0)
			fltZ = maxf(fltZ, fltR + vc3Voxel.z * 1.5)
			var fltBulgeX := clampf(fltX + resRng.randf_range(-0.25, 0.25) * fltR, fltR + vc3Voxel.x, resFront.fltTileSize - fltR - vc3Voxel.x)
			_splat_sphere(resFront, fltFieldArray, Vector4(fltBulgeX, fltY + fltR * 0.35, fltZ, fltR), resFront.fltCloudBottom - 1000.0)
			intBulges += 1
			fltY += fltR * resRng.randf_range(0.55, 0.8)
		_set_progress("Front: bulges", float(intColumn) / intColumns)
		await _maybe_yield()
	print("[WebClouds]   front: %d bulges in %d columns" % [intBulges, intColumns])


# ---------------------------------------------------------------------------
# Stage 1: cloud blobs
# ---------------------------------------------------------------------------

func _scatter_and_splat(resData: WebCloudData, fltFieldArray: PackedFloat32Array) -> void:
	_set_progress("Scattering cloud points", 0.0, true)
	var resRng := RandomNumberGenerator.new()
	resRng.seed = resData.intSeed

	# Seamless coverage map decides where clouds may grow (period ~8 km).
	var resNoise := FastNoiseLite.new()
	resNoise.seed = resData.intSeed
	resNoise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	# Larger tiles hold more clouds, not larger ones.
	var fltTiles := resData.fltTileSize / 20000.0
	resNoise.frequency = 0.02 * fltTiles
	resNoise.fractal_octaves = 3
	var imgCoverage := resNoise.get_seamless_image(128, 128)

	# Each sphere: Vector4(x, y, z, radius) plus its flat base height.
	var vc4SphereArray: Array[Vector4] = []
	var fltBaseArray: PackedFloat32Array = PackedFloat32Array()

	var intClusterCount := roundi(lerpf(25.0, 150.0, resData.fltCoverage) * fltTiles * fltTiles)
	var intSmallCount := roundi(lerpf(60.0, 320.0, resData.fltCoverage) * fltTiles * fltTiles)
	var intTowerCount := 0
	for intCluster in intClusterCount + intSmallCount:
		var bolSmall := intCluster >= intClusterCount
		var vc2Pos := _pick_position(resData, resRng, imgCoverage)
		var fltBaseY := resData.fltCumulusBase + resRng.randf() * resData.fltCumulusBaseVariation
		if bolSmall:
			var fltSmallRadius := resRng.randf_range(220.0, 520.0)
			for intLump in resRng.randi_range(1, 3):
				var vc2Offset := Vector2(resRng.randf_range(-1.0, 1.0), resRng.randf_range(-1.0, 1.0)) * fltSmallRadius * 0.7
				var fltR := fltSmallRadius * resRng.randf_range(0.6, 1.0)
				vc4SphereArray.append(Vector4(vc2Pos.x + vc2Offset.x, fltBaseY + fltR * 0.45, vc2Pos.y + vc2Offset.y, fltR))
				fltBaseArray.append(fltBaseY)
			continue
		var fltRadius := resRng.randf_range(500.0, 1400.0)
		# Main body, then lumps around and on top (cauliflower).
		vc4SphereArray.append(Vector4(vc2Pos.x, fltBaseY + fltRadius * 0.5, vc2Pos.y, fltRadius))
		fltBaseArray.append(fltBaseY)
		for intLump in resRng.randi_range(6, 12):
			var fltAngle := resRng.randf() * TAU
			var fltDist := fltRadius * resRng.randf_range(0.3, 0.95)
			var fltR := fltRadius * resRng.randf_range(0.35, 0.7)
			# Lumps near the middle sit higher: a domed, cauliflower top.
			var fltLift := (1.0 - fltDist / fltRadius) * fltRadius * resRng.randf_range(0.4, 0.9)
			var fltY := fltBaseY + fltR * 0.55 + fltLift
			vc4SphereArray.append(Vector4(vc2Pos.x + cos(fltAngle) * fltDist, fltY, vc2Pos.y + sin(fltAngle) * fltDist, fltR))
			fltBaseArray.append(fltBaseY)
		# Some clusters grow into towers: a wide column built from lumpy levels.
		if resRng.randf() < resData.fltTowerChance:
			intTowerCount += 1
			var vc3Top := Vector3(vc2Pos.x, fltBaseY + fltRadius * 0.7, vc2Pos.y)
			var fltR := fltRadius * 0.9
			for intLevel in resRng.randi_range(4, 9):
				vc3Top += Vector3(resRng.randf_range(-0.2, 0.2) * fltR, fltR * resRng.randf_range(0.55, 0.8), resRng.randf_range(-0.2, 0.2) * fltR)
				if vc3Top.y + fltR > resData.fltCloudTop - 200.0:
					break
				vc4SphereArray.append(Vector4(vc3Top.x, vc3Top.y, vc3Top.z, fltR))
				fltBaseArray.append(fltBaseY)
				for intSide in resRng.randi_range(2, 4):
					var fltAngle := resRng.randf() * TAU
					var fltSideR := fltR * resRng.randf_range(0.5, 0.75)
					var fltSideDist := fltR * resRng.randf_range(0.45, 0.75)
					vc4SphereArray.append(Vector4(vc3Top.x + cos(fltAngle) * fltSideDist, vc3Top.y + resRng.randf_range(-0.3, 0.3) * fltR, vc3Top.z + sin(fltAngle) * fltSideDist, fltSideR))
					fltBaseArray.append(fltBaseY)
				fltR *= resRng.randf_range(0.86, 0.97)
	print("[WebClouds]   %d clusters (%d towers), %d small cumulus, %d spheres" % [intClusterCount, intTowerCount, intSmallCount, vc4SphereArray.size()])

	_set_progress("Building base density", 0.0, true)
	for intSphere in vc4SphereArray.size():
		_splat_sphere(resData, fltFieldArray, vc4SphereArray[intSphere], fltBaseArray[intSphere])
		if intSphere % 16 == 0:
			_set_progress("Building base density", float(intSphere) / vc4SphereArray.size())
			await _maybe_yield()


func _pick_position(resData: WebCloudData, resRng: RandomNumberGenerator, imgCoverage: Image) -> Vector2:
	var vc2Best := Vector2.ZERO
	for intTry in 24:
		var vc2Pos := Vector2(resRng.randf(), resRng.randf())
		vc2Best = vc2Pos
		var fltCov := imgCoverage.get_pixel(int(vc2Pos.x * 127.99), int(vc2Pos.y * 127.99)).r
		if resRng.randf() < smoothstep(0.3, 0.75, fltCov):
			break
	return vc2Best * resData.fltTileSize


# --- Cumulonimbus: giants with a wide flat base, a stack of towers and an anvil.

func _build_giants(resData: WebCloudData, fltFieldArray: PackedFloat32Array) -> void:
	_set_progress("Building the giants", 0.0, true)
	var resRng := RandomNumberGenerator.new()
	resRng.seed = resData.intSeed + 7
	var vc2PlaceArray: Array[Vector2] = []
	# Every anvil streams the same way, as the high wind would have it.
	var vc2High := Vector2.from_angle(resRng.randf() * TAU)
	for intGiant in resData.intGiantCount:
		# The place furthest from the others, round the edges of the tile too.
		var vc2At := Vector2.ZERO
		var fltFurthest := -1.0
		for intTry in 40:
			var vc2Try := Vector2(resRng.randf(), resRng.randf()) * resData.fltTileSize
			var fltNearest := INF
			for vc2Other in vc2PlaceArray:
				var vc2Gap := (vc2Try - vc2Other).abs()
				fltNearest = minf(fltNearest, vc2Gap.min(Vector2.ONE * resData.fltTileSize - vc2Gap).length())
			if fltNearest > fltFurthest:
				fltFurthest = fltNearest
				vc2At = vc2Try
			if vc2PlaceArray.is_empty():
				break
		vc2PlaceArray.append(vc2At)
		await _build_giant(resData, fltFieldArray, resRng, vc2At, vc2High, resRng.randf_range(0.8, 1.15))
		_set_progress("Building the giants", float(intGiant + 1) / resData.intGiantCount)
	print("[WebClouds]   %d giant thunderclouds" % vc2PlaceArray.size())


func _build_giant(resData: WebCloudData, fltFieldArray: PackedFloat32Array, resRng: RandomNumberGenerator, vc2At: Vector2, vc2High: Vector2, fltSize: float, bolAnvil: bool = true) -> void:
	var fltBase := resData.fltCumulusBase
	var fltWide := 4800.0 * fltSize
	# The base: heaps side by side, all cut off at one height.
	for intLump in 44:
		var vc2Out := Vector2.from_angle(resRng.randf() * TAU) * sqrt(resRng.randf()) * fltWide
		var fltR := resRng.randf_range(900.0, 1700.0) * fltSize * lerpf(1.15, 0.7, vc2Out.length() / fltWide)
		_splat_sphere(resData, fltFieldArray, Vector4(vc2At.x + vc2Out.x, fltBase + fltR * resRng.randf_range(0.35, 0.6), vc2At.y + vc2Out.y, fltR), fltBase)
	# The main tower climbs to the anvil, leaning with the high wind, lumpy all over.
	# Lower towers stand on the side it leans away from, like steps.
	var intTowers := resRng.randi_range(3, 4)
	for intTower in intTowers:
		var bolMain := intTower == 0
		var vc2Foot := vc2At if bolMain else vc2At - vc2High.rotated(resRng.randf_range(-0.9, 0.9)) * fltWide * (0.3 + 0.2 * intTower)
		var fltR := (3100.0 if bolMain else resRng.randf_range(1400.0, 2100.0)) * fltSize
		var fltTop := resData.fltAnvilHeight if bolMain else lerpf(8200.0, 3800.0, float(intTower - 1) / (intTowers - 1)) * resData.fltAnvilHeight / 11200.0 * resRng.randf_range(0.85, 1.1)
		var fltY := fltBase + fltR * 0.5
		# A narrow tower shrinks to nothing before it gets there: end it while it shows.
		while fltY < fltTop and fltR > 250.0:
			var fltUp := (fltY - fltBase) / (resData.fltAnvilHeight - fltBase)
			var vc2Middle := vc2Foot + vc2High * 1500.0 * fltUp * fltUp + Vector2(resRng.randf_range(-0.12, 0.12), resRng.randf_range(-0.12, 0.12)) * fltR
			_splat_sphere(resData, fltFieldArray, Vector4(vc2Middle.x, fltY, vc2Middle.y, fltR), fltBase)
			for intSide in resRng.randi_range(9, 13):
				var vc2Side := vc2Middle + Vector2.from_angle(resRng.randf() * TAU) * fltR * resRng.randf_range(0.55, 1.0)
				_splat_sphere(resData, fltFieldArray, Vector4(vc2Side.x, fltY + resRng.randf_range(-0.4, 0.4) * fltR, vc2Side.y, fltR * resRng.randf_range(0.25, 0.6)), fltBase)
			fltY += fltR * resRng.randf_range(0.35, 0.5)
			# Narrowest two thirds of the way up, then it opens out into the anvil.
			fltR *= resRng.randf_range(0.9, 0.99) if fltUp < 0.6 or not bolMain or not bolAnvil else resRng.randf_range(1.03, 1.1)
		await _maybe_yield()
	if not bolAnvil:
		return
	# The anvil: where the tower can climb no further it spreads, mostly downwind,
	# thinning toward its edge. A dome pokes through on top.
	var vc2Crown := vc2At + vc2High * 1500.0
	for intLump in 130:
		var vc2Out := Vector2.from_angle(resRng.randf() * TAU) * pow(resRng.randf(), 0.6)
		var fltAlong := vc2Out.dot(vc2High)
		vc2Out *= (6800.0 if fltAlong > 0.0 else 3900.0) * fltSize
		var fltEdge := clampf(vc2Out.length() / (6800.0 * fltSize), 0.0, 1.0)
		var fltR := resRng.randf_range(1300.0, 2200.0) * fltSize * lerpf(1.0, 0.75, fltEdge)
		var fltThick := lerpf(1700.0, 420.0, sqrt(fltEdge)) * resRng.randf_range(0.8, 1.2)
		_splat_sphere(resData, fltFieldArray, Vector4(vc2Crown.x + vc2Out.x, resData.fltAnvilHeight + lerpf(-500.0, 450.0, sqrt(fltEdge)), vc2Crown.y + vc2Out.y, fltR), fltBase, fltThick)
	for intLump in 7:
		var vc2Out := Vector2.from_angle(resRng.randf() * TAU) * resRng.randf_range(0.0, 1100.0) * fltSize
		_splat_sphere(resData, fltFieldArray, Vector4(vc2Crown.x + vc2Out.x, resData.fltAnvilHeight + 700.0, vc2Crown.y + vc2Out.y, resRng.randf_range(800.0, 1300.0) * fltSize), fltBase, resRng.randf_range(600.0, 950.0))
	await _maybe_yield()


## Five storms in a row, a low bank that joins them, and lower cloud trailing
## behind. Everything wraps round in X, so the piece fits on to itself.
func _build_wall(resStorm: WebCloudStormData, fltFieldArray: PackedFloat32Array) -> void:
	var fltGrown := resStorm.fltGiantSize
	var fltBase := resStorm.fltCumulusBase
	var intStorms := 5
	for intCell in intStorms:
		# Each with its own dice, so it is the same storm at every stage.
		var resCellRng := RandomNumberGenerator.new()
		resCellRng.seed = resStorm.intSeed * 100 + intCell
		var fltSize: float = [0.95, 0.68, 0.82, 0.62, 0.76][intCell] * resCellRng.randf_range(0.93, 1.07)
		var vc2At := Vector2((intCell + 0.5 + resCellRng.randf_range(-0.16, 0.16)) / intStorms * resStorm.fltTileSize, resStorm.fltFrontMargin + resCellRng.randf_range(-700.0, 700.0))
		await _build_giant(resStorm, fltFieldArray, resCellRng, vc2At, Vector2(0.0, -1.0), fltSize * lerpf(fltGrown, 1.0, 0.15), resStorm.intStage == WebCloudStormData.Stage.ANVIL)
		_set_progress("Building the storm", float(intCell + 1) / (intStorms + 1))
	var resRng := RandomNumberGenerator.new()
	resRng.seed = resStorm.intSeed * 100 + 50
	for intLump in 70:
		var fltR := resRng.randf_range(900.0, 1500.0) * lerpf(0.5, 1.0, fltGrown)
		var fltZ := resStorm.fltFrontMargin + resRng.randf_range(-2300.0, 1800.0)
		_splat_sphere(resStorm, fltFieldArray, Vector4(resRng.randf() * resStorm.fltTileSize, fltBase + fltR * resRng.randf_range(0.3, 0.55), fltZ, fltR), fltBase)
	if resStorm.intStage == WebCloudStormData.Stage.HEAP:
		return
	# Cloud heaped up between the storms, to a height that rises and falls along
	# the line, so it is one mass and not a row of pillars.
	var bolFull := resStorm.intStage == WebCloudStormData.Stage.ANVIL
	var intHeaps := 30
	for intHeap in intHeaps:
		var fltX := (intHeap + resRng.randf_range(0.1, 0.9)) / intHeaps
		var fltWave := 0.5 + 0.3 * sin(fltX * TAU * 2.0 + 0.7) + 0.2 * sin(fltX * TAU * 5.0 + 2.1)
		var fltTop := (lerpf(6200.0, 10200.0, fltWave) if bolFull else lerpf(2800.0, 5600.0, fltWave)) * resRng.randf_range(0.9, 1.08)
		var fltR := resRng.randf_range(1250.0, 1900.0) * (1.0 if bolFull else 0.8)
		var fltZ := resStorm.fltFrontMargin + resRng.randf_range(-900.0, 1300.0)
		var fltY := fltBase + fltR * 0.4
		while fltY < fltTop:
			var fltUp := (fltY - fltBase) / (fltTop - fltBase)
			_splat_sphere(resStorm, fltFieldArray, Vector4(fltX * resStorm.fltTileSize + resRng.randf_range(-500.0, 500.0), fltY, fltZ - 900.0 * fltUp * fltUp + resRng.randf_range(-450.0, 450.0), fltR * resRng.randf_range(0.75, 1.1) * lerpf(1.1, 0.75, fltUp)), fltBase)
			fltY += fltR * resRng.randf_range(0.4, 0.65)
		await _maybe_yield()
	for intLump in 110:
		var fltBack := resRng.randf()
		var fltR := resRng.randf_range(900.0, 1500.0) * lerpf(1.0, 0.7, fltBack) * fltGrown
		_splat_sphere(resStorm, fltFieldArray, Vector4(resRng.randf() * resStorm.fltTileSize, fltBase + fltR * 0.3, resStorm.fltFrontMargin + 1500.0 + fltBack * 4300.0, fltR), fltBase, fltR * lerpf(1.1, 0.6, fltBack))


# --- Stratocumulus: lumps packed side by side into one low sheet.

func _lay_sheet(resData: WebCloudData, fltFieldArray: PackedFloat32Array) -> void:
	_set_progress("Laying the cloud sheet", 0.0, true)
	var resRng := RandomNumberGenerator.new()
	resRng.seed = resData.intSeed
	var imgGaps := _gap_map(resData.intSeed + 31, 0.022)
	var imgHeight := _gap_map(resData.intSeed + 57, 0.03)
	var intCells := roundi(resData.fltTileSize / 760.0)
	var fltCell := resData.fltTileSize / intCells
	var intLumps := 0
	for intZ in intCells:
		for intX in intCells:
			var vc2Pos := Vector2(intX + 0.5 * (intZ % 2) + resRng.randf_range(-0.42, 0.42), intZ + resRng.randf_range(-0.42, 0.42)) * fltCell
			var fltThere := _read_map(imgGaps, vc2Pos / resData.fltTileSize)
			# 1 deep in the sheet, 0 in a gap; lumps shrink toward a gap's edge.
			var fltFull := smoothstep(0.0, 0.22, fltThere - (1.0 - resData.fltCoverage) * 0.9)
			var fltSize := resRng.randf_range(0.6, 1.15) * lerpf(0.45, 1.0, fltFull)
			if fltFull <= 0.02:
				continue
			var fltRise := _read_map(imgHeight, vc2Pos / resData.fltTileSize)
			var fltBase := resData.fltCumulusBase + fltRise * resData.fltCumulusBaseVariation
			var fltHalfHeight := lerpf(140.0, 380.0, fltRise) * resRng.randf_range(0.7, 1.35) * lerpf(0.6, 1.0, fltFull)
			_splat_sphere(resData, fltFieldArray, Vector4(vc2Pos.x, fltBase + fltHalfHeight * 0.45, vc2Pos.y, fltSize * fltCell), fltBase, fltHalfHeight)
			intLumps += 1
			# Smaller lumps on top and around, so the sheet is not all one size.
			for intSmall in resRng.randi_range(1, 4):
				var vc2Side := vc2Pos + Vector2.from_angle(resRng.randf() * TAU) * fltCell * resRng.randf_range(0.2, 0.65)
				var fltSmall := fltSize * resRng.randf_range(0.28, 0.55)
				_splat_sphere(resData, fltFieldArray, Vector4(vc2Side.x, fltBase + fltHalfHeight * resRng.randf_range(0.4, 1.05), vc2Side.y, fltSmall * fltCell), fltBase, fltHalfHeight * resRng.randf_range(0.5, 0.85))
				intLumps += 1
		_set_progress("Laying the cloud sheet", float(intZ) / intCells)
		await _maybe_yield()
	print("[WebClouds]   sheet of %d lumps" % intLumps)


# --- Altocumulus: small flat puffs in wavy rows, gathered in patches.

func _lay_puff_rows(resData: WebCloudData, fltFieldArray: PackedFloat32Array) -> void:
	_set_progress("Laying the puffs", 0.0, true)
	var resRng := RandomNumberGenerator.new()
	resRng.seed = resData.intSeed
	var imgPatches := _gap_map(resData.intSeed + 31, 0.018)
	var intRows := roundi(resData.fltTileSize / 400.0)
	var intPerRow := roundi(resData.fltTileSize / 310.0)
	var intPuffs := 0
	for intRow in intRows:
		for intPuff in intPerRow:
			var vc2Share := Vector2((intPuff + 0.5 * (intRow % 2) + resRng.randf_range(-0.45, 0.45)) / intPerRow, (intRow + resRng.randf_range(-0.3, 0.3)) / intRows)
			# Rows bend; whole waves per tile, so they still join up at its edge.
			vc2Share.y += 0.022 * sin(vc2Share.x * TAU * 2.0 + 1.0) + 0.012 * sin(vc2Share.x * TAU * 5.0)
			var fltThere := _read_map(imgPatches, vc2Share)
			var fltFull := smoothstep(0.0, 0.3, fltThere - (1.0 - resData.fltCoverage))
			if fltFull <= 0.03:
				continue
			var vc2Pos := vc2Share * resData.fltTileSize
			var fltR := lerpf(130.0, 290.0, pow(resRng.randf(), 1.6)) * lerpf(0.55, 1.0, fltFull)
			var fltHalfHeight := fltR * resRng.randf_range(0.5, 0.68)
			var fltBase := resData.fltCumulusBase + resRng.randf() * resData.fltCumulusBaseVariation
			_splat_sphere(resData, fltFieldArray, Vector4(vc2Pos.x, fltBase + fltHalfHeight * 0.6, vc2Pos.y, fltR), fltBase, fltHalfHeight)
			intPuffs += 1
			# A lump or two beside it, so no puff is a plain ball.
			for intLump in resRng.randi_range(1, 2):
				var vc2Side := vc2Pos + Vector2.from_angle(resRng.randf() * TAU) * fltR * 0.7
				_splat_sphere(resData, fltFieldArray, Vector4(vc2Side.x, fltBase + fltHalfHeight * resRng.randf_range(0.5, 0.95), vc2Side.y, fltR * resRng.randf_range(0.45, 0.75)), fltBase, fltHalfHeight * 0.75)
		_set_progress("Laying the puffs", float(intRow) / intRows)
		await _maybe_yield()
	print("[WebClouds]   %d puffs in %d rows" % [intPuffs, intRows])


## Seamless 0..1 map that says where a layer is thick, thin or missing.
func _gap_map(intMapSeed: int, fltFrequency: float) -> Image:
	var resNoise := FastNoiseLite.new()
	resNoise.seed = intMapSeed
	resNoise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	resNoise.frequency = fltFrequency
	resNoise.fractal_octaves = 3
	return resNoise.get_seamless_image(128, 128)


func _read_map(imgMap: Image, vc2Share: Vector2) -> float:
	return imgMap.get_pixel(int(fposmod(vc2Share.x, 1.0) * 127.99), int(fposmod(vc2Share.y, 1.0) * 127.99)).r


## Adds one round blob: xyz = centre, w = radius. fltHalfHeight squashes it
## (0 = a ball). Nothing grows below fltBaseY.
func _splat_sphere(resData: WebCloudData, fltFieldArray: PackedFloat32Array, vc4Sphere: Vector4, fltBaseY: float, fltHalfHeight: float = 0.0) -> void:
	var vc3Voxel := resData.get_voxel_size()
	var fltR := vc4Sphere.w
	var intX0 := floori((vc4Sphere.x - fltR) / vc3Voxel.x)
	var intX1 := ceili((vc4Sphere.x + fltR) / vc3Voxel.x)
	var intZ0 := floori((vc4Sphere.z - fltR) / vc3Voxel.z)
	var intZ1 := ceili((vc4Sphere.z + fltR) / vc3Voxel.z)
	var fltTall := fltHalfHeight if fltHalfHeight > 0.0 else fltR
	var fltSquash := fltR / fltTall
	var intY0 := maxi(floori((maxf(vc4Sphere.y - fltTall, fltBaseY) - resData.fltCloudBottom) / vc3Voxel.y), 0)
	var intY1 := mini(ceili((vc4Sphere.y + fltTall - resData.fltCloudBottom) / vc3Voxel.y), resData.intSizeY - 1)
	var fltInvR := 1.0 / fltR
	for intZ in range(intZ0, intZ1 + 1):
		var fltDz := (intZ + 0.5) * vc3Voxel.z - vc4Sphere.z
		var intZw := posmod(intZ, resData.intSizeZ)
		for intY in range(intY0, intY1 + 1):
			var fltY := resData.fltCloudBottom + (intY + 0.5) * vc3Voxel.y
			if fltY < fltBaseY:
				continue
			var fltDy := (fltY - vc4Sphere.y) * fltSquash
			# Flat cloud base: fade in over one voxel above the base height.
			var fltBaseFade := minf((fltY - fltBaseY) / vc3Voxel.y, 1.0)
			var intRow := (intZw * resData.intSizeY + intY) * resData.intSizeX
			for intX in range(intX0, intX1 + 1):
				var fltDx := (intX + 0.5) * vc3Voxel.x - vc4Sphere.x
				var fltValue := (1.0 - sqrt(fltDx * fltDx + fltDy * fltDy + fltDz * fltDz) * fltInvR) * fltBaseFade
				if fltValue <= 0.0:
					continue
				var intIndex := intRow + posmod(intX, resData.intSizeX)
				if fltValue > fltFieldArray[intIndex]:
					fltFieldArray[intIndex] = fltValue


# ---------------------------------------------------------------------------
# Stage 2: thin mid-level deck
# ---------------------------------------------------------------------------

func _add_deck(resData: WebCloudData, fltFieldArray: PackedFloat32Array) -> void:
	if resData.fltDeckAmount <= 0.0:
		return
	_set_progress("Adding cloud deck", 0.0, true)
	var resNoise := FastNoiseLite.new()
	resNoise.seed = resData.intSeed + 101
	resNoise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	resNoise.frequency = 0.035
	resNoise.fractal_octaves = 4
	var imgDeck := resNoise.get_seamless_image(resData.intSizeX, resData.intSizeZ)
	var vc3Voxel := resData.get_voxel_size()
	var fltThreshold := 1.0 - resData.fltDeckAmount
	for intZ in resData.intSizeZ:
		for intX in resData.intSizeX:
			var fltCov := (imgDeck.get_pixel(intX, intZ).r - fltThreshold) / maxf(resData.fltDeckAmount, 0.01)
			if fltCov <= 0.0:
				continue
			var fltThick := resData.fltDeckThickness * clampf(fltCov * 1.5, 0.0, 1.0)
			var fltTop := resData.fltDeckBase + fltThick
			for intY in resData.intSizeY:
				var fltY := resData.fltCloudBottom + (intY + 0.5) * vc3Voxel.y
				var fltInside := minf(fltY - resData.fltDeckBase, fltTop - fltY)
				if fltInside <= -vc3Voxel.y:
					continue
				var fltValue := clampf(0.5 + fltInside / vc3Voxel.y, 0.0, 1.0) * clampf(fltCov * 2.0, 0.0, 0.7)
				var intIndex := (intZ * resData.intSizeY + intY) * resData.intSizeX + intX
				if fltValue > fltFieldArray[intIndex]:
					fltFieldArray[intIndex] = fltValue
		if intZ % 8 == 0:
			_set_progress("Adding cloud deck", float(intZ) / resData.intSizeZ)
			await _maybe_yield()


# ---------------------------------------------------------------------------
# Stage 3: signed distance field (exact EDT, Felzenszwalb & Huttenlocher)
# ---------------------------------------------------------------------------

func _build_sdf(resData: WebCloudData, fltFieldArray: PackedFloat32Array) -> void:
	var intCount := fltFieldArray.size()
	# Base density as stored (and as the shader sees it).
	var fltDensityArray := PackedFloat32Array()
	fltDensityArray.resize(intCount)
	for intIndex in intCount:
		fltDensityArray[intIndex] = clampf(fltFieldArray[intIndex] * 1.6, 0.0, 1.0)
		if intIndex & intYieldMask == 0:
			await _maybe_yield()

	# Conservative field: any density counts as cloud. Safe for sphere tracing
	# because the shader's noise only erodes the base shape, never grows it.
	var fltSkipArray := await _signed_distance(resData, fltDensityArray, 0.0, "skip SDF")
	# Visual field: the surface where the eroded cloud usually becomes visible.
	# CPU only (gameplay queries, placing things relative to clouds).
	var fltVisualArray := await _signed_distance(resData, fltDensityArray, resData.fltVisualThreshold, "visual SDF")

	_set_progress("Packing shape volume", 0.0, true)
	var intByteArray := PackedByteArray()
	intByteArray.resize(intCount * 2)
	var intVisualByteArray := PackedByteArray()
	intVisualByteArray.resize(intCount)
	for intIndex in intCount:
		intByteArray[intIndex * 2] = _encode_distance(fltSkipArray[intIndex], resData.fltSdfRange)
		intByteArray[intIndex * 2 + 1] = clampi(roundi(fltDensityArray[intIndex] * 255.0), 0, 255)
		intVisualByteArray[intIndex] = _encode_distance(fltVisualArray[intIndex], resData.fltSdfRange)
		if intIndex & intYieldMask == 0:
			_set_progress("Packing shape volume", float(intIndex) / intCount)
			await _maybe_yield()
	resData.intShapeByteArray = intByteArray
	resData.intVisualSdfByteArray = intVisualByteArray


func _encode_distance(fltSigned: float, fltRange: float) -> int:
	return clampi(roundi((clampf(fltSigned / fltRange, -1.0, 1.0) * 0.5 + 0.5) * 255.0), 0, 255)


## Signed distance (metres) to the surface density == fltThreshold: negative inside.
func _signed_distance(resData: WebCloudData, fltDensityArray: PackedFloat32Array, fltThreshold: float, strName: String) -> PackedFloat32Array:
	var intCount := fltDensityArray.size()
	var vc3Voxel := resData.get_voxel_size()
	# Squared distance to the nearest cloud voxel (outside) and to the nearest
	# clear voxel (inside).
	var fltOutsideArray := PackedFloat32Array()
	var fltInsideArray := PackedFloat32Array()
	fltOutsideArray.resize(intCount)
	fltInsideArray.resize(intCount)
	var intCloudVoxels := 0
	for intIndex in intCount:
		var bolCloud := fltDensityArray[intIndex] > fltThreshold
		fltOutsideArray[intIndex] = 0.0 if bolCloud else fltBig
		fltInsideArray[intIndex] = fltBig if bolCloud else 0.0
		if bolCloud:
			intCloudVoxels += 1
		if intIndex & intYieldMask == 0:
			await _maybe_yield()
	print("[WebClouds]   %s: %d cloud voxels of %d (%.1f%%)" % [strName, intCloudVoxels, intCount, 100.0 * intCloudVoxels / intCount])

	# Wrap padding only needs to reach as far as the stored distance range.
	var intPadX := mini(ceili(resData.fltSdfRange / vc3Voxel.x) + 1, resData.intSizeX)
	var intPadZ := mini(ceili(resData.fltSdfRange / vc3Voxel.z) + 1, resData.intSizeZ)
	var intPassIndex := 0
	for fltDistArray in [fltOutsideArray, fltInsideArray]:
		var strSide: String = "outside" if intPassIndex == 0 else "inside"
		var bolInsideField := intPassIndex == 1
		await _edt_pass(resData, fltDistArray, 0, intPadX, vc3Voxel.x, "%s %s: X pass" % [strName, strSide], bolInsideField)
		await _edt_pass(resData, fltDistArray, 2, intPadZ, vc3Voxel.z, "%s %s: Z pass" % [strName, strSide], bolInsideField)
		await _edt_pass(resData, fltDistArray, 1, 0, vc3Voxel.y, "%s %s: Y pass" % [strName, strSide], bolInsideField)
		intPassIndex += 1

	var fltSignedArray := PackedFloat32Array()
	fltSignedArray.resize(intCount)
	for intIndex in intCount:
		fltSignedArray[intIndex] = sqrt(fltOutsideArray[intIndex]) - sqrt(fltInsideArray[intIndex])
		if intIndex & intYieldMask == 0:
			await _maybe_yield()
	return fltSignedArray


## One separable EDT pass along an axis (0 = x, 1 = y, 2 = z) over every line.
## X and Z wrap (periodic tile) using intPad voxels of padding; Y does not wrap,
## and outside the slab counts as clear air (bolInsideField: the field measuring
## distance to clear air, so the virtual end voxels are features).
func _edt_pass(resData: WebCloudData, fltDistArray: PackedFloat32Array, intAxis: int, intPad: int, fltSpacing: float, strStageName: String, bolInsideField: bool) -> void:
	_set_progress(strStageName, 0.0, true)
	var intSizeArray := PackedInt32Array([resData.intSizeX, resData.intSizeY, resData.intSizeZ])
	var intStrideArray := PackedInt32Array([1, resData.intSizeX, resData.intSizeX * resData.intSizeY])
	var intN := intSizeArray[intAxis]
	var intStride := intStrideArray[intAxis]
	# The two other axes enumerate the lines.
	var intAxisA := 1 if intAxis == 0 else 0
	var intAxisB := 1 if intAxis == 2 else 2
	var intLineCount := intSizeArray[intAxisA] * intSizeArray[intAxisB]
	var bolWrap := intAxis != 1
	# Y lines get one virtual voxel at each end so the inside field sees the slab edge.
	var intEndPad := 1 if not bolWrap else 0
	var intLen := intN + 2 * (intPad if bolWrap else intEndPad)

	var fltLineArray := PackedFloat32Array()
	fltLineArray.resize(intLen)
	var fltOutArray := PackedFloat32Array()
	fltOutArray.resize(intLen)
	var intVArray := PackedInt32Array()
	intVArray.resize(intLen)
	var fltZArray := PackedFloat32Array()
	fltZArray.resize(intLen + 1)

	for intLine in intLineCount:
		var intA := intLine % intSizeArray[intAxisA]
		var intB := floori(float(intLine) / float(intSizeArray[intAxisA]))
		var intBase := intA * intStrideArray[intAxisA] + intB * intStrideArray[intAxisB]
		if bolWrap:
			for intJ in intLen:
				fltLineArray[intJ] = fltDistArray[intBase + posmod(intJ - intPad, intN) * intStride]
		else:
			fltLineArray[0] = 0.0 if bolInsideField else fltBig
			fltLineArray[intLen - 1] = 0.0 if bolInsideField else fltBig
			for intJ in intN:
				fltLineArray[intJ + 1] = fltDistArray[intBase + intJ * intStride]
		_edt_1d(fltLineArray, fltOutArray, intVArray, fltZArray, intLen, fltSpacing)
		var intOffset := intPad if bolWrap else intEndPad
		for intJ in intN:
			fltDistArray[intBase + intJ * intStride] = fltOutArray[intJ + intOffset]
		if intLine % 64 == 0:
			if bolCancel:
				return
			_set_progress(strStageName, float(intLine) / intLineCount)
			await _maybe_yield()


## 1D squared distance transform of sampled function fltIn (positions j * spacing).
func _edt_1d(fltInArray: PackedFloat32Array, fltOutArray: PackedFloat32Array, intVArray: PackedInt32Array, fltZArray: PackedFloat32Array, intN: int, fltSpacing: float) -> void:
	var intK := -1
	for intQ in intN:
		var fltFq := fltInArray[intQ]
		if fltFq >= fltBig:
			continue
		var fltQPos := intQ * fltSpacing
		if intK < 0:
			intK = 0
			intVArray[0] = intQ
			fltZArray[0] = -fltBig
			fltZArray[1] = fltBig
			continue
		var fltS := 0.0
		while true:
			var intVk := intVArray[intK]
			var fltVPos := intVk * fltSpacing
			fltS = ((fltFq + fltQPos * fltQPos) - (fltInArray[intVk] + fltVPos * fltVPos)) / (2.0 * (fltQPos - fltVPos))
			if fltS <= fltZArray[intK] and intK > 0:
				intK -= 1
			else:
				break
		if fltS <= fltZArray[intK]:
			# Only possible when intK == 0: the new parabola replaces the first one.
			intVArray[0] = intQ
			fltZArray[0] = -fltBig
			fltZArray[1] = fltBig
			continue
		intK += 1
		intVArray[intK] = intQ
		fltZArray[intK] = fltS
		fltZArray[intK + 1] = fltBig
	if intK < 0:
		for intQ in intN:
			fltOutArray[intQ] = fltBig
		return
	intK = 0
	for intQ in intN:
		var fltQPos := intQ * fltSpacing
		while fltZArray[intK + 1] < fltQPos:
			intK += 1
		var fltD := (intQ - intVArray[intK]) * fltSpacing
		fltOutArray[intQ] = fltD * fltD + fltInArray[intVArray[intK]]


# ---------------------------------------------------------------------------
# Stage 4: tileable detail noise
# ---------------------------------------------------------------------------

func _build_detail_noise(resData: WebCloudData) -> void:
	var intSize := resData.intDetailSize
	_set_progress("Detail noise: billows", 0.0, true)
	await _maybe_yield(true)
	var resNoise := FastNoiseLite.new()
	resNoise.seed = resData.intSeed + 7
	resNoise.noise_type = FastNoiseLite.TYPE_CELLULAR
	resNoise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	resNoise.fractal_type = FastNoiseLite.FRACTAL_FBM
	resNoise.fractal_octaves = 3
	resNoise.frequency = 4.0 / intSize
	resData.intDetailLowByteArray = _images_to_bytes(resNoise.get_seamless_image_3d(intSize, intSize, intSize, true, 0.15))

	_set_progress("Detail noise: wisps", 0.5, true)
	await _maybe_yield(true)
	resNoise.seed = resData.intSeed + 13
	resNoise.fractal_octaves = 2
	resNoise.frequency = 8.0 / intSize
	resData.intDetailHighByteArray = _images_to_bytes(resNoise.get_seamless_image_3d(intSize, intSize, intSize, true, 0.15))


func _images_to_bytes(resImageArray: Array) -> PackedByteArray:
	var intByteArray := PackedByteArray()
	for imgSlice: Image in resImageArray:
		if imgSlice.get_format() != Image.FORMAT_L8:
			imgSlice.convert(Image.FORMAT_L8)
		intByteArray.append_array(imgSlice.get_data())
	return intByteArray


# ---------------------------------------------------------------------------

func _set_progress(strNewStage: String, fltNewProgress: float, bolForceLog: bool = false) -> void:
	if strNewStage != strStage:
		_intStage += 1
	strStage = strNewStage
	fltProgress = fltNewProgress
	fltOverall = clampf((_intStage - 1 + fltProgress) / _intStageCount, fltOverall, 1.0)
	progress_changed.emit(strStage, fltProgress)
	var intNow := Time.get_ticks_msec()
	if bolForceLog or intNow - _intLastLogMsec > 1000:
		_intLastLogMsec = intNow
		print("[WebClouds]   %s... %d%%" % [strStage, roundi(fltProgress * 100.0)])


func _maybe_yield(bolForce: bool = false) -> void:
	if nodTree == null or intFrameBudgetMsec <= 0:
		return
	if bolForce or Time.get_ticks_msec() - _intLastYieldMsec >= intFrameBudgetMsec:
		await nodTree.process_frame
		_intLastYieldMsec = Time.get_ticks_msec()
