extends SceneTree
## Offline bake: godot --headless --path <project> --script res://tools/bake_clouds.gd -- [seed]
## Writes res://web_clouds/baked/web_cloud_data.res
##
## Other cloud types: ... -- stratocumulus [seed]   ... -- altocumulus [seed]   or   ... -- cumulonimbus [seed]
## Writes res://web_clouds/baked/web_cloud_<type>.res
##
## Storm map only, in every saved bake (their clouds stay as they are): ... -- weather
##
## Storm fronts: ... -- front <seed> [output name]
## Writes res://web_clouds/baked/<output name>.res (default web_cloud_front)
##
## The single storm, all stages: ... -- storm [seed]
## Writes res://web_clouds/baked/web_cloud_storm_<stage>.res
## The same for a piece of the storm wall: ... -- wall [seed]

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var strArgArray := OS.get_cmdline_user_args()
	if strArgArray.size() > 0 and strArgArray[0] == "front":
		await _bake_front(strArgArray)
		quit()
		return
	if strArgArray.size() > 0 and strArgArray[0] in ["storm", "wall"]:
		for strStage: String in WebCloudStormData.Stage.keys():
			var intStage: WebCloudStormData.Stage = WebCloudStormData.Stage[strStage]
			var intSeed := int(strArgArray[1]) if strArgArray.size() > 1 else 1
			var resStorm := WebCloudStormData.make_wall_stage(intStage, intSeed) if strArgArray[0] == "wall" else WebCloudStormData.make_stage(intStage, intSeed)
			await WebCloudBaker.new(null, 0).bake_storm(resStorm)
			var strFile := "res://web_clouds/baked/web_cloud_%s_%s.res" % [strArgArray[0], strStage.to_lower()]
			print("[WebClouds] Saved %s (error %d)" % [strFile, ResourceSaver.save(resStorm, strFile, ResourceSaver.FLAG_COMPRESS)])
		quit()
		return
	if strArgArray.size() > 0 and strArgArray[0] == "weather":
		for strName: String in ["web_cloud_data", "web_cloud_stratocumulus", "web_cloud_altocumulus", "web_cloud_cumulonimbus"]:
			var strFile := "res://web_clouds/baked/%s.res" % strName
			var resOld: WebCloudData = load(strFile)
			resOld.intWeatherByteArray = WebCloudWeather.make(resOld)
			print("[WebClouds] Saved %s (error %d)" % [strFile, ResourceSaver.save(resOld, strFile, ResourceSaver.FLAG_COMPRESS)])
		quit()
		return
	var resData := WebCloudData.new()
	var strPath := "res://web_clouds/baked/web_cloud_data.res"
	var intType := WebCloudData.CloudType.keys().find(strArgArray[0].to_upper()) if strArgArray.size() > 0 else -1
	if intType > 0:
		resData = WebCloudData.make(intType, int(strArgArray[1]) if strArgArray.size() > 1 else 1)
		strPath = "res://web_clouds/baked/web_cloud_%s.res" % strArgArray[0].to_lower()
	elif strArgArray.size() > 0:
		resData.intSeed = int(strArgArray[0])
	var resBaker := WebCloudBaker.new(null, 0)
	await resBaker.bake(resData)
	_report(resData)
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
