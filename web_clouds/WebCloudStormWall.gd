class_name WebCloudStormWall
extends WebCloudStorm
## A long line of thunderclouds, as along a cold front: the downpour side of a
## squall line. Place, move and grow it like a WebCloudStorm. The line runs along
## its X axis, both ways from its position, and it travels along -Z.
##
## One baked piece (five storms, 24 km) is drawn end to end, however long the
## line is, so length costs no memory. Height, position and bow vary along it
## so the repeats don't show, and it tapers off at both ends. The rain is hardest
## under the front of the wall and eases off behind it.

const strWallPathArray: Array[String] = [
	"res://web_clouds/baked/web_cloud_wall_heap.res",
	"res://web_clouds/baked/web_cloud_wall_tower.res",
	"res://web_clouds/baked/web_cloud_wall_anvil.res",
]
const fltTaperLength := 14000.0

@export_group("Wall")
## Length of the line in metres, tapered ends included.
@export_range(20000.0, 300000.0, 1000.0) var fltLength: float = 80000.0
## How far both ends are swept back (metres): the line bows out in the middle.
@export_range(0.0, 20000.0, 100.0) var fltBow: float = 5000.0
## How far the line wanders forward and back along its length (metres).
@export_range(0.0, 2000.0, 10.0) var fltWander: float = 900.0
## How much the height varies along the line.
@export_range(0.0, 0.3, 0.01) var fltHeightVariation: float = 0.18


func get_stage_paths() -> Array[String]:
	return strWallPathArray


func get_repeat() -> float:
	return resFrontData.fltTileSize


## Room the line takes up in its own space, bends and tallest parts included.
func get_draw_box() -> AABB:
	var vc3Min := resFrontData.get_box_min()
	var vc3Size := resFrontData.get_box_size()
	return AABB(Vector3(-fltLength * 0.5, vc3Min.y, vc3Min.z - fltWander * 1.5),
		Vector3(fltLength, vc3Size.y * (1.0 + fltHeightVariation), vc3Size.z + fltWander * 3.0 + fltBow))


## x = bow, y = wander, z = height variation, w = half the length.
func get_bend() -> Vector4:
	return Vector4(fltBow, fltWander, fltHeightVariation, fltLength * 0.5)


## Bends of the line at a place along it: x = metres swept back, y = height
## against the bake, z = 0..1 how much cloud is left (none past the ends), w = how
## much shorter distances get. Keep in step with front_warp() in
## web_cloud_front.gdshaderinc.
func get_warp(fltX: float) -> Vector4:
	var fltTurn := fltX / resFrontData.fltTileSize * TAU
	var fltAlong := fltX / (fltLength * 0.5)
	var fltFromEnd := fltLength * 0.5 - absf(fltX)
	var fltFull := smoothstep(0.0, fltTaperLength, fltFromEnd)
	return Vector4(
		fltBow * fltAlong * fltAlong + fltWander * (sin(fltTurn * 0.37 + 1.3) + 0.5 * sin(fltTurn * 0.83 + 0.4)),
		(1.0 + fltHeightVariation * (0.6 * sin(fltTurn * 0.43 + 2.0) + 0.4 * sin(fltTurn * 1.07))) * lerpf(0.35, 1.0, fltFull),
		smoothstep(0.0, 3500.0, fltFromEnd),
		lerpf(0.55, 0.75, fltFull))


func get_front_distance(vc3ScenePos: Vector3) -> float:
	var fltDistance := super(vc3ScenePos)
	var vc3Local := get_front_transform().affine_inverse() * vc3ScenePos
	return maxf(fltDistance, absf(vc3Local.x) - fltLength * 0.5 + 500.0)


## As for a single storm, but less behind the leading edge.
func get_core(vc3ScenePos: Vector3) -> float:
	var vc3Local := get_front_transform().affine_inverse() * vc3ScenePos
	return super(vc3ScenePos) * lerpf(1.0, 0.5, smoothstep(0.0, 6000.0, vc3Local.z - get_warp(vc3Local.x).x))


func _lower(vc3Local: Vector3, fltRise: float) -> Vector3:
	var vc4Warp := get_warp(vc3Local.x)
	var fltPiece := resFrontData.fltTileSize
	var vc3In := super(vc3Local, fltRise * vc4Warp.y)
	return Vector3(fposmod(vc3In.x + fltPiece * 0.5, fltPiece) - fltPiece * 0.5, vc3In.y, vc3In.z - vc4Warp.x)


func _get_safe_factor(vc3Local: Vector3, fltRise: float) -> float:
	var vc4Warp := get_warp(vc3Local.x)
	return minf(fltRise * vc4Warp.y, 1.0) * vc4Warp.w


func _get_share(vc3Local: Vector3) -> float:
	return get_warp(vc3Local.x).z
