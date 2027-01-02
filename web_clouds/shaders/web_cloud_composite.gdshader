// WebClouds composite: full-screen quad in the main 3D scene (Compatibility).
// Upsamples the low-resolution cloud image and hides or fogs cloud against
// meshes using the rough cloud depth from the raymarch pass and the scene depth.
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled, blend_mix;

uniform sampler2D texSceneDepth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D texCloud : filter_nearest, repeat_disable;

// Size of the colour part of texCloud; the half-size depth part sits right of it.
uniform ivec2 vc2iColorSize = ivec2(8, 8);
uniform float fltDepthEncodeMax = 80000.0;
uniform float fltColorDecode = 1.0;
uniform float fltCameraFar = 4000.0;
// 0 = hard (cloud fully in front of a mesh once the mesh is behind the cloud entry),
// 1 = soft (mesh fogs gradually as it sinks into the cloud).
uniform bool bolSoftDepth = true;
uniform float fltMinSoftThickness = 60.0;
uniform float fltCloudOpacity = 1.0;
// Outlines of the anime style, found where the cloud depth jumps. 0 = none.
uniform float fltInkStrength = 0.0;
uniform vec3 vc3InkColor = vec3(0.1, 0.14, 0.28);
#include "res://web_clouds/shaders/web_cloud_shadow.gdshaderinc"
// Haze already on the picture, per metre: shadows darken the land behind it, not the haze.
uniform float fltShadowHaze = 0.0;
// Haze is about this much brighter than sunlit land.
const float fltHazeBrightness = 3.0;
// Water is see-through, so it is not in the depth texture: its height, for the shadows and clouds on it.
uniform bool bolWater = false;
uniform float fltWaterHeight = 0.0;
#include "res://web_clouds/shaders/web_cloud_rain.gdshaderinc"
uniform float fltGroundDark = 0.75;  // how much darker meshes are under cloud

uniform int intDebugView = 0; // 1 = cloud entry depth, 2 = mesh visibility factor

const float fltNoCloud = -1.0;

float unpack16(vec2 vc2V) {
	return (floor(vc2V.x * 255.0 + 0.5) + vc2V.y) / 255.0;
}

float decode_depth(float fltEnc) {
	if (fltEnc > 0.997) {
		return fltNoCloud;
	}
	return (exp2(fltEnc * log2(1.0 + fltDepthEncodeMax / 50.0)) - 1.0) * 50.0;
}

// Entry distance at one depth pixel; no cloud counts as very far.
float entry_at(ivec2 vc2iPixel, ivec2 vc2iDepthSize) {
	vec4 vc4Dep = texelFetch(texCloud, clamp(vc2iPixel, ivec2(0), vc2iDepthSize - 1) + ivec2(vc2iColorSize.x, 0), 0);
	float fltEntry = decode_depth(unpack16(vc4Dep.rg));
	return fltEntry < 0.0 ? 1e6 : fltEntry;
}

// 1 where something clearly nearer than its neighbours ends: a puff's outline.
float ink_at(ivec2 vc2iPixel, ivec2 vc2iDepthSize) {
	float fltHere = entry_at(vc2iPixel, vc2iDepthSize);
	float fltAcross = entry_at(vc2iPixel + ivec2(1, 0), vc2iDepthSize) - fltHere;
	float fltBack = entry_at(vc2iPixel - ivec2(1, 0), vc2iDepthSize) - fltHere;
	float fltDown = entry_at(vc2iPixel + ivec2(0, 1), vc2iDepthSize) - fltHere;
	float fltUp = entry_at(vc2iPixel - ivec2(0, 1), vc2iDepthSize) - fltHere;
	// A slope rises on one side and falls on the other; only a jump adds up.
	float fltJump = max(max(fltAcross, fltBack) + min(min(fltAcross, fltBack), 0.0), max(fltDown, fltUp) + min(min(fltDown, fltUp), 0.0));
	return smoothstep(0.05, 0.12, fltJump / (fltHere + 400.0)) * (1.0 - smoothstep(9000.0, 24000.0, fltHere));
}

// Light lost by a mesh below the clouds: sunlight where its ray came through
// them, sky light from straight above.
float under_cloud(vec3 vc3P) {
	float fltSky = rain_map(vc3P.xz).y;
	float fltSun = rain_map(rain_sun_entry(vc3P)).x;
	return 1.0 - mix(fltSky, fltSun, 0.6);
}

// How opaque the rain is between the camera and a mesh.
float rain_before(vec3 vc3Ro, vec3 vc3Rd, float fltDist) {
	vec2 vc2Range = rain_range(vc3Ro, vc3Rd, min(fltDist, fltRainMapSize * 0.5));
	if (vc2Range.x >= vc2Range.y) {
		return 0.0;
	}
	float fltStep = (vc2Range.y - vc2Range.x) / 18.0;
	float fltOptical = 0.0;
	for (int intI = 0; intI < 18; intI++) {
		vec3 vc3P = vc3Ro + vc3Rd * (vc2Range.x + (float(intI) + 0.5) * fltStep);
		vec4 vc4Map = rain_map(rain_source(vc3P));
		fltOptical += rain_extinction(vc4Map.z) * rain_below(vc3P.y, vc4Map.w) * fltStep;
	}
	return 1.0 - exp(-fltOptical);
}

