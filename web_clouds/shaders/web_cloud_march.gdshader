// WebClouds raymarch pass (canvas_item, WebGL 2 safe: no compute, no MRT).
//
// Drawn on a full-rect ColorRect inside a reduced-resolution SubViewport that is
// one and a half times as wide as the cloud image:
//   left      = cloud colour (premultiplied, HDR) blended with last frame
//   top right = rough cloud depth at half width and height: entry distance (RG)
//               and the distance where the cloud becomes 50% opaque (BA), each
//               packed into 16 bits.
//   bottom right = rain (premultiplied, HDR) at half size, when there is any.
//
// Empty space is skipped by sphere tracing the baked signed distance fields.
//
// Two volumes share this one march, so they hide and shade each other properly:
// the repeating cloud tile ("layer") and an optional moving dust front or storm. Point
// lights (WebCloudLight) glow inside both.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler3D texDetailLow : filter_linear, repeat_enable;    // billows
uniform sampler3D texDetailHigh : filter_linear, repeat_enable;   // wisps
uniform sampler2D texHistory : filter_linear, repeat_disable;     // previous frame (same layout)

#include "res://web_clouds/shaders/web_cloud_shape.gdshaderinc"
#include "res://web_clouds/shaders/web_cloud_front.gdshaderinc"
#include "res://web_clouds/shaders/web_cloud_rain.gdshaderinc"
#include "res://web_shared/shaders/web_push.gdshaderinc"

// Dust front look (its volume is in the include)
uniform float fltFrontSdfMargin = 200.0;
uniform vec3 vc3FrontColor = vec3(0.86, 0.6, 0.44);
uniform float fltFrontExtinction = 0.03;
uniform float fltFrontErosion = 0.62;
uniform float fltFrontEdgeErosion = 0.35;
uniform float fltFrontScaleLow = 0.0013;
uniform float fltFrontScaleHigh = 0.0052;
uniform vec3 vc3FrontStretch = vec3(1.0, 0.75, 1.0);  // < 1 stretches billows along that axis
uniform vec3 vc3FrontRollLow = vec3(0.0);             // rolling offset, in noise repeats
uniform vec3 vc3FrontRollHigh = vec3(0.0);
uniform bool bolFrontStorm = false;                   // it is a storm cloud, not dust
uniform float fltFrontShade = 350.0;                  // metres in which its shaded folds go dark
uniform vec3 vc3FrontMotion = vec3(0.0);              // metres the front moved since last frame

// Point lights in the fog
const int intMaxLights = 6;
uniform int intLightCount = 0;
uniform vec4 vc4LightPosArray[intMaxLights];    // xyz = scene position, w = range
uniform vec4 vc4LightColorArray[intMaxLights];  // rgb = colour * brightness, w = core size
uniform vec4 vc4LightFlagArray[intMaxLights];   // x = fog shadows, y = 0..1 sudden change this frame
uniform float fltLightReach = 0.35;             // view and light dimming by fog, softened for many bounces

// Volume
uniform bool bolCloudLayer = true;

// Camera
uniform vec3 vc3CamPos;
uniform mat3 matCamBasis;
uniform mat4 matInvProjection;
uniform mat4 matPrevViewProj;
uniform vec3 vc3PrevCamPos;

// Look
uniform vec3 vc3SunDir = vec3(0.4, 0.5, 0.3);
uniform vec3 vc3SunColor = vec3(6.0, 5.6, 5.0);
uniform vec3 vc3AmbientTop = vec3(0.55, 0.7, 1.0);
uniform vec3 vc3AmbientBottom = vec3(0.35, 0.38, 0.45);
uniform vec3 vc3HorizonColor = vec3(0.7, 0.8, 0.95);
uniform float fltExtinction = 0.035;      // per metre at density 1
uniform float fltErosion = 0.6;           // billow erosion of the base shape
uniform float fltEdgeErosion = 0.35;      // wispy erosion at the edges
uniform float fltDetailScaleLow = 0.0011;  // 1 / metres (billows ~900 m)
uniform float fltDetailScaleHigh = 0.0038; // wisps ~260 m
uniform float fltDetailFadeStart = 6000.0; // wisps fade out beyond this
// Wind drift plus floating-origin offset, wrapped to each noise period by the script.
uniform vec3 vc3DetailOffsetLow = vec3(0.0);
uniform vec3 vc3DetailOffsetHigh = vec3(0.0);
uniform float fltSilverIntensity = 0.6;

// Style
uniform bool bolAnime = false;             // solid puffs in three flat tones
uniform vec3 vc3CloudColor = vec3(1.0);    // tint of the cloud layer
uniform float fltAnimeDensity = 0.10;      // density where a puff's surface is

// Rain (where it falls is in the include)
uniform int intRainSteps = 40;
uniform float fltStormDark = 0.8;          // how much darker storm clouds are
uniform float fltAirDark = 0.8;            // how much darker the rain is under cloud
uniform float fltRainGlow = 1.0;           // glow with the sun behind the rain
uniform float fltRainStreaks = 0.6;
uniform vec3 vc3StreakOffset = vec3(0.0);  // origin shift and falling, in noise repeats

// March
uniform int intMaxSteps = 96;
uniform int intLightSteps = 5;
// Size of the clouds against ordinary cumulus, for shading them: 1 = the same.
uniform float fltShadeScale = 1.0;
uniform float fltStepBase = 70.0;         // metres, near the camera
uniform float fltStepGrowth = 0.00005;    // step grows with distance
uniform float fltMaxDistance = 45000.0;
uniform float fltFogDistance = 30000.0;

// Debug
uniform bool bolUseSdf = true;            // off = plain fixed-step march (for comparison)
uniform bool bolDebugSteps = false;       // colour = step count heatmap

// Size of the colour part in pixels; the depth part is half of it, rounded up.
uniform ivec2 vc2iColorSize = ivec2(8, 8);

// Temporal
uniform int intFrame = 0;
uniform bool bolHistoryValid = false;
uniform float fltHistoryBlend = 0.9;
uniform float fltColorEncode = 1.0;       // 1 with HDR viewports; < 1 when storing 8-bit
uniform float fltDepthEncodeMax = 80000.0;

