// WebClouds resolve pass (canvas_item, WebGL 2 safe), only used with bolSpread.
//
// The march drew a quarter of the pixels this frame, a different quarter each time.
// This puts them into the cloud image and keeps the rest from last frame, moved to
// where they are now. The image has the layout of web_cloud_march, so the composite
// reads it the same way.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler2D texMarch : filter_linear, repeat_disable;    // left = colour, right = depth
uniform sampler2D texHistory : filter_linear, repeat_disable;  // the whole image, last frame

uniform ivec2 vc2iColorSize = ivec2(8, 8);
uniform ivec2 vc2iSpreadPixel = ivec2(0);
uniform mat3 matCamBasis;
uniform mat4 matInvProjection;
uniform mat4 matPrevViewProj;
uniform vec3 vc3CamPos;
uniform bool bolHistoryValid = false;
uniform float fltMaxDistance = 45000.0;
uniform float fltDepthEncodeMax = 80000.0;
// How much of last frame stays: in a pixel drawn this frame, and in the others.
uniform float fltKeepDrawn = 0.7;
uniform float fltKeepOthers = 0.995;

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

void fragment() {
	ivec2 vc2iHalf = (vc2iColorSize + 1) / 2;
	ivec2 vc2iTexel = ivec2(UV * vec2(float(vc2iColorSize.x + vc2iHalf.x), float(vc2iColorSize.y)));
	if (vc2iTexel.x >= vc2iColorSize.x) {
		// Depth is drawn whole every frame, and below it the rain, if there is any.
		ivec2 vc2iFrom = ivec2(vc2iTexel.x - vc2iColorSize.x + vc2iHalf.x, vc2iTexel.y);
		COLOR = vc2iFrom.y < textureSize(texMarch, 0).y ? texelFetch(texMarch, vc2iFrom, 0) : vec4(0.0);
	} else {
		// The drawn pixels nearest to this one, blended.
		vec2 vc2At = clamp((vec2(vc2iTexel - vc2iSpreadPixel) + 1.0) * 0.5, vec2(0.5), vec2(vc2iHalf) - 0.5);
		vec4 vc4Current = textureLod(texMarch, vc2At / vec2(textureSize(texMarch, 0)), 0.0);
		if (bolHistoryValid) {
			vec2 vc2Uv = (vec2(vc2iTexel) + 0.5) / vec2(vc2iColorSize);
			vec4 vc4Depth = texelFetch(texMarch, min(vc2iTexel / 2, vc2iHalf - 1) + ivec2(vc2iHalf.x, 0), 0);
			float fltEntry = decode_depth(unpack16(vc4Depth.rg));
			float fltHalfOpaque = decode_depth(unpack16(vc4Depth.ba));
			float fltDistance = fltHalfOpaque >= 0.0 ? fltHalfOpaque : (fltEntry >= 0.0 ? fltEntry : fltMaxDistance * 2.0);
			vec4 vc4View = matInvProjection * vec4(vc2Uv.x * 2.0 - 1.0, 1.0 - vc2Uv.y * 2.0, 0.5, 1.0);
			vec3 vc3World = vc3CamPos + normalize(matCamBasis * (vc4View.xyz / vc4View.w)) * fltDistance;
			vec4 vc4Clip = matPrevViewProj * vec4(vc3World, 1.0);
			vec2 vc2Prev = vec2(vc4Clip.x, -vc4Clip.y) / max(vc4Clip.w, 1e-6) * 0.5 + 0.5;
			if (vc4Clip.w > 0.0 && all(greaterThanEqual(vc2Prev, vec2(0.0))) && all(lessThanEqual(vc2Prev, vec2(1.0)))) {
				vec2 vc2Size = vec2(vc2iColorSize);
				vec2 vc2Pixel = clamp(vc2Prev * vc2Size, vec2(0.5), vc2Size - 0.5);
				vec4 vc4History = textureLod(texHistory, vc2Pixel / vec2(textureSize(texHistory, 0)), 0.0);
				ivec2 vc2iPrevDepth = min(ivec2(vc2Prev * vec2(vc2iHalf)), vc2iHalf - 1) + ivec2(vc2iColorSize.x, 0);
				float fltPrevEntry = decode_depth(unpack16(texelFetch(texHistory, vc2iPrevDepth, 0).rg));
				bool bolDrawn = vc2iTexel - vc2iTexel / 2 * 2 == vc2iSpreadPixel;
				float fltKeep = bolDrawn ? fltKeepDrawn : fltKeepOthers;
				if ((fltPrevEntry < 0.0) != (fltEntry < 0.0)) {
					// Cloud has come into view here, or gone.
					fltKeep *= 0.6;
				}
				vc4Current = mix(vc4Current, vc4History, fltKeep);
			}
		}
		COLOR = vc4Current;
	}
}
