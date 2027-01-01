class_name WebCloudWeather
extends RefCounted
## Works out which clouds are storms: a top-down map of one cloud tile, made
## from its baked shape. Saved with the bake; older bakes get it made on load.
##
## Each pixel (RGBA8) is one column of sky:
##   R = cloud in the column, square root of its share of fltMostWater
##   G = storm rank of the cloud group it belongs to, 1 = first to rain.
##       Below 0.1 = never rains (clear sky, or only the thin high deck)
##   B = as R, averaged over about a kilometre (how dark it is underneath)
##   A = height of the cloud base, 0..1 from the slab's bottom to get_rain_top()

## Metres of full-density cloud above one spot that count as 1 in the map.
const fltMostWater := 6000.0
## Groups form around peaks of the cloud map averaged over this far (metres).
const fltGroupRadius := 900.0
const fltLowestRank := 0.12


## Highest place rain starts from: clouds with a higher base do not rain.
static func get_rain_top(resData: WebCloudData) -> float:
	return minf(resData.fltCumulusBase + resData.fltCumulusBaseVariation + 400.0, resData.fltCloudTop)


static func make(resData: WebCloudData) -> PackedByteArray:
	var intStartMsec := Time.get_ticks_msec()
	var intSizeX := resData.intSizeX
	var intSizeY := resData.intSizeY
	var intSizeZ := resData.intSizeZ
	var intCount := intSizeX * intSizeZ
	var vc3Voxel := resData.get_voxel_size()
	var fltRainTop := get_rain_top(resData)
	var intByteArray := resData.intShapeByteArray
	var fltWaterArray := PackedFloat32Array()
	var fltLowArray := PackedFloat32Array()   # water of columns that can rain
	var fltBaseArray := PackedFloat32Array()
	fltWaterArray.resize(intCount)
	fltLowArray.resize(intCount)
	fltBaseArray.resize(intCount)
	var fltDefaultBase := resData.fltCumulusBase + resData.fltCumulusBaseVariation * 0.5
	var fltPerByte := vc3Voxel.y / 255.0
	for intZ in intSizeZ:
		for intX in intSizeX:
			var intSum := 0
			var intFirst := -1
			var intIndex := (intZ * intSizeY * intSizeX + intX) * 2 + 1
			for intY in intSizeY:
				var intDensity := intByteArray[intIndex]
				if intDensity > 0:
					intSum += intDensity
					if intFirst < 0 and intDensity > 40:
						intFirst = intY
				intIndex += intSizeX * 2
			var intColumn := intZ * intSizeX + intX
			var fltBase := resData.fltCloudBottom + intFirst * vc3Voxel.y
			fltWaterArray[intColumn] = intSum * fltPerByte
			var bolLow := intFirst >= 0 and fltBase < fltRainTop
			fltLowArray[intColumn] = fltWaterArray[intColumn] if bolLow else 0.0
			fltBaseArray[intColumn] = fltBase if bolLow else fltDefaultBase

	var intRadius := maxi(roundi(fltGroupRadius / vc3Voxel.x), 1)
	var fltWideArray := _blur(_blur(fltWaterArray, intSizeX, intSizeZ, intRadius), intSizeX, intSizeZ, maxi(intRadius >> 1, 1))
	var fltGroupArray := _blur(_blur(fltLowArray, intSizeX, intSizeZ, intRadius), intSizeX, intSizeZ, intRadius)
	fltBaseArray = _blur(fltBaseArray, intSizeX, intSizeZ, 2)

	# Every column belongs to the peak it reaches by always stepping uphill.
	var intPeakArray := PackedInt32Array()
	intPeakArray.resize(intCount)
	for intZ in intSizeZ:
		for intX in intSizeX:
			var intBest := intZ * intSizeX + intX
			var fltBest := fltGroupArray[intBest]
			for intDz in range(-1, 2):
				for intDx in range(-1, 2):
					var intOther := posmod(intZ + intDz, intSizeZ) * intSizeX + posmod(intX + intDx, intSizeX)
					if fltGroupArray[intOther] > fltBest:
						fltBest = fltGroupArray[intOther]
						intBest = intOther
			intPeakArray[intZ * intSizeX + intX] = intBest
	var dicCloudArea := {}  # peak -> columns with real cloud in them
	var intCloudy := 0
	for intColumn in intCount:
		var intPeak := intColumn
		while intPeakArray[intPeak] != intPeak:
			intPeak = intPeakArray[intPeak]
		intPeakArray[intColumn] = intPeak
		if fltLowArray[intColumn] > 150.0 * resData.fltShadeScale:
			dicCloudArea[intPeak] = int(dicCloudArea.get(intPeak, 0)) + 1
			intCloudy += 1
	# Biggest first. Ranks are spaced by area, so the same turn of the cover dial
	# always sets off about the same amount of cloud.
	var intOrderArray: Array = dicCloudArea.keys()
	intOrderArray.sort_custom(func(intA: int, intB: int) -> bool: return fltGroupArray[intA] > fltGroupArray[intB])
	var dicRank := {}
	var intBigger := 0
	for intPeak: int in intOrderArray:
		dicRank[intPeak] = lerpf(1.0, fltLowestRank, float(intBigger) / maxi(intCloudy, 1))
		intBigger += int(dicCloudArea[intPeak])
	var fltRankArray := PackedFloat32Array()
	fltRankArray.resize(intCount)
	for intColumn in intCount:
		fltRankArray[intColumn] = dicRank.get(intPeakArray[intColumn], 0.0)
	fltRankArray = _blur(_blur(fltRankArray, intSizeX, intSizeZ, 2), intSizeX, intSizeZ, 1)
	var fltCoreArray := _blur(fltWaterArray, intSizeX, intSizeZ, 1)

	var intMapByteArray := PackedByteArray()
	intMapByteArray.resize(intCount * 4)
	for intColumn in intCount:
		var intOut := intColumn * 4
		intMapByteArray[intOut] = roundi(sqrt(clampf(fltCoreArray[intColumn] / fltMostWater, 0.0, 1.0)) * 255.0)
		intMapByteArray[intOut + 1] = roundi(clampf(fltRankArray[intColumn], 0.0, 1.0) * 255.0)
		intMapByteArray[intOut + 2] = roundi(sqrt(clampf(fltWideArray[intColumn] / fltMostWater, 0.0, 1.0)) * 255.0)
		intMapByteArray[intOut + 3] = roundi(clampf((fltBaseArray[intColumn] - resData.fltCloudBottom) / maxf(fltRainTop - resData.fltCloudBottom, 1.0), 0.0, 1.0) * 255.0)
	print("[WebClouds] Storm ranks: %d cloud groups, %.0f%% of the sky has cloud that can rain (%d ms)" % [intOrderArray.size(), 100.0 * intCloudy / intCount, Time.get_ticks_msec() - intStartMsec])
	return intMapByteArray