// Spread over four frames: this pass then draws a quarter of the cloud image's
// pixels, vc2iSpreadPixel of each 2x2, with a depth part as big as the colour part.
// Rain goes below the depth, whole. web_cloud_resolve puts the whole image together, and does the blending.
uniform bool bolSpread = false;
uniform ivec2 vc2iSpreadPixel = ivec2(0);

const float fltNoCloud = -1.0;

float ign(vec2 vc2Pixel) {
	// Interleaved gradient noise, a cheap blue-ish noise for ray jitter.
	return fract(52.9829189 * fract(dot(vc2Pixel, vec2(0.06711056, 0.00583715))));
}

float remap01(float fltV, float fltLo, float fltHi) {
	return clamp((fltV - fltLo) / max(fltHi - fltLo, 1e-4), 0.0, 1.0);
}

float cloud_density(vec3 vc3P, float fltBase, float fltDist, bool bolWisps) {
	if (fltBase <= 0.0) {
		return 0.0;
	}
	float fltLow = textureLod(texDetailLow, (vc3P + vc3DetailOffsetLow) * fltDetailScaleLow, 0.0).r;
	float fltD = remap01(fltBase, (1.0 - fltLow) * fltErosion, 1.0);
	if (bolWisps && fltD > 0.0 && fltDist < fltDetailFadeStart * 2.0) {
		float fltHigh = textureLod(texDetailHigh, (vc3P + vc3DetailOffsetHigh) * fltDetailScaleHigh, 0.0).r;
		float fltWispAmount = fltEdgeErosion * (1.0 - smoothstep(fltDetailFadeStart, fltDetailFadeStart * 2.0, fltDist));
		fltD = remap01(fltD, (1.0 - fltHigh) * fltWispAmount * (1.0 - fltD), 1.0);
	}
	return fltD;
}

float henyey_greenstein(float fltCos, float fltG) {
	float fltG2 = fltG * fltG;
	return (1.0 - fltG2) / (12.5663706 * pow(max(1.0 + fltG2 - 2.0 * fltG * fltCos, 1e-4), 1.5));
}

// Dust density in front space: billows that roll, plus wisps close up.
float front_density(vec3 vc3Local, float fltBase, float fltDist, bool bolWisps) {
	if (fltBase <= 0.0) {
		return 0.0;
	}
	float fltLow = textureLod(texDetailLow, vc3Local * vc3FrontStretch * fltFrontScaleLow + vc3FrontRollLow, 0.0).r;
	float fltD = remap01(fltBase, (1.0 - fltLow) * fltFrontErosion, 1.0);
	if (bolWisps && fltD > 0.0 && fltDist < fltDetailFadeStart * 2.0) {
		float fltHigh = textureLod(texDetailHigh, vc3Local * vc3FrontStretch * fltFrontScaleHigh + vc3FrontRollHigh, 0.0).r;
		float fltWispAmount = fltFrontEdgeErosion * (1.0 - smoothstep(fltDetailFadeStart, fltDetailFadeStart * 2.0, fltDist));
		fltD = remap01(fltD, (1.0 - fltHigh) * fltWispAmount * (1.0 - fltD), 1.0);
	}
	return fltD;
}

// Extinction per metre at a point, both volumes, no wisps (for light rays).
float light_extinction(vec3 vc3Q) {
	float fltSigma = 0.0;
	float fltEdge = 1.0;
	if (intPusherCount > 0) {
		Push objPush = push_at(vc3Q);
		vc3Q = objPush.vc3From;
		fltEdge = objPush.fltEdge;
	}
	if (bolCloudLayer && vc3Q.y < fltCloudTop && vc3Q.y > fltCloudBottom) {
		fltSigma += cloud_density(vc3Q, sample_shape(vc3Q).y * fltEdge, 1e9, false) * fltExtinction;
	}
	if (bolFront) {
		vec3 vc3Local = (matFrontInv * vec4(vc3Q, 1.0)).xyz;
		if (inside_front(vc3Local)) {
			fltSigma += front_density(vc3Local, sample_front(vc3Local).y * fltEdge, 1e9, false) * fltFrontExtinction;
		}
	}
	return fltSigma;
}

// Optical depth toward the sun, base shape only (cheap). Exponential steps.
float sun_optical_depth(vec3 vc3P) {
	float fltOptical = 0.0;
	float fltT = 0.0;
	float fltStep = 90.0 * fltShadeScale;
	for (int intI = 0; intI < 8; intI++) {
		if (intI >= intLightSteps) {
			break;
		}
		fltT += fltStep;
		vec3 vc3Q = vc3P + vc3SunDir * (fltT - fltStep * 0.5);
		if (!bolFront && vc3Q.y > fltCloudTop) {
			break;
		}
		fltOptical += light_extinction(vc3Q) * fltStep;
		fltStep *= 2.0;
	}
	return fltOptical;
}

// How much of a point light gets through the fog to vc3P, 0..1.
float light_transmit(vec3 vc3P, vec3 vc3ToLight) {
	float fltDist = length(vc3ToLight);
	float fltOptical = 0.0;
	for (int intI = 0; intI < 4; intI++) {
		fltOptical += light_extinction(vc3P + vc3ToLight * ((float(intI) + 0.5) * 0.25));
	}
	fltOptical *= fltDist * 0.25;
	// Direct light (crisp dark fronts and rims), then two slower-fading parts
	// for light that has bounced a few times and many times (the wide glow).
	return 0.3 * exp(-fltOptical) + 0.35 * exp(-fltOptical * fltLightReach * 0.5) + 0.35 * exp(-fltOptical * fltLightReach * 0.1);
}

const vec3 vc3StreakScale = vec3(1.0 / 2600.0, 1.0 / 26000.0, 1.0 / 2600.0);

