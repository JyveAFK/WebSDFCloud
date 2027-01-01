// WebClouds weather map: the sky around the camera seen from above. Drawn only
// when something changes (the sun, the settings, the camera moving far), so the
// costly question "how much light gets through the cloud?" is asked once here
// and not at every point in the rain. See rain_map() for what is stored.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://web_clouds/shaders/web_cloud_shape.gdshaderinc"

uniform sampler2D texWeather : filter_linear, repeat_enable;  // WebCloudWeather
uniform vec2 vc2MapCentre = vec2(0.0);
uniform float fltMapSize = 64000.0;
uniform vec3 vc3SunDir = vec3(0.4, 0.55, 0.3);
uniform float fltShadowDensity = 0.003;
uniform float fltCover = 0.3;
uniform float fltStrength = 0.8;
uniform float fltShadeScale = 1.0;  // size of the clouds against cumulus

uniform float fltMostWater = 6000.0;

// Keep in step with WebCloudRain.storm_of_rank().
float storm_of_rank(float fltRank) {
	return clamp((fltCover * 1.4 - (1.0 - fltRank)) / 0.4, 0.0, 1.0) * smoothstep(0.02, 0.1, fltRank) * fltStrength;
}

vec4 sample_weather(vec2 vc2Flat) {
	if (!bolNoRepeat) {
		return textureLod(texWeather, (vc2Flat + vc2ShapeOffset) / fltTileSize, 0.0);
	}
	vec4 vc4Sum = vec4(0.0);
	float fltSum = 0.0;
	Patches objPatches = find_patches(vc2Flat);
	for (int intI = 0; intI < 4; intI++) {
		ivec2 vc2iStep = ivec2(intI & 1, intI >> 1);
		float fltWeight = (vc2iStep.x == 1 ? objPatches.vc2Next.x : objPatches.vc2Own.x) * (vc2iStep.y == 1 ? objPatches.vc2Next.y : objPatches.vc2Own.y);
		if (fltWeight > 0.0) {
			ivec2 vc2iOther = objPatches.vc2iPatch + objPatches.vc2iSide * vc2iStep;
			vc4Sum += textureLod(texWeather, patch_uv(vc2iOther + vc2iPatchBase, objPatches.vc2Flat - vec2(vc2iOther) * fltPatchSize), 0.0) * fltWeight;
			fltSum += fltWeight;
		}
	}
	return vc4Sum / max(fltSum, 1e-3);
}

void fragment() {
	vec2 vc2Flat = vc2MapCentre + (UV - 0.5) * fltMapSize;
	vec4 vc4Weather = sample_weather(vc2Flat);
	float fltWater = vc4Weather.r * vc4Weather.r * fltMostWater;
	float fltWide = vc4Weather.b * vc4Weather.b * fltMostWater;
	// Strongest under the thick of the cloud, nothing under its thin edges.
	// Keep in step with WebCloudWeather.get_core().
	float fltCore = smoothstep(60.0, 1300.0, mix(fltWater, fltWide, 0.6) / fltShadeScale) * smoothstep(20.0, 300.0, fltWater / fltShadeScale);
	float fltStorm = storm_of_rank(vc4Weather.g) * fltCore;

	// Sunlight, along its slanting way through the real cloud shapes.
	float fltSun = 0.0;
	if (vc3SunDir.y > 0.02) {
		float fltLength = min((fltCloudTop - fltCloudBottom) / vc3SunDir.y, max(14000.0, (fltCloudTop - fltCloudBottom) * 2.0));
		float fltStep = fltLength / 14.0;
		float fltOptical = 0.0;
		for (int intI = 0; intI < 14; intI++) {
			fltOptical += sample_shape(vec3(vc2Flat.x, fltCloudBottom, vc2Flat.y) + vc3SunDir * ((float(intI) + 0.5) * fltStep)).y * fltStep;
		}
		fltSun = exp(-fltOptical * fltShadowDensity * (1.0 + fltStorm));
	}
	// Some always comes in from the sides, so it never gets quite dark.
	float fltSky = mix(0.16, 1.0, exp(-fltWide / fltShadeScale * 0.0005 * (1.0 + 1.5 * fltStorm)));
	COLOR = vec4(fltSun, fltSky, fltStorm, vc4Weather.a);
}
