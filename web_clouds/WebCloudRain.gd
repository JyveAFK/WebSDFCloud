class_name WebCloudRain
extends Resource
## Weather settings for WebCloudRenderer.resRain. Leave resRain empty for dry
## clouds, which then cost nothing extra. Everything can change while running.

enum Preset { DRIZZLE, STEADY, DOWNPOUR, THUNDERSTORM }

## How much of the cloud is storm, biggest clouds first. Low = one or two storms
## in the distance, 1 = every cloud in the sky.
@export_range(0.0, 1.0, 0.01) var fltCover: float = 0.3
## How heavy the storms are: thicker, darker cloud and harder rain.
@export_range(0.0, 1.0, 0.01) var fltStrength: float = 0.8
## How much the rain hides, against what suits its strength.
@export_range(0.0, 3.0, 0.01) var fltRainThickness: float = 1.0
## How much darker storm clouds are.
@export_range(0.0, 1.0, 0.01) var fltCloudDarkness: float = 0.8
## How much darker the air and rain are under cloud.
@export_range(0.0, 1.0, 0.01) var fltAirDarkness: float = 0.8
## How much darker meshes are under cloud. They need no cloud shadows turned on.
@export_range(0.0, 1.0, 0.01) var fltGroundDarkness: float = 0.75
## Glow of rain with the sun behind it.
@export_range(0.0, 3.0, 0.01) var fltSunGlow: float = 1.0
## Streaks in the rain, 0 = smooth.
@export_range(0.0, 1.0, 0.01) var fltStreaks: float = 0.6
## Metres the rain drifts sideways for each metre it falls, downwind.
@export_range(0.0, 1.0, 0.01) var fltSlant: float = 0.15
## How grey the blue sky turns as the cover rises (needs resSkyMaterial).
@export_range(0.0, 1.0, 0.01) var fltSkyGrey: float = 0.7
## Rain stops here (scene Y, before any origin shift). Meshes stop it by themselves.
@export var fltGroundHeight: float = 0.0


static func make(intPreset: Preset) -> WebCloudRain:
	var resNew := WebCloudRain.new()
	match intPreset:
		Preset.DRIZZLE:
			resNew.fltCover = 0.35
			resNew.fltStrength = 0.38
			resNew.fltStreaks = 0.35
			resNew.fltSlant = 0.06
			resNew.fltSkyGrey = 0.5
		Preset.STEADY:
			resNew.fltCover = 0.45
			resNew.fltStrength = 0.55
			resNew.fltStreaks = 0.5
			resNew.fltSlant = 0.12
		Preset.DOWNPOUR:
			resNew.fltCover = 0.35
			resNew.fltStrength = 0.8
			resNew.fltStreaks = 0.65
			resNew.fltSlant = 0.18
		Preset.THUNDERSTORM:
			resNew.fltCover = 0.6
			resNew.fltStrength = 1.0
			resNew.fltCloudDarkness = 1.0
			resNew.fltAirDarkness = 0.92
			resNew.fltGroundDarkness = 0.85
			resNew.fltStreaks = 0.7
			resNew.fltSlant = 0.25
			resNew.fltSkyGrey = 0.9
	return resNew


## Storm strength 0..1 of a cloud group, by its rank. Keep in step with
## storm_of_rank() in web_cloud_rain_map.gdshader.
func storm_of_rank(fltRank: float) -> float:
	return clampf((fltCover * 1.4 - (1.0 - fltRank)) / 0.4, 0.0, 1.0) * smoothstep(0.02, 0.1, fltRank) * fltStrength


## How much light rain of a strength stops, per metre. Keep in step with
## rain_extinction() in web_cloud_rain.gdshaderinc.
func get_extinction(fltStorm: float) -> float:
	return 0.026 * fltRainThickness * pow(maxf(fltStorm - 0.1, 0.0) / 0.9, 4.0)
