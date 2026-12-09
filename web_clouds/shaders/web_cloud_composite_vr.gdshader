// WebClouds VR composite: full-screen quad drawn once per eye (multiview).
// The clouds were raymarched once from the head with a view covering both
// eyes; each eye pixel finds its spot in that shared image by its WORLD
// DIRECTION (matCloudViewProjDir), so both eyes see the same clouds without a
// second raymarch. The depth test uses this eye's own scene depth.
// Also works with a single flat camera (no XR).
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled, blend_mix;

uniform sampler2D texSceneDepth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D texCloud : filter_nearest, repeat_disable;
// Cloud view projection times the head rotation, no translation: maps a world
// direction to the shared cloud image.
uniform mat4 matCloudViewProjDir;

uniform float fltDepthEncodeMax = 80000.0;
uniform float fltColorDecode = 1.0;
uniform float fltCameraFar = 4000.0;
// 0 = hard (cloud fully in front of a mesh once the mesh is behind the cloud entry),
// 1 = soft (mesh fogs gradually as it sinks into the cloud).
uniform bool bolSoftDepth = true;
uniform float fltMinSoftThickness = 60.0;
uniform float fltCloudOpacity = 1.0;
#include "res://web_clouds/shaders/web_cloud_shadow.gdshaderinc"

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
	bool bolSky = fltSceneDist >= fltCameraFar * 0.995;
	// Cloud shadow on the mesh at this pixel (none on the sky).
	float fltShadow = 0.0;
	if (!bolSky && bolCloudShadows) {
		vec3 vc3WorldPos = (INV_VIEW_MATRIX * vec4(vc3ViewPos, 1.0)).xyz;
		fltShadow = cloud_shadow(vc3WorldPos) * fltShadowStrength * fltCloudOpacity;
	}

	// This eye's ray for this pixel (a point halfway into the depth range: only
	// the direction matters), turned into a world direction.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 vc3RayNdc = vec3(SCREEN_UV, 0.5) * 2.0 - 1.0;
#else
	vec3 vc3RayNdc = vec3(SCREEN_UV * 2.0 - 1.0, 0.5);
#endif
	vec4 vc4RayView = INV_PROJECTION_MATRIX * vec4(vc3RayNdc, 1.0);
	vec3 vc3RayWorld = normalize((INV_VIEW_MATRIX * vec4(normalize(vc4RayView.xyz / vc4RayView.w), 0.0)).xyz);

	// Where that direction lands in the shared cloud image.
	vec4 vc4CloudClip = matCloudViewProjDir * vec4(vc3RayWorld, 0.0);
	vec2 vc2CloudUv = vec2(-1.0);
	if (vc4CloudClip.w > 1e-5) {
		vec2 vc2CloudNdc = vc4CloudClip.xy / vc4CloudClip.w;
		// The cloud image has y down.
		vc2CloudUv = vec2(vc2CloudNdc.x * 0.5 + 0.5, 0.5 - vc2CloudNdc.y * 0.5);
	}
	bool bolInsideImage = all(greaterThanEqual(vc2CloudUv, vec2(0.0))) && all(lessThanEqual(vc2CloudUv, vec2(1.0)));

	ivec2 vc2iSize = textureSize(texCloud, 0);
	ivec2 vc2iHalf = ivec2(vc2iSize.x / 2, vc2iSize.y);
	vec2 vc2Pos = vc2CloudUv * vec2(vc2iHalf) - 0.5;
	ivec2 vc2iBase = ivec2(floor(vc2Pos));
	vec2 vc2Frac = vc2Pos - floor(vc2Pos);

	vec4 vc4Sum = vec4(0.0);
	float fltDebug = 0.0;
	for (int intTap = 0; intTap < 4; intTap++) {
		ivec2 vc2iOffset = ivec2(intTap & 1, intTap >> 1);
		ivec2 vc2iTap = clamp(vc2iBase + vc2iOffset, ivec2(0), vc2iHalf - 1);
		vec2 vc2W = mix(1.0 - vc2Frac, vc2Frac, vec2(vc2iOffset));
		float fltWeight = vc2W.x * vc2W.y;
		vec4 vc4Col = texelFetch(texCloud, vc2iTap, 0);
		vec4 vc4Dep = texelFetch(texCloud, vc2iTap + ivec2(vc2iHalf.x, 0), 0);
		float fltEntry = decode_depth(unpack16(vc4Dep.rg));
		float fltHalf = decode_depth(unpack16(vc4Dep.ba));
		// How much of this cloud sample lies in front of the mesh.
		float fltVisible = 1.0;
		if (!bolSky) {
			if (fltEntry < 0.0) {
				fltVisible = 0.0;
			} else if (bolSoftDepth) {
				float fltThickness = max(2.0 * (max(fltHalf, fltEntry) - fltEntry), fltMinSoftThickness);
				fltVisible = clamp((fltSceneDist - fltEntry) / fltThickness, 0.0, 1.0);
			} else {
				fltVisible = fltSceneDist > fltEntry ? 1.0 : 0.0;
			}
		}
		vc4Sum += (bolInsideImage ? fltWeight * fltVisible : 0.0) * vc4Col;
		fltDebug += fltWeight * (intDebugView == 1 ? (fltEntry < 0.0 ? 1.0 : fltEntry / 20000.0) : fltVisible);
	}
	if (intDebugView > 0) {
		ALBEDO = vec3(fltDebug);
		ALPHA = 1.0;
	} else {
		// Result = cloud + scene * (1 - shadow) * (1 - cloud alpha).
		float fltCloudAlpha = clamp(vc4Sum.a * fltCloudOpacity, 0.0, 1.0);
		vec3 vc3Cloud = vc4Sum.rgb * fltColorDecode * fltCloudOpacity;
		float fltAlpha = fltShadow + fltCloudAlpha - fltShadow * fltCloudAlpha;
		ALBEDO = vc3Cloud / max(fltAlpha, 1e-4);
		ALPHA = fltAlpha;
	}
}
