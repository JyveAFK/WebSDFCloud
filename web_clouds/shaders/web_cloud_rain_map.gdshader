// WebClouds weather map: the sky around the camera seen from above. Drawn only
// when something changes (the sun, the settings, the camera moving far), so the
// costly question "how much light gets through the cloud?" is asked once here
// and not at every point in the rain. See rain_map() for what is stored.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

#include "res://web_clouds/shaders/web_cloud_shape.gdshaderinc"

#include "res://web_clouds/shaders/web_cloud_front.gdshaderinc"

uniform sampler2D texWeather : filter_linear, repeat_enable;  // WebCloudWeather
uniform vec2 vc2MapCentre = vec2(0.0);
uniform float fltMapSize = 64000.0;
uniform vec3 vc3SunDir = vec3(0.4, 0.55, 0.3);
uniform float fltShadowDensity = 0.003;
uniform float fltCover = 0.3;
uniform float fltStrength = 0.8;
uniform float fltShadeScale = 1.0;  // size of the clouds against cumulus

uniform float fltMostWater = 6000.0;

uniform vec2 vc2EdgeRain = vec2(0.0, 9000.0);  // an edge's own rain: strength, width
uniform bool bolTileClouds = true;      // the repeating clouds are drawn
uniform float fltMapPlane = 600.0;      // height the map is drawn for, below all clouds
uniform float fltTileRainTop = 1800.0;  // what 1 means for the tile's cloud bases
uniform float fltMapRainTop = 1800.0;   // and for the map's
// The single storm (WebCloudStorm), in the front's slot
uniform float fltStormRain = 0.0;
uniform float fltStormBase = 1000.0;    // height of its base in the scene
uniform float fltStormShade = 1.4;

vec3 to_front(vec3 vc3P) {
	return (matFrontInv * vec4(vc3P, 1.0)).xyz;
}

float storm_density(vec3 vc3P) {
	vec3 vc3Local = to_front(vc3P);
	return inside_front(vc3Local) ? sample_front(vc3Local).y : 0.0;
}

// Keep in step with get_core() of WebCloudStorm and WebCloudStormWall.
float storm_core(vec2 vc2Flat) {
	float fltSum = 0.0;
	for (int intI = 0; intI < 4; intI++) {
		fltSum += storm_density(vec3(vc2Flat.x, fltStormBase + 300.0 + 600.0 * float(intI), vc2Flat.y));
	}
	float fltCore = smoothstep(0.05, 0.65, fltSum * 0.25);
	if (fltFrontRepeat > 0.0) {
		// A storm wall pours at its front and eases off behind.
		vec3 vc3Local = to_front(vec3(vc2Flat.x, fltStormBase, vc2Flat.y));
		fltCore *= mix(1.0, 0.5, smoothstep(0.0, 6000.0, vc3Local.z - front_warp(vc3Local.x).x));
	}
	return fltCore;
}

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
	float fltBand = 0.0;
	if (bolEdge) {
		// Keep in step with WebCloudEdge.get_band_rain() and get_rain().
		float fltBehind = edge_behind(vc2Flat);
		float fltKept = smoothstep(0.0, vc3EdgeShape.x, fltBehind);
		vc4Weather.r *= fltKept;
		vc4Weather.b *= sqrt(fltKept);
		fltBand = vc2EdgeRain.x * mix(1.0, 0.5, smoothstep(0.0, vc2EdgeRain.y, fltBehind)) * (1.0 - smoothstep(vc2EdgeRain.y, vc2EdgeRain.y * 3.0, fltBehind));
	}
	float fltWater = vc4Weather.r * vc4Weather.r * fltMostWater;
	float fltWide = vc4Weather.b * vc4Weather.b * fltMostWater;
	// Strongest under the thick of the cloud, nothing under its thin edges.
	// Keep in step with WebCloudWeather.get_core().
	float fltCore = smoothstep(60.0, 1300.0, mix(fltWater, fltWide, 0.6) / fltShadeScale) * smoothstep(20.0, 300.0, fltWater / fltShadeScale);
	float fltStorm = max(storm_of_rank(vc4Weather.g), fltBand) * fltCore;
	float fltBase = mix(fltCloudBottom, fltTileRainTop, vc4Weather.a);
	float fltShade = fltWide / fltShadeScale;
	if (!bolTileClouds) {
		fltStorm = 0.0;
		fltShade = 0.0;
		fltBase = fltStormBase;
	}
	if (bolFront) {
		float fltOwn = storm_core(vc2Flat) * fltStormRain;
		if (fltOwn > fltStorm) {
			fltStorm = fltOwn;
			fltBase = fltStormBase;
		}
		// Cloud overhead, gathered from a spiral so its edge is soft.
		float fltAbove = 0.0;
		float fltTall = vc3FrontBoxSize.y / 12.0;
		for (int intI = 0; intI < 12; intI++) {
			float fltTurn = float(intI) * 2.4;
			vec2 vc2Side = vec2(cos(fltTurn), sin(fltTurn)) * 900.0 * sqrt((float(intI) + 0.5) / 12.0);
			fltAbove += storm_density(vec3(vc2Flat + vc2Side, fltStormBase + (float(intI) + 0.5) * fltTall - 400.0).xzy) * fltTall;
		}
		fltShade += fltAbove / fltStormShade;
	}

	// Sunlight, along its slanting way through the real cloud shapes.
	float fltSun = 0.0;
	if (vc3SunDir.y > 0.02) {
		float fltOptical = 0.0;
		vec3 vc3From = vec3(vc2Flat.x, fltMapPlane, vc2Flat.y);
		if (bolTileClouds) {
			vec3 vc3Slab = vc3From + vc3SunDir * ((fltCloudBottom - fltMapPlane) / vc3SunDir.y);
			float fltLength = min((fltCloudTop - fltCloudBottom) / vc3SunDir.y, max(14000.0, (fltCloudTop - fltCloudBottom) * 2.0));
			float fltStep = fltLength / 14.0;
			for (int intI = 0; intI < 14; intI++) {
				fltOptical += sample_shape(vc3Slab + vc3SunDir * ((float(intI) + 0.5) * fltStep)).y * fltStep;
			}
		}
		if (bolFront) {
			vec3 vc3Ro = to_front(vc3From);
			vec3 vc3Rd = (matFrontInv * vec4(vc3SunDir, 0.0)).xyz;
			vec2 vc2Range = front_range(vc3Ro, vc3Rd, 60000.0);
			float fltStep = max(vc2Range.y - vc2Range.x, 0.0) / 14.0;
			if (fltStep > 0.0) {
				for (int intI = 0; intI < 14; intI++) {
					fltOptical += sample_front(vc3Ro + vc3Rd * (vc2Range.x + (float(intI) + 0.5) * fltStep)).y * fltStep;
				}
			}
		}
		fltSun = exp(-fltOptical * fltShadowDensity * (1.0 + fltStorm));
	}
	// Some always comes in from the sides, so it never gets quite dark.
	float fltSky = mix(0.16, 1.0, exp(-fltShade * 0.0005 * (1.0 + 1.5 * fltStorm)));
	COLOR = vec4(fltSun, fltSky, fltStorm, clamp((fltBase - fltMapPlane) / (fltMapRainTop - fltMapPlane), 0.0, 1.0));
}