## Box blur that wraps round the tile.
static func _blur(fltInArray: PackedFloat32Array, intSizeX: int, intSizeZ: int, intRadius: int) -> PackedFloat32Array:
	var fltShare := 1.0 / (intRadius * 2 + 1)
	var fltHalfArray := PackedFloat32Array()
	var fltOutArray := PackedFloat32Array()
	fltHalfArray.resize(fltInArray.size())
	fltOutArray.resize(fltInArray.size())
	for intZ in intSizeZ:
		var intRow := intZ * intSizeX
		var fltSum := 0.0
		for intX in range(-intRadius, intRadius + 1):
			fltSum += fltInArray[intRow + posmod(intX, intSizeX)]
		for intX in intSizeX:
			fltHalfArray[intRow + intX] = fltSum * fltShare
			fltSum += fltInArray[intRow + posmod(intX + intRadius + 1, intSizeX)] - fltInArray[intRow + posmod(intX - intRadius, intSizeX)]
	for intX in intSizeX:
		var fltSum := 0.0
		for intZ in range(-intRadius, intRadius + 1):
			fltSum += fltHalfArray[posmod(intZ, intSizeZ) * intSizeX + intX]
		for intZ in intSizeZ:
			fltOutArray[intZ * intSizeX + intX] = fltSum * fltShare
			fltSum += fltHalfArray[posmod(intZ + intRadius + 1, intSizeZ) * intSizeX + intX] - fltHalfArray[posmod(intZ - intRadius, intSizeZ) * intSizeX + intX]
	return fltOutArray


## How much of its group's strength a storm has at one spot: full under the
## thick of the cloud, none under its thin edges. Thin kinds of cloud need less.
## Keep in step with web_cloud_rain_map.gdshader.
static func get_core(resData: WebCloudData, colMap: Color) -> float:
	var fltWater := colMap.r * colMap.r * fltMostWater / resData.fltShadeScale
	var fltWide := colMap.b * colMap.b * fltMostWater / resData.fltShadeScale
	return smoothstep(60.0, 1300.0, lerpf(fltWater, fltWide, 0.6)) * smoothstep(20.0, 300.0, fltWater)


## The map at a place in the tile (metres), smoothed like the shader reads it.
static func sample(resData: WebCloudData, vc2Tile: Vector2) -> Color:
	var intByteArray := resData.get_weather_bytes()
	var fltX := vc2Tile.x / resData.fltTileSize * resData.intSizeX - 0.5
	var fltZ := vc2Tile.y / resData.fltTileSize * resData.intSizeZ - 0.5
	var colSum := Color(0.0, 0.0, 0.0, 0.0)
	for intCorner in 4:
		var intDx := intCorner & 1
		var intDz := intCorner >> 1
		var fltWeight := absf(1.0 - intDx - (fltX - floorf(fltX))) * absf(1.0 - intDz - (fltZ - floorf(fltZ)))
		var intAt := (posmod(floori(fltZ) + intDz, resData.intSizeZ) * resData.intSizeX + posmod(floori(fltX) + intDx, resData.intSizeX)) * 4
		colSum += Color8(intByteArray[intAt], intByteArray[intAt + 1], intByteArray[intAt + 2], intByteArray[intAt + 3]) * fltWeight
	return colSum
