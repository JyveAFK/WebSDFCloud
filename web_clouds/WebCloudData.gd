class_name WebCloudData
extends Resource
## Baked cloud volume for WebClouds.
##
## One periodic tile of cloud shape (tiles endlessly in X and Z) stored as a
## small 3D texture: R = signed distance to the nearest cloud (for empty-space
## skipping and rough depth), G = base density. Plus two tileable detail noise
## volumes that erode the base shape in the shader.
##
## Everything is plain bytes so the resource saves, loads and exports to the web
## without needing Texture3D serialisation. Textures are rebuilt on load.

## CUMULUS: separate heaps and towers. STRATOCUMULUS: a low, lumpy sheet with
## gaps. ALTOCUMULUS: a high, thin field of small puffs in rows. CUMULONIMBUS:
## ordinary heaps with a few giant thunderclouds among them, 12 km tall.
enum CloudType { CUMULUS, STRATOCUMULUS, ALTOCUMULUS, CUMULONIMBUS }

## Kind of clouds to bake. Heights and sizes below must suit it: use make()
## to get a set that does.
@export var intType: CloudType = CloudType.CUMULUS
## Random seed for the cloud layout; change it and re-bake for a different sky.
@export var intSeed: int = 1

@export_group("Generation")
## 0..1, how much of the sky is covered by cumulus.
@export_range(0.0, 1.0) var fltCoverage: float = 0.55
## 0..1 chance that a cumulus cluster grows into a tall tower.
@export_range(0.0, 1.0) var fltTowerChance: float = 0.1
## 0..1 amount of the thin mid-level deck ("between the layers").
@export_range(0.0, 1.0) var fltDeckAmount: float = 0.3
## Cumulus base height (world Y, metres) and random variation above it.
@export var fltCumulusBase: float = 1000.0
## Random variation of the cumulus base above fltCumulusBase (metres).
@export var fltCumulusBaseVariation: float = 400.0
## Mid-level deck base height and maximum thickness (metres).
@export var fltDeckBase: float = 3400.0
## Maximum thickness of the mid-level deck (metres).
@export var fltDeckThickness: float = 450.0

## Giant thunderclouds in one tile (CUMULONIMBUS only), and the height of the
## flat anvils they spread into.
@export_range(0, 8) var intGiantCount: int = 0
@export var fltAnvilHeight: float = 11200.0

@export_group("Shape volume")
## Voxel counts of the shape volume (X and Z are horizontal and wrap).
@export var intSizeX: int = 128
## Voxel count of the shape volume vertically.
@export var intSizeY: int = 48
## Voxel count of the shape volume along Z (wraps).
@export var intSizeZ: int = 128
## World size of one tile in metres (X and Z).
@export var fltTileSize: float = 20000.0
## Cloud slab, world Y in metres.
@export var fltCloudBottom: float = 600.0
## Top of the cloud slab, world Y in metres.
@export var fltCloudTop: float = 6600.0
## Distances are stored in R8 covering -range..+range metres.
@export var fltSdfRange: float = 2500.0
## RG8 bytes, x fastest, then y, then z.
@export var intShapeByteArray: PackedByteArray
## Base density above which the eroded cloud is usually visible (about half the
## renderer's fltErosion). Used for the CPU-only "visual" distance field.
@export_range(0.0, 1.0) var fltVisualThreshold: float = 0.3
## R8 signed distance to the visual surface (CPU only, same layout and range).
@export var intVisualSdfByteArray: PackedByteArray

## Top-down storm map (see WebCloudWeather). Empty in older bakes: made on load.
@export var intWeatherByteArray: PackedByteArray
## Metres of full-density cloud above one spot that count as 1 in that map.
@export var fltMostWater: float = 6000.0

@export_group("Drawing")
## The renderer multiplies its detail scale and its step length by these:
## small, thin clouds need finer detail and shorter steps.
@export var fltDetailFactor: float = 1.0
@export var fltStepFactor: float = 1.0
## Size of the lumps against ordinary cumulus, for shading them.
@export var fltShadeScale: float = 1.0
## And how much detail eats into the shape, for clouds made of small lumps.
@export var fltErosionFactor: float = 1.0

@export_group("Detail noise")
## Voxels along each side of the two detail noise cubes.
@export var intDetailSize: int = 64
## L8 bytes for the low-frequency (billow) noise.
@export var intDetailLowByteArray: PackedByteArray
## L8 bytes for the high-frequency (wisp) noise.
@export var intDetailHighByteArray: PackedByteArray

## Set in a scaled copy: how much larger it is, and the data it was made from,
## which keeps the textures.
var fltScale: float = 1.0
var resSource: WebCloudData

var resShapeTexture: ImageTexture3D
var resDetailLowTexture: ImageTexture3D
var resDetailHighTexture: ImageTexture3D
var resWeatherTexture: ImageTexture


