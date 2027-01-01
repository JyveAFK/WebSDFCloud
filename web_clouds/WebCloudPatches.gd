class_name WebCloudPatches
extends RefCounted
## The CPU side of the "no repeat" option: the same patches as
## web_cloud_shape.gdshaderinc, for gameplay queries. Keep the two in step.

## Patch size and overlap as shares of the tile.
const fltSizeShare := 0.6
const fltBlendShare := 0.035


static func get_patch_size(resData: WebCloudData) -> float:
	return resData.fltTileSize * fltSizeShare


static func get_patch_blend(resData: WebCloudData) -> float:
	return resData.fltTileSize * fltBlendShare


static func set_uniforms(resMaterial: ShaderMaterial, resData: WebCloudData, vc3WorldOffset: Vector3) -> void:
	var fltSize := get_patch_size(resData)
	var vc2iBase := Vector2i(floori(vc3WorldOffset.x / fltSize), floori(vc3WorldOffset.z / fltSize))
	resMaterial.set_shader_parameter("fltPatchSize", fltSize)
	resMaterial.set_shader_parameter("fltPatchBlend", get_patch_blend(resData))
	resMaterial.set_shader_parameter("vc2iPatchBase", vc2iBase)
	resMaterial.set_shader_parameter("vc2PatchOffset", Vector2(fposmod(vc3WorldOffset.x, fltSize), fposmod(vc3WorldOffset.z, fltSize)))


## x = signed distance to visible cloud, y = visible density, at a cloud-space
## position (scene position + floating-origin offset).
static func sample(resData: WebCloudData, vc3WorldPos: Vector3) -> Vector2:
	var fltSize := get_patch_size(resData)
	var fltBlend := get_patch_blend(resData)
	var vc2Flat := Vector2(vc3WorldPos.x, vc3WorldPos.z)
	var vc2Wave := Vector2(fposmod(vc2Flat.y / fltSize + 0.11, 1.0), fposmod(vc2Flat.x / fltSize + 0.33, 1.0)) * 2.0 - Vector2.ONE
	var vc2Wavy := vc2Flat + 0.28 * fltSize * vc2Wave * (Vector2.ONE - vc2Wave.abs())
	var vc2iPatch := Vector2i((vc2Wavy / fltSize).floor())
	var vc2In := vc2Wavy - Vector2(vc2iPatch) * fltSize
	var vc2iSide := Vector2i(1 if vc2In.x > fltSize * 0.5 else -1, 1 if vc2In.y > fltSize * 0.5 else -1)
	var vc2Edge := vc2In.min(Vector2.ONE * fltSize - vc2In)
	var fltDistance := 1.0e9
	var fltDensity := 0.0
	for intI in 4:
		var bolX := intI & 1 == 1
		var bolZ := intI & 2 == 2
		var fltWeight := smoothstep(-fltBlend, fltBlend * 0.5, -vc2Edge.x if bolX else vc2Edge.x) * smoothstep(-fltBlend, fltBlend * 0.5, -vc2Edge.y if bolZ else vc2Edge.y)
		if fltWeight <= 0.0:
			continue
		var vc2iOther := vc2iPatch + Vector2i(vc2iSide.x if bolX else 0, vc2iSide.y if bolZ else 0)
		var vc2Uv := _patch_uv(resData, vc2iOther, vc2Flat - Vector2(vc2iOther) * fltSize)
		var vc3Tile := Vector3(vc2Uv.x, vc3WorldPos.y, vc2Uv.y)
		# Thinned cloud near a border shrinks: count its surface as further away.
		fltDistance = minf(fltDistance, resData.get_signed_distance(vc3Tile) + (1.0 - fltWeight) * 300.0)
		fltDensity = maxf(fltDensity, resData.get_density(vc3Tile) * fltWeight)
	return Vector2(fltDistance, fltDensity)


## The storm map (see WebCloudWeather) at a cloud-space X/Z position. Near a
## border it takes the patch it is in, where the shader blends the two.
static func sample_weather(resData: WebCloudData, vc2World: Vector2) -> Color:
	var fltSize := get_patch_size(resData)
	var vc2Wave := Vector2(fposmod(vc2World.y / fltSize + 0.11, 1.0), fposmod(vc2World.x / fltSize + 0.33, 1.0)) * 2.0 - Vector2.ONE
	var vc2iPatch := Vector2i(((vc2World + 0.28 * fltSize * vc2Wave * (Vector2.ONE - vc2Wave.abs())) / fltSize).floor())
	return WebCloudWeather.sample(resData, _patch_uv(resData, vc2iPatch, vc2World - Vector2(vc2iPatch) * fltSize))


## Position in the tile (metres) for a place in a patch.
static func _patch_uv(resData: WebCloudData, vc2iPatch: Vector2i, vc2Rel: Vector2) -> Vector2:
	var intHash := (vc2iPatch.x * 374761393 + vc2iPatch.y * 668265263 + 144665) & 0xFFFFFFFF
	intHash = ((intHash ^ (intHash >> 13)) * 1274126177) & 0xFFFFFFFF
	intHash ^= intHash >> 16
	var vc2Shift := Vector2(intHash & 4095, (intHash >> 12) & 4095) / 4096.0
	if intHash & 0x1000000:
		vc2Rel = Vector2(vc2Rel.y, -vc2Rel.x)
	if intHash & 0x2000000:
		vc2Rel = -vc2Rel
	if intHash & 0x4000000:
		vc2Rel.x = -vc2Rel.x
	return vc2Rel + vc2Shift * resData.fltTileSize