// Rain along a ray: premultiplied colour and opacity. fltSeen = distance most
// of it is seen at, for lining up with last frame.
//
// Light comes from the weather map. Sunlight is looked up where it came through
// the clouds on its way here, so a low sun shines in under a storm's edge, and
// shines through a thin curtain of rain but not through its thick middle.
vec4 march_rain(vec3 vc3Ro, vec3 vc3Rd, float fltJitter, out float fltSeen) {
	fltSeen = fltFogDistance;
	vec2 vc2Range = rain_range(vc3Ro, vc3Rd, min(fltMaxDistance, fltRainMapSize * 0.5));
	if (vc2Range.x >= vc2Range.y) {
		return vec4(0.0);
	}
	float fltCosSun = dot(vc3Rd, vc3SunDir);
	// Drops send most light straight on: silver against the sun, slate away from it.
	float fltGlow = henyey_greenstein(fltCosSun, 0.82) * 0.5 * fltRainGlow;
	float fltAround = henyey_greenstein(fltCosSun, 0.35);
	// Steps grow with distance from the start of the rain: far shafts are wide.
	const float fltFirst = 400.0;
	float fltSpan = log(1.0 + (vc2Range.y - vc2Range.x) / fltFirst);
	float fltSteps = float(intRainSteps);
	float fltTransmit = 1.0;
	float fltSeenSum = 0.0;
	vec3 vc3Sum = vec3(0.0);
	float fltFrom = vc2Range.x;
	for (int intI = 0; intI < 96; intI++) {
		if (intI >= intRainSteps || fltTransmit < 0.02) {
			break;
		}
		float fltTo = vc2Range.x + (exp(fltSpan * (float(intI) + 1.0) / fltSteps) - 1.0) * fltFirst;
		float fltStep = fltTo - fltFrom;
		float fltT = fltFrom + fltStep * fltJitter;
		fltFrom = fltTo;
		vec3 vc3P = vc3Ro + vc3Rd * fltT;
		vec2 vc2Source = rain_source(vc3P);
		vec4 vc4Map = rain_map(vc2Source);
		if (vc4Map.z < 0.11) {
			continue;
		}
		float fltStorm = vc4Map.z;
		float fltRagged = 0.0;
		if (fltRainStreaks > 0.0) {
			float fltNoise = textureLod(texDetailLow, vec3(vc2Source.x, vc3P.y, vc2Source.y) * vc3StreakScale + vc3StreakOffset, 0.0).r;
			float fltFine = textureLod(texDetailLow, vec3(vc2Source.x, vc3P.y * 0.5, vc2Source.y) * vc3StreakScale * 3.0 + vc3StreakOffset * 3.0, 0.0).r;
			fltStorm *= 1.0 + ((fltNoise - 0.5) * 2.0 + (fltFine - 0.5) * 0.9) * fltRainStreaks;
			// Each shaft starts at its own height.
			fltRagged = (fltNoise - 0.5) * 900.0 * fltRainStreaks;
		}
		float fltSigma = rain_extinction(min(fltStorm, 1.15)) * rain_below(vc3P.y - fltRagged, vc4Map.w);
		if (fltSigma <= 0.0) {
			continue;
		}
		// A cloud far off casts a soft-edged shadow on the rain, not a line: four
		// reads round where the sunlight came in, moved a little by the jitter.
		vec2 vc2Entry = rain_sun_entry(vc3P);
		vec2 vc2Soft = normalize(vc3SunDir.xz + vec2(1e-5, 0.0)) * min(500.0 + 0.25 * length(vc2Entry - vc3P.xz), 1600.0);
		vec2 vc2Across = vec2(-vc2Soft.y, vc2Soft.x) * 0.7;
		float fltNudge = (fltJitter - 0.5) * 0.5;
		vec4 vc4Entry = 0.25 * (rain_map(vc2Entry + vc2Soft * (fltNudge - 0.75) + vc2Across * 0.25) + rain_map(vc2Entry + vc2Soft * (fltNudge - 0.25) - vc2Across * 0.75)
			+ rain_map(vc2Entry + vc2Soft * (fltNudge + 0.25) + vc2Across * 0.75) + rain_map(vc2Entry + vc2Soft * (fltNudge + 0.75) - vc2Across * 0.25));
		// Rain between here and the sun: as thick as here, and as where it came in.
		float fltToSun = min(max(fltRainTop - vc3P.y, 0.0) / max(vc3SunDir.y, 0.06), 3500.0);
		float fltOptical = (rain_extinction(fltStorm) + rain_extinction(vc4Entry.z)) * 0.5 * fltToSun;
		vec3 vc3Sun = vc3SunColor * mix(1.0, vc4Entry.x, fltAirDark) * (fltGlow * exp(-fltOptical * 0.35) + 0.22 * fltAround * exp(-fltOptical * 0.08));
		// Light seeps in from where the cloud ends: the way out of a storm is
		// brighter than the way in, and up is brighter than down.
		float fltSkyLight = mix(vc4Map.y, rain_map(vc3P.xz + vc3Rd.xz * 2200.0).y, 0.5) * (1.0 + 0.35 * vc3Rd.y);
		// Light that has soaked through a storm is grey, not blue.
		vec3 vc3SkyColor = mix(vc3AmbientBottom, vc3AmbientTop, 0.35);
		vc3SkyColor = mix(vec3(dot(vc3SkyColor, vec3(0.3, 0.6, 0.1))) * vec3(0.94, 1.0, 1.05), vc3SkyColor, min(fltSkyLight, 1.0) * 0.7);
		vec3 vc3Sky = vc3SkyColor * 1.1 * mix(1.0, fltSkyLight, fltAirDark);
		float fltStepTransmit = exp(-fltSigma * fltStep);
		float fltShare = fltTransmit * (1.0 - fltStepTransmit);
		// Distance turns it to the colour of the horizon, as it does the clouds.
		float fltFog = 1.0 - exp(-fltT / fltFogDistance);
		vc3Sum += mix(vc3Sun + vc3Sky, vc3HorizonColor, fltFog) * fltShare;
		fltSeenSum += fltT * fltShare;
		fltTransmit *= fltStepTransmit;
	}
	// The march gives up at 2%: call that nothing, or bright cloud shows through.
	vc3Sum /= 0.98;
	float fltAlpha = min((1.0 - fltTransmit) / 0.98, 1.0);
	if (fltAlpha > 0.001) {
		fltSeen = fltSeenSum / fltAlpha;
	}
	return vec4(vc3Sum, fltAlpha);
}

// Rain part of last frame's image, or a negative alpha where it was off screen.
vec4 rain_history(vec3 vc3World, vec2 vc2Corner, vec2 vc2Size) {
	vec4 vc4Clip = matPrevViewProj * vec4(vc3World, 1.0);
	vec2 vc2Uv = vec2(vc4Clip.x, -vc4Clip.y) / max(vc4Clip.w, 1e-4) * 0.5 + 0.5;
	if (vc4Clip.w <= 0.0 || any(lessThan(vc2Uv, vec2(0.0))) || any(greaterThan(vc2Uv, vec2(1.0)))) {
		return vec4(0.0, 0.0, 0.0, -1.0);
	}
	vec2 vc2At = vc2Corner + clamp(vc2Uv * vc2Size, vec2(0.5), vc2Size - 0.5);
	return textureLod(texHistory, vc2At / vec2(textureSize(texHistory, 0)), 0.0) / vec4(vec3(fltColorEncode), 1.0);
}

