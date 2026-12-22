extends SceneTree
## Offline bake: godot --headless --path <project> --script res://tools/bake_clouds.gd -- [seed]
## Writes res://web_clouds/baked/web_cloud_data.res
##
## Storm fronts: ... -- front <seed> [output name]
## Writes res://web_clouds/baked/<output name>.res (default web_cloud_front)

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var strArgArray := OS.get_cmdline_user_args()
	if strArgArray.size() > 0 and strArgArray[0] == "front":
		await _bake_front(strArgArray)
		quit()
		return
	var resData := WebCloudData.new()
	if strArgArray.size() > 0:
		resData.intSeed = int(strArgArray[0])
	var resBaker := WebCloudBaker.new(null, 0)
	await resBaker.bake(resData)
	_report(resData)
	var strPath := "res://web_clouds/baked/web_cloud_data.res"
	var intError := ResourceSaver.save(resData, strPath, ResourceSaver.FLAG_COMPRESS)
	print("[WebClouds] Saved %s (error %d)" % [strPath, intError])
	quit()


func _bake_front(strArgArray: PackedStringArray) -> void:
	var resFront := WebCloudFrontData.new()
	if strArgArray.size() > 1:
		resFront.intSeed = int(strArgArray[1])
	var strName := strArgArray[2] if strArgArray.size() > 2 else "web_cloud_front"
	await WebCloudBaker.new(null, 0).bake_front(resFront)
	var strPath := "res://web_clouds/baked/%s.res" % strName
	var intError := ResourceSaver.save(resFront, strPath, ResourceSaver.FLAG_COMPRESS)
	print("[WebClouds] Saved %s (error %d)" % [strPath, intError])


func _report(resData: WebCloudData) -> void:
	var intHistArray := PackedInt32Array()
	intHistArray.resize(8)
	var intCount := resData.intShapeByteArray.size() >> 1
	for intIndex in intCount:
		intHistArray[resData.intShapeByteArray[intIndex * 2] >> 5] += 1
	print("[WebClouds] SDF byte histogram (8 bins, 127 = surface): ", intHistArray)
	for vc3Probe in [Vector3(5000, 1500, 5000), Vector3(12000, 2500, 3000), Vector3(0, 8000, 0)]:
		print("[WebClouds] probe %s: distance %.0f m, density %.2f" % [vc3Probe, resData.get_signed_distance(vc3Probe), resData.get_density(vc3Probe)])
