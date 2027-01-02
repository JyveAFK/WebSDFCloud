class_name WebCloudEdge
extends Node3D
## A line across the sky: clear air in front of it, the renderer's clouds behind.
## With the low cloud sheet it is the sharp edge of a weather front seen from the
## air; with a WebCloudStormWall to follow, it is a whole cold front.
##
## Add it anywhere. The line runs along its X axis, without end, and the clear side
## is -Z, the way it travels. Clouds shrink as they near it, rather than being cut.
## Only the repeating clouds are cut, not a WebCloudFront or a storm. The clouds
## themselves stay where they are: more of them appear as the line passes over.
##
## It can bring rain of its own (fltRain), hardest just behind the line, which
## falls whatever the clouds' storm ranks and even when resRain is empty.

const strGroup := "web_cloud_edges"

## Wall to stay with: its place, speed and bends are used instead of the ones here.
@export var nodFollowWall: WebCloudStormWall
## How far behind the middle of that wall the clouds begin (metres).
@export var fltSetBack: float = 1500.0

@export_group("Movement")
## Speed along -Z in metres per second.
@export var fltSpeed: float = 15.0
@export var bolMoving: bool = true

@export_group("Line")
## Metres behind the line over which clouds reach their full size.
@export_range(100.0, 10000.0, 10.0) var fltSoftness: float = 1400.0
## How ragged the line is (metres).
@export_range(0.0, 1500.0, 10.0) var fltRagged: float = 260.0
## How far the line wanders forward and back along its length (metres).
@export_range(0.0, 3000.0, 10.0) var fltWander: float = 300.0
## How far it is swept back 40 km either side of the middle (metres).
@export_range(0.0, 20000.0, 100.0) var fltBow: float = 0.0

@export_group("Rain")
## Strength of its rain just behind the line, 0 = none.
@export_range(0.0, 1.0, 0.01) var fltRain: float = 0.0
## It falls to half over this distance, and to nothing at three times as far.
@export_range(1000.0, 40000.0, 100.0) var fltRainWidth: float = 9000.0

var _resOwnRain: WebCloudRain


func _init() -> void:
	# A cover of 0 leaves the rest to the line's own rain.
	_resOwnRain = WebCloudRain.make(WebCloudRain.Preset.STEADY)
	_resOwnRain.fltCover = 0.0


func _ready() -> void:
	add_to_group(strGroup)


func _process(fltDelta: float) -> void:
	if bolMoving and not is_following():
		global_position += -get_line_transform().basis.z * fltSpeed * fltDelta


func is_following() -> bool:
	return is_instance_valid(nodFollowWall)


func get_rain_look() -> WebCloudRain:
	return _resOwnRain


## Where the line is, upright whatever the node's tilt.
func get_line_transform() -> Transform3D:
	if is_following():
		return nodFollowWall.get_front_transform()
	return Transform3D(Basis(Vector3.UP, global_rotation.y), global_position)


## x = bow, y = wander, z = half the length the bow is measured over, w = length
## the wander is scaled to.
func get_line_bend() -> Vector4:
	if is_following():
		return Vector4(nodFollowWall.fltBow, nodFollowWall.fltWander, nodFollowWall.fltLength * 0.5, nodFollowWall.get_repeat())
	return Vector4(fltBow, fltWander, 40000.0, 24000.0)


## Metres behind the line, minus = in front. Keep in step with edge_behind() in
## web_cloud_shape.gdshaderinc.
func get_behind(vc3ScenePos: Vector3) -> float:
	var vc3Local := get_line_transform().affine_inverse() * vc3ScenePos
	var vc4Bend := get_line_bend()
	var fltTurn := vc3Local.x / vc4Bend.w * TAU
	var fltAlong := clampf(vc3Local.x / vc4Bend.z, -1.0, 1.0)
	var fltLine := vc4Bend.x * fltAlong * fltAlong + vc4Bend.y * (sin(fltTurn * 0.37 + 1.3) + 0.5 * sin(fltTurn * 0.83 + 0.4))
	fltLine += fltRagged * (0.5 * sin(fltTurn * 11.0 + 0.7) + 0.3 * sin(fltTurn * 27.0 + 2.1) + 0.2 * sin(fltTurn * 59.0))
	return vc3Local.z - fltLine - (fltSetBack if is_following() else 0.0)


## Share of the clouds left at a distance behind the line.
func get_kept(fltBehind: float) -> float:
	return smoothstep(0.0, fltSoftness, fltBehind)


## Strength of its own rain at a distance behind the line.
func get_band_rain(fltBehind: float) -> float:
	return fltRain * lerpf(1.0, 0.5, smoothstep(0.0, fltRainWidth, fltBehind)) * (1.0 - smoothstep(fltRainWidth, fltRainWidth * 3.0, fltBehind))


## Everything the weather map depends on, in steps, so it is drawn again when due.
func get_state(vc3WorldOffset: Vector3, fltStep: float) -> Array:
	var trnLine := get_line_transform()
	return [self, (trnLine.origin + vc3WorldOffset).snappedf(fltStep), trnLine.basis.get_euler().snappedf(0.005), get_line_bend(), fltSoftness, fltRagged, fltSetBack, fltRain, fltRainWidth]


func set_uniforms(resMaterial: ShaderMaterial) -> void:
	var trnLine := get_line_transform()
	var vc3Back := trnLine.basis.z
	resMaterial.set_shader_parameter("vc4EdgeLine", Vector4(trnLine.origin.x, trnLine.origin.z, vc3Back.x, vc3Back.z))
	resMaterial.set_shader_parameter("vc4EdgeBend", get_line_bend())
	resMaterial.set_shader_parameter("vc3EdgeShape", Vector3(fltSoftness, fltRagged, fltSetBack if is_following() else 0.0))
