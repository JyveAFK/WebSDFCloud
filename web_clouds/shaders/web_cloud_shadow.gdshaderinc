// WebClouds: cloud shadows on meshes, shared by the composite shaders.
// March from a mesh's world position toward the sun through the cloud slab,
// summing base density from the shape volume (no detail noise: soft shadows).

#include "res://web_clouds/shaders/web_cloud_front.gdshaderinc"
#include "res://web_shared/shaders/web_push.gdshaderinc"

uniform bool bolCloudShadows = false;
uniform bool bolCloudLayer = true;      // the repeating cloud tile casts shadows
uniform sampler3D texShape : filter_linear, repeat_enable;
uniform float fltTileSize = 20000.0;
uniform float fltCloudBottom = 600.0;   // local (scene) heights
uniform float fltCloudTop = 6600.0;
uniform vec2 vc2ShapeOffset = vec2(0.0); // floating origin, wrapped to one tile
uniform float fltShapeSizeY = 48.0;
uniform vec3 vc3SunDir = vec3(0.4, 0.55, 0.3);
uniform float fltShadowStrength = 0.6;
uniform float fltShadowDensity = 0.003;
uniform int intShadowSteps = 6;

// Longest stretch of sun ray through the slab that is sampled (metres).
const float fltShadowMaxRay = 9000.0;

float shadow_base_density(vec3 vc3P) {
	float fltEdge = 1.0;
	if (intPusherCount > 0) {
		Push objPush = push_at(vc3P);
		vc3P = objPush.vc3From;
		fltEdge = objPush.fltEdge;
	}
	float fltV = clamp((vc3P.y - fltCloudBottom) / (fltCloudTop - fltCloudBottom), 0.5 / fltShapeSizeY, 1.0 - 0.5 / fltShapeSizeY);
	vec3 vc3Uvw = vec3((vc3P.x + vc2ShapeOffset.x) / fltTileSize, fltV, (vc3P.z + vc2ShapeOffset.y) / fltTileSize);
	return texture(texShape, vc3Uvw).g * fltEdge;
}

// Base density times metres along the sun ray, through the cloud tile.
float layer_shadow_depth(vec3 vc3WorldPos) {
	if (!bolCloudLayer || vc3WorldPos.y > fltCloudTop) {
		return 0.0;
	}
	float fltT0 = max((fltCloudBottom - vc3WorldPos.y) / vc3SunDir.y, 0.0);
	float fltT1 = min((fltCloudTop - vc3WorldPos.y) / vc3SunDir.y, fltT0 + fltShadowMaxRay);
	if (fltT1 <= fltT0) {
		return 0.0;
	}
	float fltStep = (fltT1 - fltT0) / float(intShadowSteps);
	float fltOptical = 0.0;
	for (int intI = 0; intI < 16; intI++) {
		if (intI >= intShadowSteps) {
			break;
		}
		fltOptical += shadow_base_density(vc3WorldPos + vc3SunDir * (fltT0 + (float(intI) + 0.5) * fltStep)) * fltStep;
	}
	return fltOptical;
}

// The same through the storm front.
float front_shadow_depth(vec3 vc3WorldPos) {
	if (!bolFront) {
		return 0.0;
	}
	vec3 vc3Ro = (matFrontInv * vec4(vc3WorldPos, 1.0)).xyz;
	vec3 vc3Rd = (matFrontInv * vec4(vc3SunDir, 0.0)).xyz;
	vec2 vc2Range = front_range(vc3Ro, vc3Rd, fltShadowMaxRay);
	if (vc2Range.y <= vc2Range.x) {
		return 0.0;
	}
	float fltStep = (vc2Range.y - vc2Range.x) / float(intShadowSteps);
	float fltOptical = 0.0;
	for (int intI = 0; intI < 16; intI++) {
		if (intI >= intShadowSteps) {
			break;
		}
		float fltT = vc2Range.x + (float(intI) + 0.5) * fltStep;
		vec3 vc3Local = vc3Ro + vc3Rd * fltT;
		float fltEdge = 1.0;
		if (intPusherCount > 0) {
			Push objPush = push_at(vc3WorldPos + vc3SunDir * fltT);
			vc3Local = (matFrontInv * vec4(objPush.vc3From, 1.0)).xyz;
			fltEdge = objPush.fltEdge;
		}
		fltOptical += sample_front(vc3Local).y * fltEdge * fltStep;
	}
	return fltOptical;
}

// 0 = full sun, 1 = fully shadowed by cloud (before fltShadowStrength).
float cloud_shadow(vec3 vc3WorldPos) {
	if (!bolCloudShadows || vc3SunDir.y < 0.02) {
		return 0.0;
	}
	return 1.0 - exp(-(layer_shadow_depth(vc3WorldPos) + front_shadow_depth(vc3WorldPos)) * fltShadowDensity);
}
