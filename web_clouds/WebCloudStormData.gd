class_name WebCloudStormData
extends WebCloudFrontData
## Baked shape of one thundercloud at one stage of its life, for WebCloudStorm.
## Stored like a dust front: one box that does not repeat. In the storm's own
## space y = 0 is the ground, the middle of its base is at x = z = 0, and the
## anvil streams toward -Z, the way the storm travels.

enum Stage { HEAP, TOWER, ANVIL }

@export var intStage: Stage = Stage.ANVIL
## Size against the giants of the storm sky.
@export var fltGiantSize: float = 1.0
## A piece of a storm wall, which joins up with itself at both ends (X).
@export var bolWall: bool = false
## Height of the highest cloud in the bake (metres): what growing stretches.
@export var fltTopHeight: float = 12600.0


static func make_stage(intForStage: Stage, intFromSeed: int = 1) -> WebCloudStormData:
	var resData := WebCloudStormData.new()
	resData.intStage = intForStage
	resData.intSeed = intFromSeed
	resData.fltTileSize = 19000.0
	resData.fltDepth = 19000.0
	# More room ahead than behind, for the anvil.
	resData.fltFrontMargin = 11500.0
	resData.fltCloudBottom = 400.0
	resData.fltCloudTop = 13600.0
	resData.fltCumulusBase = 1000.0
	resData.intSizeX = 120
	resData.intSizeY = 76
	resData.intSizeZ = 120
	resData.fltSdfRange = 2500.0
	resData.fltGiantSize = [0.42, 0.72, 1.0][intForStage]
	resData.fltAnvilHeight = [3000.0, 8200.0, 11200.0][intForStage]
	return resData


## One piece of a WebCloudStormWall: five storms side by side.
static func make_wall_stage(intForStage: Stage, intFromSeed: int = 1) -> WebCloudStormData:
	var resData := make_stage(intForStage, intFromSeed)
	resData.bolWall = true
	resData.fltTileSize = 24000.0
	resData.intSizeX = 152
	return resData