// The rain image, smoothed up from half size.
vec4 rain_image(vec2 vc2Uv) {
	ivec2 vc2iHalf = (vc2iColorSize + 1) / 2;
	ivec2 vc2iCorner = ivec2(vc2iColorSize.x, vc2iHalf.y);
	ivec2 vc2iSize = ivec2(vc2iHalf.x, max(vc2iColorSize.y - vc2iHalf.y, 1));
	vec2 vc2Pos = vc2Uv * vec2(vc2iSize) - 0.5;
	ivec2 vc2iBase = ivec2(floor(vc2Pos));
	vec2 vc2Frac = fract(vc2Pos);
	vec4 vc4Sum = vec4(0.0);
	for (int intTap = 0; intTap < 4; intTap++) {
		ivec2 vc2iOffset = ivec2(intTap & 1, intTap >> 1);
		vec2 vc2W = mix(1.0 - vc2Frac, vc2Frac, vec2(vc2iOffset));
		vc4Sum += vc2W.x * vc2W.y * texelFetch(texCloud, clamp(vc2iBase + vc2iOffset, ivec2(0), vc2iSize - 1) + vc2iCorner, 0);
	}
	return vc4Sum;
}

void vertex() {
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
}

void fragment() {
	// Scene distance along the view ray. Compatibility uses OpenGL NDC
	// (z in -1..1); Forward+ and Mobile use Vulkan NDC (z in 0..1, reversed).
	float fltRawDepth = texture(texSceneDepth, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 vc3Ndc = vec3(SCREEN_UV, fltRawDepth) * 2.0 - 1.0;
#else
	vec3 vc3Ndc = vec3(SCREEN_UV * 2.0 - 1.0, fltRawDepth);
#endif
	vec4 vc4View = INV_PROJECTION_MATRIX * vec4(vc3Ndc, 1.0);
	vec3 vc3ViewPos = vc4View.xyz / vc4View.w;
	float fltSceneDist = length(vc3ViewPos);
	if (bolWater && CAMERA_POSITION_WORLD.y > fltWaterHeight) {
		// Looking down through the water: stop at its surface, not at the ground below.
		float fltDown = -(INV_VIEW_MATRIX * vec4(vc3ViewPos / fltSceneDist, 0.0)).y;
		float fltWaterDist = (CAMERA_POSITION_WORLD.y - fltWaterHeight) / max(fltDown, 1e-6);
		if (fltWaterDist < fltSceneDist) {
			vc3ViewPos *= fltWaterDist / fltSceneDist;
			fltSceneDist = fltWaterDist;
		}
	}
	bool bolSky = fltSceneDist >= fltCameraFar * 0.995;
	// Cloud shadow on the mesh at this pixel (none on the sky).
	float fltShadow = 0.0;
	vec3 vc3ScenePos = (INV_VIEW_MATRIX * vec4(vc3ViewPos, 1.0)).xyz;
	if (!bolSky && bolCloudShadows) {
		fltShadow = cloud_shadow(vc3ScenePos) * fltShadowStrength * fltCloudOpacity;
	}
	if (!bolSky && bolRain) {
		// The weather map knows the shadow below the clouds already.
		float fltAbove = smoothstep(fltRainBase - 400.0, fltRainBase + 200.0, vc3ScenePos.y);
		fltShadow = mix(max(under_cloud(vc3ScenePos) * fltGroundDark * fltCloudOpacity, fltShadow), fltShadow, fltAbove);
	}
	if (fltShadow > 0.0 && fltShadowHaze > 0.0) {
		// The share of this pixel's light that comes from the land. Worked out in
		// light, where haze adds up, and not in the colours of a screen.
		float fltClear = exp(-fltSceneDist * fltShadowHaze);
		float fltLand = fltClear / (fltClear + fltHazeBrightness * (1.0 - fltClear));
		fltShadow = 1.0 - pow(1.0 - (1.0 - pow(1.0 - fltShadow, 2.2)) * fltLand, 1.0 / 2.2);
	}

	// Colour: 4 weighted taps. The cloud image has y down like the screen.
	vec2 vc2Pos = SCREEN_UV * vec2(vc2iColorSize) - 0.5;
	ivec2 vc2iBase = ivec2(floor(vc2Pos));
	vec2 vc2Frac = fract(vc2Pos);
	// Depth: the same at half size, to the right of the colour.
	ivec2 vc2iDepthSize = (vc2iColorSize + 1) / 2;
	vec2 vc2DepthPos = SCREEN_UV * vec2(vc2iDepthSize) - 0.5;
	ivec2 vc2iDepthBase = ivec2(floor(vc2DepthPos));
	vec2 vc2DepthFrac = fract(vc2DepthPos);

	vec4 vc4Sum = vec4(0.0);
	float fltVisibleSum = 0.0;
	float fltVisibleWeight = 0.0;
	float fltDebug = 0.0;
	float fltInk = 0.0;
	for (int intTap = 0; intTap < 4; intTap++) {
		ivec2 vc2iOffset = ivec2(intTap & 1, intTap >> 1);
		vec2 vc2W = mix(1.0 - vc2Frac, vc2Frac, vec2(vc2iOffset));
		vc4Sum += vc2W.x * vc2W.y * texelFetch(texCloud, clamp(vc2iBase + vc2iOffset, ivec2(0), vc2iColorSize - 1), 0);
		vec2 vc2D = mix(1.0 - vc2DepthFrac, vc2DepthFrac, vec2(vc2iOffset));
		if (fltInkStrength > 0.0) {
			fltInk += vc2D.x * vc2D.y * ink_at(vc2iDepthBase + vc2iOffset, vc2iDepthSize);
		}
		if (bolSky && intDebugView == 0) {
			continue;
		}
		// Never quite zero, so a cloud seen by only one tap still counts.
		float fltWeight = vc2D.x * vc2D.y + 1e-3;
		vec4 vc4Dep = texelFetch(texCloud, clamp(vc2iDepthBase + vc2iOffset, ivec2(0), vc2iDepthSize - 1) + ivec2(vc2iColorSize.x, 0), 0);
		float fltEntry = decode_depth(unpack16(vc4Dep.rg));
		float fltHalf = decode_depth(unpack16(vc4Dep.ba));
		fltDebug += fltWeight * (fltEntry < 0.0 ? 1.0 : fltEntry / 20000.0);
		if (fltEntry < 0.0) {
			continue;  // no cloud here, so it says nothing about where cloud is
		}
		// How much of the cloud at this tap lies in front of the mesh. Blending
		// this, not the depths, keeps edges free of in-between distances.
		float fltVisible = 1.0;
		if (bolSoftDepth) {
			float fltThickness = max(2.0 * (max(fltHalf, fltEntry) - fltEntry), fltMinSoftThickness);
			fltVisible = clamp((fltSceneDist - fltEntry) / fltThickness, 0.0, 1.0);
		} else {
			fltVisible = fltSceneDist > fltEntry ? 1.0 : 0.0;
		}
		fltVisibleSum += fltWeight * fltVisible;
		fltVisibleWeight += fltWeight;
	}
	float fltInFront = bolSky ? 1.0 : (fltVisibleWeight > 0.0 ? fltVisibleSum / fltVisibleWeight : 0.0);
	if (fltInkStrength > 0.0) {
		vc4Sum.rgb = mix(vc4Sum.rgb, vc3InkColor * vc4Sum.a / fltColorDecode, smoothstep(0.1, 1.0, fltInk) * fltInkStrength);
	}
	vc4Sum *= fltInFront;
	if (intDebugView == 2) {
		fltDebug = fltInFront;
	}
	if (intDebugView > 0) {
		ALBEDO = vec3(fltDebug);
		ALPHA = 1.0;
	} else {
		// Result = cloud + scene * (1 - shadow) * (1 - cloud alpha), written as
		// one blend_mix colour + alpha.
		float fltCloudAlpha = clamp(vc4Sum.a * fltCloudOpacity, 0.0, 1.0);
		vec3 vc3Cloud = vc4Sum.rgb * fltColorDecode * fltCloudOpacity;
		if (bolRain) {
			vec4 vc4Rain = rain_image(SCREEN_UV) * vec4(vec3(fltColorDecode), 1.0);
			if (!bolSky && vc4Rain.a > 1e-3) {
				// Only the rain in front of the mesh, in the colour it has here.
				float fltBefore = rain_before(CAMERA_POSITION_WORLD, (vc3ScenePos - CAMERA_POSITION_WORLD) / max(fltSceneDist, 1e-3), fltSceneDist);
				vc4Rain *= min(fltBefore / vc4Rain.a, 1.0);
			}
			vc4Rain *= fltCloudOpacity;
			// The cloud image already has the rain in front of the cloud in it.
			vc3Cloud += (1.0 - fltCloudAlpha) * vc4Rain.rgb;
			fltCloudAlpha = 1.0 - (1.0 - fltCloudAlpha) * (1.0 - vc4Rain.a);
		}
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
		// The clouds are made in the colours of a screen, which Compatibility turns
		// into light by itself and blends as they are. Here that has to be done.
		vec3 vc3Screen = vc3Cloud / max(fltCloudAlpha, 1e-4);
		vc3Cloud = vc3Screen * (vc3Screen * (vc3Screen * 0.305306011 + 0.682171111) + 0.012522878) * fltCloudAlpha;
		fltShadow = 1.0 - pow(1.0 - fltShadow, 2.2);
#endif
		float fltAlpha = fltShadow + fltCloudAlpha - fltShadow * fltCloudAlpha;
		ALBEDO = vc3Cloud / max(fltAlpha, 1e-4);
		ALPHA = fltAlpha;
	}
}