## New, unbaked data with settings that suit a type of cloud.
static func make(intCloudType: CloudType, intNewSeed: int = 1) -> WebCloudData:
	var resData := WebCloudData.new()
	resData.intType = intCloudType
	resData.intSeed = intNewSeed
	match intCloudType:
		CloudType.STRATOCUMULUS:
			resData.fltCoverage = 0.8
			resData.fltTileSize = 16000.0
			resData.fltCloudBottom = 700.0
			resData.fltCloudTop = 2000.0
			resData.intSizeY = 32
			resData.fltCumulusBase = 860.0
			resData.fltCumulusBaseVariation = 160.0
			resData.fltSdfRange = 1500.0
			resData.fltDetailFactor = 1.7
			resData.fltStepFactor = 0.65
			resData.fltErosionFactor = 0.9
			resData.fltShadeScale = 0.45
		CloudType.ALTOCUMULUS:
			resData.fltCoverage = 0.68
			resData.fltTileSize = 10000.0
			resData.fltCloudBottom = 4200.0
			resData.fltCloudTop = 4900.0
			resData.intSizeX = 160
			resData.intSizeZ = 160
			resData.intSizeY = 16
			resData.fltCumulusBase = 4420.0
			resData.fltCumulusBaseVariation = 40.0
			resData.fltSdfRange = 1000.0
			resData.fltDetailFactor = 3.2
			resData.fltStepFactor = 0.4
			resData.fltErosionFactor = 0.95
			resData.fltShadeScale = 0.25
		CloudType.CUMULONIMBUS:
			resData.fltCoverage = 0.36
			resData.fltTowerChance = 0.04
			resData.fltDeckAmount = 0.18
			resData.intGiantCount = 3
			resData.fltTileSize = 40000.0
			resData.fltCloudTop = 13400.0
			resData.intSizeX = 192
			resData.intSizeZ = 192
			resData.intSizeY = 72
			resData.fltSdfRange = 4000.0
			resData.fltMostWater = 13000.0
			resData.fltDetailFactor = 0.65
			resData.fltShadeScale = 1.4
	return resData


