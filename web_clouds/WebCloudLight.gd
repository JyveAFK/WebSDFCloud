class_name WebCloudLight
extends OmniLight3D
## An OmniLight3D that also lights the clouds and dust around it.
##
## Attach this script to an OmniLight3D (or add a WebCloudLight node). Meshes
## are lit by the omni light as normal; WebCloudRenderer adds the glow in the
## fog. Colour and energy come from the light itself, so animating those
## animates both. For lightning or muzzle flashes call flash().
##
## A light deep in fog shows as a wide, dim glow; one near the surface as a
## bright core. The renderer picks the strongest few lights near the camera
## (intMaxFogLights on WebCloudRenderer).

const strGroup := "web_cloud_lights"

@export_group("Fog glow")
## Light the fog as well as meshes.
@export var bolLightFog: bool = true
## Glow brightness, on top of light_energy.
@export_range(0.0, 50.0, 0.01, "or_greater") var fltFogEnergy: float = 1.0
## How far the glow reaches through fog, in metres. 0 = use omni_range.
@export var fltFogRange: float = 600.0
## Tints the glow relative to light_color.
@export var colFogTint: Color = Color.WHITE
## Size of the bright core, in metres. Bigger is softer.
@export var fltFogCoreSize: float = 60.0
## Dense fog between the light and a spot dims it: dark fronts, glowing rims.
## Off is cheaper and gives an even halo.
@export var bolFogShadows: bool = true

var _objFlashTween: Tween
var _fltRestEnergy: float = -1.0


func _ready() -> void:
	add_to_group(strGroup)


func get_fog_range() -> float:
	return fltFogRange if fltFogRange > 0.0 else omni_range


## Colour times brightness sent to the fog. Zero when off or hidden.
func get_fog_color() -> Vector3:
	if not bolLightFog or not is_visible_in_tree():
		return Vector3.ZERO
	var fltBrightness := light_energy * fltFogEnergy
	return Vector3(light_color.r * colFogTint.r, light_color.g * colFogTint.g, light_color.b * colFogTint.b) * fltBrightness


## Jump to fltPeakEnergy (light_energy) at once, then fall back over fltSeconds.
## Lights meshes and fog together. Calling it again restarts the flash.
func flash(fltPeakEnergy: float, fltSeconds: float = 0.25) -> void:
	if _objFlashTween != null and _objFlashTween.is_valid():
		_objFlashTween.kill()
	else:
		_fltRestEnergy = light_energy
	light_energy = fltPeakEnergy
	_objFlashTween = create_tween()
	_objFlashTween.tween_property(self, "light_energy", _fltRestEnergy, fltSeconds).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_EXPO)
