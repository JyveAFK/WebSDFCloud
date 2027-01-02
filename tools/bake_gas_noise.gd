extends SceneTree
## Bakes the puff pattern used by WebGasField:
## godot --headless --path . --script res://tools/bake_gas_noise.gd -- [seed]

const intSize := 64
const intCells := 6
const strPath := "res://web_gas/baked/web_gas_noise.res"


func _initialize() -> void:
	var strArgArray := OS.get_cmdline_user_args()
	var resRng := RandomNumberGenerator.new()
	resRng.seed = int(strArgArray[0]) if strArgArray.size() > 0 else 3
	var vc3PointArray := PackedVector3Array()
	for intIndex in intCells * intCells * intCells:
		vc3PointArray.append(Vector3(resRng.randf(), resRng.randf(), resRng.randf()) * 0.8 + Vector3.ONE * 0.1)
	var resNoise := WebGasNoise.new()
	resNoise.intSize = intSize
	var intByteArray := PackedByteArray()
	intByteArray.resize(intSize * intSize * intSize * 2)
	var intOut := 0
	for intZ in intSize:
		if intZ % 8 == 0:
			@warning_ignore("integer_division")
			print("[WebGas] Puff pattern %d%%" % (100 * intZ / intSize))
		for intY in intSize:
			for intX in intSize:
				var vc3P := (Vector3(intX, intY, intZ) + Vector3.ONE * 0.5) * intCells / intSize
				var vc3Cell := vc3P.floor()
				var fltNear := 9.0
				var fltNext := 9.0
				for intNeighbour in 27:
					@warning_ignore("integer_division")
					var vc3C := vc3Cell + Vector3(intNeighbour % 3 - 1, (intNeighbour / 3) % 3 - 1, intNeighbour / 9 - 1)
					var intPoint := (posmod(int(vc3C.z), intCells) * intCells + posmod(int(vc3C.y), intCells)) * intCells + posmod(int(vc3C.x), intCells)
					var fltD := vc3P.distance_squared_to(vc3C + vc3PointArray[intPoint])
					if fltD < fltNear:
						fltNext = fltNear
						fltNear = fltD
					elif fltD < fltNext:
						fltNext = fltD
				intByteArray[intOut] = roundi(clampf(1.0 - fltNear / 0.95, 0.0, 1.0) * 255.0)
				intByteArray[intOut + 1] = roundi(clampf((sqrt(fltNext) - sqrt(fltNear)) / 0.5, 0.0, 1.0) * 255.0)
				intOut += 2
	resNoise.intByteArray = intByteArray
	print("[WebGas] Saved %s (error %d)" % [strPath, ResourceSaver.save(resNoise, strPath, ResourceSaver.FLAG_COMPRESS)])
	quit()