## The same clouds at another size, for WebCloudRenderer.fltCloudScale. Shares the bytes and textures, so it is made
## at once. Everything grows from the height of the cloud bases.
func get_scaled(fltSize: float) -> WebCloudData:
	if is_equal_approx(fltSize, 1.0):
		return self
	var resBig := WebCloudData.new()
	for dicProperty in get_property_list():
		if dicProperty["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE and dicProperty["usage"] & PROPERTY_USAGE_STORAGE:
			resBig.set(dicProperty["name"], get(dicProperty["name"]))
	resBig.fltScale = fltSize
	resBig.resSource = self
	for strName: String in ["fltTileSize", "fltSdfRange", "fltCumulusBaseVariation", "fltDeckThickness", "fltMostWater", "fltShadeScale"]:
		resBig.set(strName, get(strName) * fltSize)
	for strName: String in ["fltCloudBottom", "fltCloudTop", "fltDeckBase", "fltAnvilHeight"]:
		resBig.set(strName, fltCumulusBase + (get(strName) - fltCumulusBase) * fltSize)
	resBig.fltDetailFactor = fltDetailFactor * pow(fltSize, -0.65)
	resBig.fltStepFactor = fltStepFactor * sqrt(fltSize)
	return resBig


func is_baked() -> bool:
	return intShapeByteArray.size() == intSizeX * intSizeY * intSizeZ * 2 \
		and intDetailLowByteArray.size() == intDetailSize * intDetailSize * intDetailSize


func get_voxel_size() -> Vector3:
	return Vector3(fltTileSize / intSizeX, (fltCloudTop - fltCloudBottom) / intSizeY, fltTileSize / intSizeZ)


## Safety margin for sphere tracing: about one voxel diagonal (trilinear filtering
## can spread density up to one voxel past the baked surface) plus R8 rounding.
func get_sdf_margin() -> float:
	return get_voxel_size().length() * 0.9 + fltSdfRange / 127.0


## Builds (or returns cached) GPU textures.
func get_shape_texture() -> ImageTexture3D:
	if resSource != null:
		return resSource.get_shape_texture()
	if resShapeTexture == null:
		resShapeTexture = _build_texture_3d(intShapeByteArray, intSizeX, intSizeY, intSizeZ, Image.FORMAT_RG8, 2)
	return resShapeTexture


func get_detail_low_texture() -> ImageTexture3D:
	if resSource != null:
		return resSource.get_detail_low_texture()
	if resDetailLowTexture == null:
		resDetailLowTexture = _build_texture_3d(intDetailLowByteArray, intDetailSize, intDetailSize, intDetailSize, Image.FORMAT_L8, 1)
	return resDetailLowTexture


func get_detail_high_texture() -> ImageTexture3D:
	if resSource != null:
		return resSource.get_detail_high_texture()
	if resDetailHighTexture == null:
		resDetailHighTexture = _build_texture_3d(intDetailHighByteArray, intDetailSize, intDetailSize, intDetailSize, Image.FORMAT_L8, 1)
	return resDetailHighTexture


func get_weather_bytes() -> PackedByteArray:
	if resSource != null:
		return resSource.get_weather_bytes()
	if intWeatherByteArray.size() != intSizeX * intSizeZ * 4:
		intWeatherByteArray = WebCloudWeather.make(self)
	return intWeatherByteArray


func get_weather_texture() -> ImageTexture:
	if resSource != null:
		return resSource.get_weather_texture()
	if resWeatherTexture == null:
		resWeatherTexture = ImageTexture.create_from_image(Image.create_from_data(intSizeX, intSizeZ, false, Image.FORMAT_RGBA8, get_weather_bytes()))
	return resWeatherTexture


func _build_texture_3d(intByteArray: PackedByteArray, intWidth: int, intHeight: int, intDepth: int, intFormat: int, intChannels: int) -> ImageTexture3D:
	var intSliceBytes := intWidth * intHeight * intChannels
	var resImageArray: Array[Image] = []
	for intSlice in intDepth:
		var intStart := intSlice * intSliceBytes
		resImageArray.append(Image.create_from_data(intWidth, intHeight, false, intFormat, intByteArray.slice(intStart, intStart + intSliceBytes)))
	var resTexture := ImageTexture3D.new()
	var intError := resTexture.create(intFormat, intWidth, intHeight, intDepth, false, resImageArray)
	if intError != OK:
		push_error("WebCloudData: could not create 3D texture (error %d)" % intError)
	return resTexture


# ---------------------------------------------------------------------------
# CPU queries for gameplay (rough, base shape only, no detail erosion).
# ---------------------------------------------------------------------------

## Signed distance in metres to the nearest visible cloud surface: negative
## inside. Pass bolConservative = true for the (larger) skip boundary instead.
func get_signed_distance(vc3WorldPos: Vector3, bolConservative: bool = false) -> float:
	var bolVisual := not bolConservative and intVisualSdfByteArray.size() * 2 == intShapeByteArray.size()
	var fltRaw := _sample_bytes(intVisualSdfByteArray, 1, 0, vc3WorldPos) if bolVisual else _sample_bytes(intShapeByteArray, 2, 0, vc3WorldPos)
	var fltSampled := (fltRaw * 2.0 - 1.0) * fltSdfRange
	var fltOutsideSlab := maxf(fltCloudBottom - vc3WorldPos.y, vc3WorldPos.y - fltCloudTop)
	if fltOutsideSlab > 0.0:
		# Above or below the slab: combine the vertical gap with the distance
		# measured at the slab edge (exact for a point straight over the edge).
		var fltSide := maxf(fltSampled, 0.0)
		return sqrt(fltOutsideSlab * fltOutsideSlab + fltSide * fltSide)
	return fltSampled


## Rough visible density 0..1 (0 = clear air), matching the visual surface.
func get_density(vc3WorldPos: Vector3) -> float:
	if vc3WorldPos.y < fltCloudBottom or vc3WorldPos.y > fltCloudTop:
		return 0.0
	var fltBase := _sample_bytes(intShapeByteArray, 2, 1, vc3WorldPos)
	return clampf((fltBase - fltVisualThreshold) / maxf(1.0 - fltVisualThreshold, 0.01), 0.0, 1.0)


## Trilinear sample of one channel of a byte volume, wrapping in X/Z and clamping in Y.
func _sample_bytes(intByteArray: PackedByteArray, intChannels: int, intChannel: int, vc3WorldPos: Vector3) -> float:
	if intByteArray.is_empty():
		return 0.0 if intChannel == 1 else 1.0
	var vc3Voxel := get_voxel_size()
	var fltX := vc3WorldPos.x / vc3Voxel.x - 0.5
	var fltY := clampf((vc3WorldPos.y - fltCloudBottom) / vc3Voxel.y - 0.5, 0.0, intSizeY - 1.0)
	var fltZ := vc3WorldPos.z / vc3Voxel.z - 0.5
	var intX0 := floori(fltX)
	var intY0 := floori(fltY)
	var intZ0 := floori(fltZ)
	var fltFx := fltX - intX0
	var fltFy := fltY - intY0
	var fltFz := fltZ - intZ0
	var fltResult := 0.0
	for intCorner in 8:
		var intDx := intCorner & 1
		var intDy := (intCorner >> 1) & 1
		var intDz := (intCorner >> 2) & 1
		var intXi := posmod(intX0 + intDx, intSizeX)
		var intYi := mini(intY0 + intDy, intSizeY - 1)
		var intZi := posmod(intZ0 + intDz, intSizeZ)
		var fltWeight := (fltFx if intDx == 1 else 1.0 - fltFx) * (fltFy if intDy == 1 else 1.0 - fltFy) * (fltFz if intDz == 1 else 1.0 - fltFz)
		fltResult += fltWeight * intByteArray[((intZi * intSizeY + intYi) * intSizeX + intXi) * intChannels + intChannel] / 255.0
	return fltResult