// Smooth density of both volumes, for the surface of anime puffs.
// x = density, y = 1 where it is dust.
vec2 puff_density(vec3 vc3P) {
	float fltCloud = 0.0;
	float fltEdge = 1.0;
	if (intPusherCount > 0) {
		Push objPush = push_at(vc3P);
		vc3P = objPush.vc3From;
		fltEdge = objPush.fltEdge;
	}
	if (bolCloudLayer && vc3P.y < fltCloudTop && vc3P.y > fltCloudBottom) {
		fltCloud = cloud_density(vc3P, sample_shape(vc3P).y * fltEdge, 1e9, false);
	}
	float fltDust = 0.0;
	if (bolFront) {
		vec3 vc3Local = (matFrontInv * vec4(vc3P, 1.0)).xyz;
		if (inside_front(vc3Local)) {
			fltDust = front_density(vc3Local, sample_front(vc3Local).y * fltEdge, 1e9, false);
		}
	}
	return vec2(max(fltCloud, fltDust), step(fltCloud, fltDust));
}

// Colour of an anime puff where the ray meets its surface.
vec3 anime_shade(vec3 vc3P, vec3 vc3Rd, float fltT, float fltDustShare) {
	float fltE = 80.0 * fltShadeScale + fltT * 0.012 * fltShadeScale;  // calmer tones far away
	const vec2 vc2K = vec2(1.0, -1.0);
	vec3 vc3N = -(vc2K.xyy * puff_density(vc3P + vc2K.xyy * fltE).x + vc2K.yyx * puff_density(vc3P + vc2K.yyx * fltE).x
		+ vc2K.yxy * puff_density(vc3P + vc2K.yxy * fltE).x + vc2K.xxx * puff_density(vc3P + vc2K.xxx * fltE).x);
	vc3N = normalize(vc3N + vec3(0.0, 1e-5, 0.0));
	// Flat tones need side light to show form: with the sun behind the camera,
	// slide the painted light round a little.
	vec3 vc3Right = matCamBasis[0];
	vec3 vc3Back = matCamBasis[2];
	vec3 vc3Key = normalize(vc3SunDir + (vc3Right * 0.6 - vc3Back * 0.6) * max(dot(vc3SunDir, vc3Back), 0.0));
	float fltShade = exp(-sun_optical_depth(vc3P + vc3N * 60.0 * fltShadeScale) * 0.12);
	float fltTone = (dot(vc3N, vc3Key) * 0.5 + 0.5) * mix(0.55, 1.0, fltShade);
	float fltSoft = 0.015;
	// Squared: light picks up the dust colour at every bounce, as in the soft style.
	vec3 vc3Albedo = mix(vc3CloudColor, vc3FrontColor * vc3FrontColor * 1.15, fltDustShare);
	vec3 vc3Lit = vc3SunColor * 0.056 + vc3AmbientTop * 0.25;
	vec3 vc3Mid = vc3SunColor * 0.030 + vc3AmbientTop * 0.55;
	vec3 vc3Dark = vc3SunColor * 0.014 + vc3AmbientTop * 0.62;
	vec3 vc3C = mix(vc3Dark, vc3Mid, smoothstep(0.30 - fltSoft, 0.30 + fltSoft, fltTone));
	vc3C = mix(vc3C, vc3Lit, smoothstep(0.56 - fltSoft, 0.56 + fltSoft, fltTone)) * vc3Albedo;
	if (bolRain && (fltDustShare < 0.5 || bolFrontStorm)) {
		float fltLayerHeight = clamp((vc3P.y - fltCloudBottom) / (fltCloudTop - fltCloudBottom), 0.0, 1.0);
		vc3C *= 1.0 - 0.75 * rain_map(vc3P.xz).z * fltStormDark * (1.0 - smoothstep(0.0, 0.7, fltLayerHeight));
	}
	for (int intL = 0; intL < intLightCount; intL++) {
		vec3 vc3To = vc4LightPosArray[intL].xyz - vc3P;
		float fltDist = length(vc3To);
		float fltNear = clamp(1.0 - fltDist / vc4LightPosArray[intL].w, 0.0, 1.0);
		float fltGlow = fltNear * fltNear * (0.4 + 0.6 * max(dot(vc3N, vc3To / max(fltDist, 1.0)), 0.0));
		// Rings of light, like the tones.
		fltGlow = (smoothstep(0.03, 0.05, fltGlow) + smoothstep(0.18, 0.20, fltGlow) + smoothstep(0.45, 0.47, fltGlow)) * 0.33;
		vc3C += vc4LightColorArray[intL].rgb * vc3Albedo * fltGlow * 0.22;
	}
	return vc3C;
}

vec2 slab_range(vec3 vc3Ro, vec3 vc3Rd) {
	// Ray distance range inside the cloud slab; x > y means no hit.
	if (abs(vc3Rd.y) < 1e-5) {
		bool bolInside = vc3Ro.y > fltCloudBottom && vc3Ro.y < fltCloudTop;
		return bolInside ? vec2(0.0, fltMaxDistance) : vec2(1.0, 0.0);
	}
	float fltTa = (fltCloudBottom - vc3Ro.y) / vc3Rd.y;
	float fltTb = (fltCloudTop - vc3Ro.y) / vc3Rd.y;
	float fltT0 = max(min(fltTa, fltTb), 0.0);
	float fltT1 = min(max(fltTa, fltTb), fltMaxDistance);
	return vec2(fltT0, fltT1);
}

vec2 pack16(float fltV) {
	fltV = clamp(fltV, 0.0, 1.0) * 255.0;
	float fltHi = floor(fltV);
	return vec2(fltHi / 255.0, fract(fltV));
}

float unpack16(vec2 vc2V) {
	return (floor(vc2V.x * 255.0 + 0.5) + vc2V.y) / 255.0;
}

