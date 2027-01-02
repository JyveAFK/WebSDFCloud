// WebClouds: rain, read from the top-down weather map (web_cloud_rain_map).
// Shared by the march (rain shafts, dark storm clouds) and the composite (rain
// in front of meshes, dark ground).

uniform bool bolRain = false;
uniform sampler2D texRainMap : filter_linear, repeat_disable;
uniform vec2 vc2RainMapCentre = vec2(0.0);   // scene position of the map's middle
uniform float fltRainMapSize = 64000.0;
uniform float fltRainPlane = 600.0;          // height the map is drawn for, below all clouds
uniform float fltRainTop = 1800.0;           // no rain starts above this
uniform float fltRainBase = 1000.0;          // height of the lowest cloud bases
uniform float fltRainFloor = 0.0;            // and none falls below this
uniform float fltRainThickness = 1.0;
uniform vec2 vc2RainSlant = vec2(0.0);       // metres sideways per metre fallen
uniform vec3 vc3RainSunDir = vec3(0.4, 0.55, 0.3);

// x = sunlight that gets through the cloud, at height fltRainPlane
// y = sky light that gets through, z = storm strength, w = cloud base (0..1)
vec4 rain_map(vec2 vc2Flat) {
	vec2 vc2Uv = (vc2Flat - vc2RainMapCentre) / fltRainMapSize;
	float fltEdge = max(abs(vc2Uv.x), abs(vc2Uv.y));
	if (fltEdge > 0.5) {
		return vec4(1.0, 1.0, 0.0, 0.5);
	}
	return mix(textureLod(texRainMap, vc2Uv + 0.5, 0.0), vec4(1.0, 1.0, 0.0, 0.5), smoothstep(0.44, 0.5, fltEdge));
}

// Extinction per metre of rain of a strength. Keep in step with WebCloudRain.gd.
// Visibility: drizzle 10 km and more, heavy about 1 km, the worst 150 m.
float rain_extinction(float fltStorm) {
	return 0.026 * fltRainThickness * pow(max(fltStorm - 0.1, 0.0) / 0.9, 4.0);
}

// Rain falls downwind of the cloud it came from: where it set out.
vec2 rain_source(vec3 vc3P) {
	return vc3P.xz - vc2RainSlant * max(fltRainTop - vc3P.y, 0.0);
}

// 1 well below the cloud base, 0 in the cloud: shafts form as they fall, so the
// dark base shows above them.
float rain_below(float fltY, float fltBaseShare) {
	float fltBase = mix(fltRainPlane, fltRainTop, fltBaseShare);
	return 1.0 - smoothstep(fltBase - 400.0, fltBase + 150.0, fltY);
}

// Where sunlight reaching a place under the clouds came through them, as a
// place in the map (which is drawn for fltRainPlane).
vec2 rain_sun_entry(vec3 vc3P) {
	return vc3P.xz + vc3RainSunDir.xz * ((fltRainPlane - vc3P.y) / max(vc3RainSunDir.y, 0.06));
}

// Part of a ray that can have rain in it; x > y = none.
vec2 rain_range(vec3 vc3Ro, vec3 vc3Rd, float fltFar) {
	float fltDown = abs(vc3Rd.y) < 1e-5 ? 1e-5 : vc3Rd.y;
	float fltTa = (min(fltRainFloor, vc3Ro.y - 1.0) - vc3Ro.y) / fltDown;
	float fltTb = (fltRainTop - vc3Ro.y) / fltDown;
	return vec2(max(min(fltTa, fltTb), 0.0), min(max(fltTa, fltTb), fltFar));
}

// Optical depth of the rain between two distances along a ray (smooth, no streaks).
float rain_optical(vec3 vc3Ro, vec3 vc3Rd, float fltFrom, float fltTo) {
	vec2 vc2Range = rain_range(vc3Ro, vc3Rd, fltTo);
	vc2Range.x = max(vc2Range.x, fltFrom);
	float fltLength = vc2Range.y - vc2Range.x;
	if (fltLength <= 0.0) {
		return 0.0;
	}
	int intSteps = int(clamp(ceil(fltLength / 400.0), 1.0, 10.0));
	float fltStep = fltLength / float(intSteps);
	float fltOptical = 0.0;
	for (int intI = 0; intI < intSteps; intI++) {
		vec3 vc3P = vc3Ro + vc3Rd * (vc2Range.x + (float(intI) + 0.5) * fltStep);
		vec4 vc4Map = rain_map(rain_source(vc3P));
		fltOptical += rain_extinction(vc4Map.z) * rain_below(vc3P.y, vc4Map.w) * fltStep;
	}
	return fltOptical;
}
