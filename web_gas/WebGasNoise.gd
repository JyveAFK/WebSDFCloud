class_name WebGasNoise
extends Resource
## Tileable puff pattern for WebGasField, as plain bytes (safe for web exports).
## R = round domes that meet in creases, G = distance from the nearest crease.
## Made by tools/bake_gas_noise.gd.

@export var intSize: int = 64
@export var intByteArray: PackedByteArray

var _resTexture: ImageTexture3D


func get_texture() -> ImageTexture3D:
	if _resTexture == null:
		var resImageArray: Array[Image] = []
		var intSlice := intSize * intSize * 2
		for intZ in intSize:
			resImageArray.append(Image.create_from_data(intSize, intSize, false, Image.FORMAT_RG8, intByteArray.slice(intZ * intSlice, (intZ + 1) * intSlice)))
		_resTexture = ImageTexture3D.new()
		_resTexture.create(Image.FORMAT_RG8, intSize, intSize, intSize, false, resImageArray)
	return _resTexture