float encode_depth(float fltDist) {
	if (fltDist < 0.0) {
		return 1.0;
	}
	return min(log2(1.0 + fltDist / 50.0) / log2(1.0 + fltDepthEncodeMax / 50.0), 0.995);
}

float decode_depth(float fltEnc) {
	if (fltEnc > 0.997) {
		return fltNoCloud;
	}
	return (exp2(fltEnc * log2(1.0 + fltDepthEncodeMax / 50.0)) - 1.0) * 50.0;
}

void fragment() {
	ivec2 vc2iDepthSize = (vc2iColorSize + 1) / 2;
	// Spread: a quarter of the colour on the left, as wide as the depth. Otherwise whole.
	int intColorWidth = bolSpread ? vc2iDepthSize.x : vc2iColorSize.x;
	int intRows = bolSpread && !bolRain ? vc2iDepthSize.y : vc2iColorSize.y;
	vec2 vc2Texel = UV * vec2(float(intColorWidth + vc2iDepthSize.x), float(intRows));
	bool bolDepthHalf = vc2Texel.x >= float(intColorWidth);
	bool bolRainPart = bolDepthHalf && vc2Texel.y >= float(vc2iDepthSize.y);
	bool bolEmpty = bolSpread && !bolDepthHalf && vc2Texel.y >= float(vc2iDepthSize.y);
	if (bolSpread && !bolDepthHalf) {
		// The pixel of the whole image that this one stands for.
		vc2Texel = floor(vc2Texel) * 2.0 + vec2(vc2iSpreadPixel) + 0.5;
	}
	vec2 vc2Uv = bolDepthHalf ? (vc2Texel - vec2(float(intColorWidth), 0.0)) / vec2(vc2iDepthSize) : vc2Texel / vec2(vc2iColorSize);
	// Where the rain is in the whole image, which is what last frame's is.
	vec2 vc2RainCorner = vec2(float(vc2iColorSize.x), float(vc2iDepthSize.y));
	vec2 vc2RainSize = vec2(float(vc2iDepthSize.x), float(max(vc2iColorSize.y - vc2iDepthSize.y, 1)));
	if (bolRainPart) {
		vc2Uv = (vc2Texel - vec2(float(intColorWidth), float(vc2iDepthSize.y))) / vc2RainSize;
	}
	vec2 vc2Pixel = floor(FRAGCOORD.xy);

	// Camera ray (canvas UV has y down).
	vec2 vc2Ndc = vec2(vc2Uv.x * 2.0 - 1.0, 1.0 - vc2Uv.y * 2.0);
	vec4 vc4View = matInvProjection * vec4(vc2Ndc, 0.5, 1.0);
	vec3 vc3Rd = normalize(matCamBasis * (vc4View.xyz / vc4View.w));
	vec3 vc3Ro = vc3CamPos;

	if (bolEmpty) {
		COLOR = vec4(0.0);
	} else if (bolRainPart) {
		vec4 vc4Rain = vec4(0.0);
		if (bolRain) {
			float fltSeen;
			vc4Rain = march_rain(vc3Ro, vc3Rd, ign(vc2Pixel + float(intFrame % 64) * vec2(5.588238, 3.17)), fltSeen);
			if (bolHistoryValid) {
				vec4 vc4Last = rain_history(vc3Ro + vc3Rd * fltSeen, vc2RainCorner, vc2RainSize);
				if (vc4Last.a >= 0.0) {
					vc4Rain = mix(vc4Rain, vc4Last, fltHistoryBlend);
				}
			}
		}
		COLOR = vec4(vc4Rain.rgb * fltColorEncode, vc4Rain.a);
	} else {
	// Stretch of the ray inside each volume, and inside either.
	const vec2 vc2NoHit = vec2(1e9, -1.0);
	vec2 vc2Layer = bolCloudLayer ? slab_range(vc3Ro, vc3Rd) : vc2NoHit;
	if (vc2Layer.x >= vc2Layer.y) {
		vc2Layer = vc2NoHit;
	}
	vec2 vc2Front = vc2NoHit;
	vec3 vc3FrontRo = vec3(0.0);
	vec3 vc3FrontRd = vec3(0.0);
	if (bolFront) {
		vc3FrontRo = (matFrontInv * vec4(vc3Ro, 1.0)).xyz;
		vc3FrontRd = (matFrontInv * vec4(vc3Rd, 0.0)).xyz;
		vc2Front = front_range(vc3FrontRo, vc3FrontRd, fltMaxDistance);
		if (vc2Front.x >= vc2Front.y) {
			vc2Front = vc2NoHit;
		}
	}
	vec2 vc2Range = vec2(min(vc2Layer.x, vc2Front.x), max(vc2Layer.y, vc2Front.y));
	float fltCosSun = dot(vc3Rd, vc3SunDir);
	float fltPhase = mix(henyey_greenstein(fltCosSun, 0.75), henyey_greenstein(fltCosSun, -0.2), 0.35);
	float fltPhaseSoft = henyey_greenstein(fltCosSun, 0.3);

	// Colour hides its steps with jitter that blending smooths out. Depth is not
	// blended, so jitter would show there as speckle on meshes inside cloud.
	float fltJitter = bolDepthHalf ? 0.5 : ign(vc2Pixel + float(intFrame % 64) * vec2(5.588238, 3.17));
	float fltT = vc2Range.x + fltJitter * fltStepBase;
	float fltTransmit = 1.0;
	vec3 vc3Light = vec3(0.0);
	float fltEntry = fltNoCloud;
	float fltHalfOpaque = fltNoCloud;
	int intStepsTaken = 0;
	int intShortUntil = 0;       // short steps only, up to this one
	float fltViewOptical = 0.0;
	float fltLastT = fltT;
	float fltPushChange = 0.0;
	float fltRainOptical = 0.0;  // rain in front of the cloud sample
	float fltRainTo = 0.0;       // distance that covers
	float fltDimmed = 0.0;       // opacity so far, as dimmed by that rain
	bool bolDustHalf = false;  // the half-opaque point is mostly dust, so it moves

	// Lights this ray passes: closest approach along the ray and distance there.
	float fltLightNearArray[intMaxLights];
	float fltLightMissArray[intMaxLights];
	float fltLightEnd = -1.0;
	float fltLightChange = 0.0;
	if (!bolDepthHalf) {
		for (int intL = 0; intL < intLightCount; intL++) {
			vec3 vc3To = vc4LightPosArray[intL].xyz - vc3Ro;
			float fltNearT = dot(vc3To, vc3Rd);
			float fltMissSq = max(dot(vc3To, vc3To) - fltNearT * fltNearT, 0.0);
			float fltChordSq = vc4LightPosArray[intL].w * vc4LightPosArray[intL].w - fltMissSq;
			fltLightNearArray[intL] = fltNearT;
			fltLightMissArray[intL] = -1.0;
			if (fltChordSq > 0.0 && fltNearT + sqrt(fltChordSq) > 0.0) {
				fltLightMissArray[intL] = fltMissSq;
				fltLightEnd = max(fltLightEnd, fltNearT + sqrt(fltChordSq));
				// Fade by how near the ray passes, so there is no visible circle.
				fltLightChange = max(fltLightChange, vc4LightFlagArray[intL].y * smoothstep(0.0, 0.3, fltChordSq / (vc4LightPosArray[intL].w * vc4LightPosArray[intL].w)));
			}
		}
	}

	if (vc2Range.x < vc2Range.y) {
		for (int intI = 0; intI < 256; intI++) {
			if (intI >= intMaxSteps || fltT >= vc2Range.y) {
				break;
			}
			// Depth only needs the entry and half-opaque points.
			if (bolDepthHalf && fltHalfOpaque >= 0.0) {
				break;
			}
			// Opaque: stop, unless a light further in could still glow through.
			if (fltTransmit < 0.02 && (fltT > fltLightEnd || fltViewOptical * fltLightReach > 3.0)) {
				break;
			}
			intStepsTaken = intI + 1;
			vec3 vc3P = vc3Ro + vc3Rd * fltT;
			float fltStep = fltStepBase * (1.0 + fltT * fltStepGrowth);
			// A ray that skims along a wall uses up its steps on short ones, and would
			// stop before it reached what lies behind. As they run low it strides out
			// through clear air.
			float fltUsed = float(intI) / float(intMaxSteps);
			float fltStride = fltStep;
			if (fltUsed > 0.3 && intI >= intShortUntil) {
				float fltNeeded = (min(vc2Range.y, fltMaxDistance * 0.8) - fltT) / max(float(intMaxSteps - intI) * 0.8, 1.0);
				fltStride = max(fltStep, fltNeeded * smoothstep(0.3, 0.6, fltUsed) * mix(0.75, 1.0, fltJitter));
			}
			// What is here now, once ships and blasts have pushed things about.
			vec3 vc3From = vc3P;
			Push objPush;
			if (intPusherCount > 0) {
				objPush = push_at(vc3P);
				vc3From = objPush.vc3From;
				fltPushChange = max(fltPushChange, objPush.fltChange);
			}
			// Each volume says how far this ray can safely jump; take the least.
			float fltSkip = 1e9;
			vec2 vc2S = vec2(1e9, 0.0);
			if (fltT < vc2Layer.x) {
				fltSkip = vc2Layer.x - fltT + fltJitter * fltStep;
			} else if (fltT < vc2Layer.y) {
				vc2S = sample_shape(vc3From);
				if (intPusherCount > 0) {
					vc2S = vec2(push_distance(vc2S.x, objPush), vc2S.y * objPush.fltEdge);
				}
				fltSkip = vc2S.x - fltSdfMargin;
			}
			// Never further than the ordinary clouds allow: far ones are small, and
			// striding over them leaves specks.
			fltStride = min(fltStride, max(fltSkip, fltStep));
			vec3 vc3Local = vec3(0.0);
			vec3 vc3F = vec3(1e9, 0.0, 1e9);
			if (bolFront) {
				if (fltT < vc2Front.x) {
					fltSkip = min(fltSkip, vc2Front.x - fltT + fltJitter * fltStep);
				} else if (fltT < vc2Front.y) {
					vc3Local = vc3FrontRo + vc3FrontRd * fltT;
					if (intPusherCount > 0) {
						vc3Local = (matFrontInv * vec4(vc3From, 1.0)).xyz;
						vc3F = sample_front(vc3Local);
						vc3F = vec3(push_distance(vc3F.x, objPush), vc3F.y * objPush.fltEdge, vc3F.z);
					} else {
						vc3F = sample_front(vc3Local);
					}
					float fltDustSkip = vc3F.x - fltFrontSdfMargin;
					if (fltDustSkip > 0.0) {
						// Jumps end on the same distance contour for every ray, which
						// shows as ribs on a sheer wall: keep the jitter in the jump.
						fltDustSkip *= mix(0.7, 1.0, fltJitter);
						fltStep *= mix(0.6, 1.0, fltJitter);
					}
					fltSkip = min(fltSkip, fltDustSkip);
				}
			}
			if (bolUseSdf && fltSkip > 0.0) {
				// Sphere trace through clear air.
				fltLastT = fltT;
				fltT += max(fltSkip, max(fltStep, fltStride));
				continue;
			}
			if (bolAnime) {
				// As puff_density(), from the shapes sampled above.
				float fltCloudPuff = cloud_density(vc3From, vc2S.y, 1e9, false);
				float fltDustPuff = bolFront ? front_density(vc3Local, vc3F.y, 1e9, false) : 0.0;
				vec2 vc2Puff = vec2(max(fltCloudPuff, fltDustPuff), step(fltCloudPuff, fltDustPuff));
				if (vc2Puff.x < fltAnimeDensity) {
					fltLastT = fltT;
					fltT += max(fltStep, fltStride);
					continue;
				}
				// Inside a puff: home in on where its surface is.
				float fltOut = fltLastT;
				for (int intJ = 0; intJ < 5; intJ++) {
					float fltMid = (fltOut + fltT) * 0.5;
					if (puff_density(vc3Ro + vc3Rd * fltMid).x < fltAnimeDensity) {
						fltOut = fltMid;
					} else {
						fltT = fltMid;
					}
				}
				fltEntry = fltT;
				fltHalfOpaque = fltT;
				fltTransmit = 0.0;
				bolDustHalf = vc2Puff.y > 0.5;
				if (!bolDepthHalf) {
					fltDimmed = bolRain ? exp(-rain_optical(vc3Ro, vc3Rd, 0.0, fltT)) : 1.0;
					vc3Light = anime_shade(vc3Ro + vc3Rd * fltT, vc3Rd, fltT, vc2Puff.y) * fltDimmed;
				}
				break;
			}
			if (fltT - fltLastT > fltStep * 1.5 && fltUsed > 0.3 && puff_density(vc3P).x > 0.02) {
				// A long stride ended inside cloud: go back to where the cloud began,
				// or neighbouring rays start at different depths, which shows as stripes.
				float fltOut = fltLastT;
				float fltIn = fltT;
				for (int intJ = 0; intJ < 5; intJ++) {
					float fltMid = (fltOut + fltIn) * 0.5;
					if (puff_density(vc3Ro + vc3Rd * fltMid).x > 0.02) {
						fltIn = fltMid;
					} else {
						fltOut = fltMid;
					}
				}
				fltT = fltIn + fltJitter * fltStep;
				fltLastT = fltT;
				intShortUntil = intI + 10;  // or it would stride off and land here again
				continue;
			}
			float fltLayerSigma = cloud_density(vc3From, vc2S.y, fltT, !bolDepthHalf) * fltExtinction;
			float fltDustSigma = bolFront ? front_density(vc3Local, vc3F.y, fltT, !bolDepthHalf) * fltFrontExtinction : 0.0;
			// Storm clouds are thicker, so less light gets in.
			float fltStorm = bolRain && (fltLayerSigma > 0.0 || (bolFrontStorm && fltDustSigma > 0.0)) ? rain_map(vc3P.xz).z * fltStormDark : 0.0;
			fltLayerSigma *= 1.0 + fltStorm;
			fltDustSigma *= bolFrontStorm ? 1.0 + fltStorm : 1.0;
			float fltSigma = fltLayerSigma + fltDustSigma;
			if (fltSigma > 0.00003) {
				if (fltEntry < 0.0) {
					// The cloud began somewhere in the step before this sample: take
					// its start so the entry depth does not dance with the jitter.
					fltEntry = max(fltT - fltStep, vc2Range.x);
				}
				float fltStepTransmit = exp(-fltSigma * fltStep);
				if (!bolDepthHalf) {
					float fltOptical = sun_optical_depth(vc3P) * (1.0 + 2.5 * fltStorm);
					// Rain in front dims this bit of cloud, however far in it is.
					float fltThrough = fltTransmit;
					if (bolRain) {
						fltRainOptical += rain_optical(vc3Ro, vc3Rd, fltRainTo, fltT);
						fltRainTo = fltT;
						fltThrough *= exp(-fltRainOptical);
					}
					fltDimmed += fltThrough * (1.0 - fltStepTransmit);
					// Multiple-scattering approximation (3 octaves) keeps shadowed sides
					// bright. Dust tints the light again at every bounce; cloud is white.
					float fltDustShare = fltDustSigma / fltSigma;
					vec3 vc3Albedo = mix(vc3CloudColor, vc3FrontColor, fltDustShare);
					vec3 vc3Sun = vc3Albedo * (exp(-fltOptical) * fltPhase + vc3Albedo * (0.5 * exp(-fltOptical * 0.25) * fltPhaseSoft + vc3Albedo * (0.25 * exp(-fltOptical * 0.0625) * 0.08)));
					// Powder: darkens the sun-facing rim slightly, deepens folds.
					float fltPowder = 1.0 - exp(-fltSigma * 400.0);
					vc3Sun *= mix(1.0, fltPowder, 0.5) * (1.0 + fltSilverIntensity * pow(max(fltCosSun, 0.0), 8.0));
					// Ambient: sky from above; the SDF gives a cheap "how deep inside" occlusion.
					float fltLayerHeight = clamp((vc3P.y - fltCloudBottom) / (fltCloudTop - fltCloudBottom), 0.0, 1.0);
					float fltDustHeight = clamp((vc3Local.y - vc3FrontBoxMin.y) / vc3FrontBoxSize.y, 0.0, 1.0);
					float fltHeight = mix(fltLayerHeight, fltDustHeight, fltDustShare);
					float fltAmbientOcclusion = exp(min(min(vc2S.x, vc3F.z), 0.0) / mix(900.0 * fltShadeScale, fltFrontShade, fltDustShare));
					vec3 vc3Ambient = vc3Albedo * mix(vc3AmbientBottom, vc3AmbientTop, sqrt(fltHeight)) * mix(0.35, 1.0, fltAmbientOcclusion);
					// Darkest at the base, with kilometres of cloud above it.
					vec3 vc3Scatter = vc3SunColor * vc3Sun + vc3Ambient;
					// Darkening the sky's share alone would leave the sun's colour, and storm
					// clouds would look pink beside the others: darken both by as much.
					float fltAmbientLost = 0.85 * fltStorm * (1.0 - smoothstep(0.0, 0.7, fltHeight));
					vec3 vc3Bright = vec3(0.3, 0.6, 0.1);
					vc3Scatter *= 1.0 - fltAmbientLost * dot(vc3Ambient, vc3Bright) / max(dot(vc3Scatter, vc3Bright), 1e-5);
					// Energy-conserving integration over the step.
					vc3Light += fltThrough * vc3Scatter * (1.0 - fltStepTransmit);

					// Point lights. The falloff is integrated exactly along the
					// step, so a light between two samples neither sparkles nor vanishes.
					for (int intL = 0; intL < intLightCount; intL++) {
						if (fltLightMissArray[intL] < 0.0) {
							continue;
						}
						float fltRange = vc4LightPosArray[intL].w;
						vec3 vc3ToLight = vc4LightPosArray[intL].xyz - vc3P;
						float fltFromNear = fltT - fltLightNearArray[intL];
						// Nearest point of this step to the light decides the range cut-off.
						float fltStepNear = max(abs(fltFromNear) - fltStep * 0.5, 0.0);
						float fltWindow = 1.0 - (fltLightMissArray[intL] + fltStepNear * fltStepNear) / (fltRange * fltRange);
						if (fltWindow <= 0.0) {
							continue;
						}
						float fltCore = sqrt(fltLightMissArray[intL] + vc4LightColorArray[intL].w * vc4LightColorArray[intL].w);
						float fltFrom = (fltFromNear - fltStep * 0.5) / fltCore;
						float fltTo = (fltFromNear + fltStep * 0.5) / fltCore;
						// Direct light falls off as 1/d^2, light soaking through fog as
						// 1/d. Either way brightness 1 gives 1 at a tenth of the range.
						float fltTenth = fltRange * 0.1;
						float fltFalloff = (0.25 * (atan(fltTo) - atan(fltFrom)) * fltTenth / fltCore + 0.75 * (asinh(fltTo) - asinh(fltFrom))) * fltTenth / fltStep;
						fltFalloff *= fltWindow * fltWindow;
						float fltSeen = vc4LightFlagArray[intL].x > 0.5 ? light_transmit(vc3P, vc3ToLight) : 1.0;
						float fltLightCos = dot(vc3Rd, vc3ToLight) / max(length(vc3ToLight), 1.0);
						float fltLightPhase = mix(1.0, 12.5663706 * henyey_greenstein(fltLightCos, 0.45), 0.5);
						vc3Light += vc4LightColorArray[intL].rgb * vc3Albedo * (exp(-fltViewOptical * fltLightReach - fltRainOptical) * (1.0 - fltStepTransmit) * fltFalloff * fltSeen * fltLightPhase);
					}
				}
				fltViewOptical += fltSigma * fltStep;
				float fltPrevTransmit = fltTransmit;
				fltTransmit *= fltStepTransmit;
				if (fltHalfOpaque < 0.0 && fltTransmit < 0.5) {
					// Exact point inside this step where transmittance crossed 0.5.
					fltHalfOpaque = fltT - fltStep * 0.5 + min(log(fltPrevTransmit / 0.5) / max(fltSigma, 1e-6), fltStep);
					bolDustHalf = fltDustSigma > fltLayerSigma;
				}
			}
			fltLastT = fltT;
			fltT += fltSigma > 0.00003 ? fltStep : max(fltStep, fltStride);
		}
	}

	float fltAlpha = 1.0 - fltTransmit;
	if (fltEntry >= 0.0) {
		// Where rain hides cloud, the light of that rain is seen instead.
		vec3 vc3Veil = vec3(0.0);
		if (bolRain && !bolDepthHalf && fltAlpha - fltDimmed > 0.002) {
			vec4 vc4Veil = vec4(0.0);
			if (bolHistoryValid) {
				vc4Veil = rain_history(vc3Ro + vc3Rd * 5000.0, vec2(float(vc2iColorSize.x), float(vc2iDepthSize.y)), vc2RainSize);
			}
			if (vc4Veil.a < 0.005) {
				float fltSeen;
				vc4Veil = march_rain(vc3Ro, vc3Rd, fltJitter, fltSeen);
			}
			vc3Veil = vc4Veil.rgb / max(vc4Veil.a, 0.005) * (fltAlpha - fltDimmed);
		}
		// Aerial perspective toward the horizon colour, and fade near the far limit.
		float fltFog = 1.0 - exp(-fltEntry / fltFogDistance);
		vc3Light = mix(vc3Light, vc3HorizonColor * (bolRain ? fltDimmed : fltAlpha), fltFog) + vc3Veil;
		float fltFar = 1.0 - smoothstep(fltMaxDistance * 0.6, fltMaxDistance, fltEntry);
		vc3Light *= fltFar;
		fltAlpha *= fltFar;
	}
	if (fltHalfOpaque < 0.0 && fltEntry >= 0.0) {
		fltHalfOpaque = fltT;
	}

	vec4 vc4Current = vec4(vc3Light, fltAlpha);
	if (bolDebugSteps) {
		float fltHeat = float(intStepsTaken) / float(max(intMaxSteps, 1));
		vc4Current = vec4(mix(vec3(0.05, 0.1, 0.4), vec3(1.0, 0.9, 0.2), fltHeat) * (fltHeat >= 0.999 ? vec3(1.0, 0.2, 0.2) : vec3(1.0)), 1.0);
	} else if (!bolDepthHalf && bolHistoryValid) {
		// Reproject: where was this cloud point on screen last frame?
		float fltReproDist = fltHalfOpaque >= 0.0 ? fltHalfOpaque : (fltEntry >= 0.0 ? fltEntry : fltMaxDistance * 2.0);
		vec3 vc3World = vc3Ro + vc3Rd * fltReproDist;
		if (bolDustHalf) {
			vc3World -= vc3FrontMotion;
		}
		vec4 vc4Clip = matPrevViewProj * vec4(vc3World, 1.0);
		if (vc4Clip.w > 0.0) {
			vec2 vc2PrevNdc = vc4Clip.xy / vc4Clip.w;
			vec2 vc2PrevUv = vec2(vc2PrevNdc.x * 0.5 + 0.5, 0.5 - vc2PrevNdc.y * 0.5);
			if (all(greaterThanEqual(vc2PrevUv, vec2(0.0))) && all(lessThanEqual(vc2PrevUv, vec2(1.0)))) {
				vec2 vc2HistSize = vec2(textureSize(texHistory, 0));
				float fltColorWidth = float(vc2iColorSize.x);
				vec2 vc2ColorUv = vec2(clamp(vc2PrevUv.x * fltColorWidth, 0.5, fltColorWidth - 0.5) / vc2HistSize.x, vc2PrevUv.y);
				vec4 vc4History = textureLod(texHistory, vc2ColorUv, 0.0) / vec4(fltColorEncode, fltColorEncode, fltColorEncode, 1.0);
				// Disocclusion check against last frame's stored depth.
				ivec2 vc2iDepthPixel = min(ivec2(vc2PrevUv * vec2(vc2iDepthSize)), vc2iDepthSize - 1) + ivec2(vc2iColorSize.x, 0);
				float fltPrevEntry = decode_depth(unpack16(texelFetch(texHistory, vc2iDepthPixel, 0).rg));
				float fltBlend = fltHistoryBlend;
				if ((fltPrevEntry < 0.0) != (fltEntry < 0.0)) {
					fltBlend *= 0.5;
				}
				// A light that just flashed (or went out) must not smear over frames.
				fltBlend *= 1.0 - fltLightChange;
				// Nor may cloud that is being pushed about.
				fltBlend *= 1.0 - 0.45 * fltPushChange;
				vc4Current = mix(vc4Current, vc4History, fltBlend);
			}
		}
	}
	if (bolDepthHalf) {
		COLOR = vec4(pack16(encode_depth(fltEntry)), pack16(encode_depth(fltHalfOpaque)));
	} else {
		COLOR = vec4(vc4Current.rgb * fltColorEncode, vc4Current.a);
	}
	}
}
