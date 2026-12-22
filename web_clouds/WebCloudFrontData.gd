class_name WebCloudFrontData
extends WebCloudData
## Baked shape of one dust / fog front (a storm wall): a single box that does
## NOT repeat, unlike the cloud tile in WebCloudData.
##
## Stored the same way (R = signed distance, G = base density). The box is
## fltTileSize wide (X, along the wall), fltDepth deep (Z) and reaches from
## fltCloudBottom to fltCloudTop. In the front's own space the wall's leading
## face stands near z = 0 at the centre, faces -Z, and y = 0 is the ground.
## Detail noise comes from the renderer's WebCloudData, so none is stored here.

@export_group("Front")
## Height of the wall at its leading edge (metres).
@export var fltWallHeight: float = 2000.0
## Height of the dust layer trailing behind the wall (metres).
@export var fltLayerHeight: float = 450.0
## Distance behind the leading edge over which the wall drops to the layer (metres).
@export var fltSlopeLength: float = 2600.0
## How far the two ends of the wall are swept back (metres).
@export var fltCurve: float = 1500.0
## Size of the bulges on the leading face (metres, radius).
@export var fltBulgeSize: float = 420.0
## Box depth in metres (Z).
@export var fltDepth: float = 7000.0
## Empty room kept in front of the leading edge for bulges (metres).
@export var fltFrontMargin: float = 1000.0


func _init() -> void:
	intSizeX = 128
	intSizeY = 44
	intSizeZ = 64
	fltTileSize = 16000.0
	# Reaches below y = 0 so uneven ground never shows a gap under the wall.
	fltCloudBottom = -200.0
	fltCloudTop = 2700.0
	fltSdfRange = 1500.0


## Hide the inherited settings that only mean something for the cloud tile.
func _validate_property(dicProperty: Dictionary) -> void:
	if dicProperty["name"] in ["fltCoverage", "fltTowerChance", "fltDeckAmount", "fltCumulusBase", "fltCumulusBaseVariation", "fltDeckBase", "fltDeckThickness", "intDetailSize", "intDetailLowByteArray", "intDetailHighByteArray"]:
		dicProperty["usage"] = PROPERTY_USAGE_NONE


func is_baked() -> bool:
	return intShapeByteArray.size() == intSizeX * intSizeY * intSizeZ * 2


func get_voxel_size() -> Vector3:
	return Vector3(fltTileSize / intSizeX, (fltCloudTop - fltCloudBottom) / intSizeY, fltDepth / intSizeZ)


## Lowest corner of the box in the front's own space.
func get_box_min() -> Vector3:
	return Vector3(-fltTileSize * 0.5, fltCloudBottom, -fltFrontMargin)


func get_box_size() -> Vector3:
	return Vector3(fltTileSize, fltCloudTop - fltCloudBottom, fltDepth)


## True if two fronts share a box and voxel layout, so one can morph into the other.
func is_compatible_with(resOther: WebCloudFrontData) -> bool:
	return resOther != null and get_box_min().is_equal_approx(resOther.get_box_min()) \
		and get_box_size().is_equal_approx(resOther.get_box_size()) and is_equal_approx(fltSdfRange, resOther.fltSdfRange)


## Signed distance (metres) from a point in the front's own space. Outside the
## box this combines the gap to the box with the distance stored at its edge.
func get_signed_distance(vc3LocalPos: Vector3, bolConservative: bool = false) -> float:
	var vc3BoxMin := get_box_min()
	var vc3Clamped := vc3LocalPos.clamp(vc3BoxMin, vc3BoxMin + get_box_size())
	var fltInBox := super.get_signed_distance(_to_volume(vc3Clamped), bolConservative)
	var fltGap := vc3LocalPos.distance_to(vc3Clamped)
	if fltGap <= 0.0:
		return fltInBox
	return maxf(fltGap, fltInBox)


func get_density(vc3LocalPos: Vector3) -> float:
	if not AABB(get_box_min(), get_box_size()).has_point(vc3LocalPos):
		return 0.0
	return super.get_density(_to_volume(vc3LocalPos))


## Front space to the 0..size X/Z space the shared sampler expects (kept half a
## voxel inside, because that sampler wraps and this box must not).
func _to_volume(vc3LocalPos: Vector3) -> Vector3:
	var vc3Voxel := get_voxel_size()
	return Vector3(
		clampf(vc3LocalPos.x + fltTileSize * 0.5, vc3Voxel.x * 0.5, fltTileSize - vc3Voxel.x * 0.51),
		vc3LocalPos.y,
		clampf(vc3LocalPos.z + fltFrontMargin, vc3Voxel.z * 0.5, fltDepth - vc3Voxel.z * 0.51))
