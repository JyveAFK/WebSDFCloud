// WebClouds raymarch pass (canvas_item, WebGL 2 safe: no compute, no MRT).
//
// Drawn on a full-rect ColorRect inside a reduced-resolution SubViewport that is
// TWICE as wide as the cloud image:
//   left half  = cloud colour (premultiplied, HDR) blended with last frame
//   right half = rough cloud depth: entry distance (RG) and the distance where
//                the cloud becomes 50% opaque (BA), each packed into 16 bits
//
// Empty space is skipped by sphere tracing the baked signed distance field.
shader_type canvas_item;
render_mode blend_disabled, unshaded;

uniform sampler3D texShape : filter_linear, repeat_enable;        // R = SDF, G = base density
uniform sampler3D texDetailLow : filter_linear, repeat_enable;    // billows
uniform sampler3D texDetailHigh : filter_linear, repeat_enable;   // wisps
uniform sampler2D texHistory : filter_linear, repeat_disable;     // previous frame (same layout)

// Volume
uniform float fltTileSize = 20000.0;
// Slab heights in LOCAL (scene) coordinates: the script subtracts the floating-origin offset.
uniform float fltCloudBottom = 600.0;
uniform float fltCloudTop = 6600.0;
// Floating-origin offset in X/Z, wrapped to one tile so it stays small and precise.
uniform vec2 vc2ShapeOffset = vec2(0.0);
uniform float fltShapeSizeY = 48.0;
uniform float fltSdfRange = 2500.0;
uniform float fltSdfMargin = 400.0;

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

// March
uniform int intMaxSteps = 96;
uniform int intLightSteps = 5;
uniform float fltStepBase = 70.0;         // metres, near the camera
uniform float fltStepGrowth = 0.00005;    // step grows with distance
uniform float fltMaxDistance = 45000.0;
uniform float fltFogDistance = 30000.0;

// Debug
uniform bool bolUseSdf = true;            // off = plain fixed-step march (for comparison)
uniform bool bolDebugSteps = false;       // colour = step count heatmap

// Temporal
uniform int intFrame = 0;
uniform bool bolHistoryValid = false;
uniform float fltHistoryBlend = 0.9;
uniform float fltColorEncode = 1.0;       // 1 with HDR viewports; < 1 when storing 8-bit
uniform float fltDepthEncodeMax = 80000.0;

const float fltNoCloud = -1.0;

float ign(vec2 vc2Pixel) {
	// Interleaved gradient noise, a cheap blue-ish noise for ray jitter.
	return fract(52.9829189 * fract(dot(vc2Pixel, vec2(0.06711056, 0.00583715))));
}

vec3 shape_uvw(vec3 vc3P) {
	float fltV = clamp((vc3P.y - fltCloudBottom) / (fltCloudTop - fltCloudBottom), 0.5 / fltShapeSizeY, 1.0 - 0.5 / fltShapeSizeY);
	return vec3((vc3P.x + vc2ShapeOffset.x) / fltTileSize, fltV, (vc3P.z + vc2ShapeOffset.y) / fltTileSize);
}

vec2 sample_shape(vec3 vc3P) {
	// x = signed distance (metres), y = base density
	vec2 vc2Raw = texture(texShape, shape_uvw(vc3P)).rg;
	return vec2((vc2Raw.r * 2.0 - 1.0) * fltSdfRange, vc2Raw.g);
}

float remap01(float fltV, float fltLo, float fltHi) {
	return clamp((fltV - fltLo) / max(fltHi - fltLo, 1e-4), 0.0, 1.0);
}

float cloud_density(vec3 vc3P, float fltBase, float fltDist, bool bolWisps) {
	if (fltBase <= 0.0) {
		return 0.0;
	}
	float fltLow = texture(texDetailLow, (vc3P + vc3DetailOffsetLow) * fltDetailScaleLow).r;
	float fltD = remap01(fltBase, (1.0 - fltLow) * fltErosion, 1.0);
	if (bolWisps && fltD > 0.0 && fltDist < fltDetailFadeStart * 2.0) {
		float fltHigh = texture(texDetailHigh, (vc3P + vc3DetailOffsetHigh) * fltDetailScaleHigh).r;
		float fltWispAmount = fltEdgeErosion * (1.0 - smoothstep(fltDetailFadeStart, fltDetailFadeStart * 2.0, fltDist));
		fltD = remap01(fltD, (1.0 - fltHigh) * fltWispAmount * (1.0 - fltD), 1.0);
	}
	return fltD;
}

float henyey_greenstein(float fltCos, float fltG) {
	float fltG2 = fltG * fltG;
	return (1.0 - fltG2) / (12.5663706 * pow(max(1.0 + fltG2 - 2.0 * fltG * fltCos, 1e-4), 1.5));
}

// Optical depth toward the sun, base shape only (cheap). Exponential steps.
float sun_optical_depth(vec3 vc3P) {
	float fltOptical = 0.0;
	float fltT = 0.0;
	float fltStep = 90.0;
	for (int intI = 0; intI < 8; intI++) {
		if (intI >= intLightSteps) {
			break;
		}
		fltT += fltStep;
		vec3 vc3Q = vc3P + vc3SunDir * (fltT - fltStep * 0.5);
		if (vc3Q.y > fltCloudTop) {
			break;
		}
		vec2 vc2S = sample_shape(vc3Q);
		if (vc2S.x > fltStep * 2.0) {
			// The SDF says the rest of this direction is clear for a while.
			fltStep *= 2.0;
			continue;
		}
		fltOptical += cloud_density(vc3Q, vc2S.y, 1e9, false) * fltStep;
		fltStep *= 2.0;
	}
	return fltOptical * fltExtinction;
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
	bool bolDepthHalf = UV.x >= 0.5;
	vec2 vc2Uv = vec2(fract(UV.x * 2.0), UV.y);
	vec2 vc2Pixel = floor(FRAGCOORD.xy);

	// Camera ray (canvas UV has y down).
	vec2 vc2Ndc = vec2(vc2Uv.x * 2.0 - 1.0, 1.0 - vc2Uv.y * 2.0);
	vec4 vc4View = matInvProjection * vec4(vc2Ndc, 0.5, 1.0);
	vec3 vc3Rd = normalize(matCamBasis * (vc4View.xyz / vc4View.w));
	vec3 vc3Ro = vc3CamPos;

	vec2 vc2Range = slab_range(vc3Ro, vc3Rd);
	float fltCosSun = dot(vc3Rd, vc3SunDir);
	float fltPhase = mix(henyey_greenstein(fltCosSun, 0.75), henyey_greenstein(fltCosSun, -0.2), 0.35);
	float fltPhaseSoft = henyey_greenstein(fltCosSun, 0.3);

	float fltJitter = ign(vc2Pixel + float(intFrame % 64) * vec2(5.588238, 3.17));
	float fltT = vc2Range.x + fltJitter * fltStepBase;
	float fltTransmit = 1.0;
	vec3 vc3Light = vec3(0.0);
	float fltEntry = fltNoCloud;
	float fltHalfOpaque = fltNoCloud;
	int intStepsTaken = 0;

	if (vc2Range.x < vc2Range.y) {
		for (int intI = 0; intI < 256; intI++) {
			if (intI >= intMaxSteps || fltT >= vc2Range.y || fltTransmit < 0.02) {
				break;
			}
			intStepsTaken = intI + 1;
			vec3 vc3P = vc3Ro + vc3Rd * fltT;
			vec2 vc2S = sample_shape(vc3P);
			float fltStep = fltStepBase * (1.0 + fltT * fltStepGrowth);
			if (bolUseSdf && vc2S.x > fltSdfMargin) {
				// Sphere trace through clear air.
				fltT += max(vc2S.x - fltSdfMargin, fltStep);
				continue;
			}
			float fltDens = cloud_density(vc3P, vc2S.y, fltT, !bolDepthHalf);
			if (fltDens > 0.001) {
				if (fltEntry < 0.0) {
					// The cloud began somewhere in the step before this sample: take
					// its start so the entry depth does not dance with the jitter.
					fltEntry = max(fltT - fltStep, vc2Range.x);
				}
				float fltSigma = fltDens * fltExtinction;
				float fltStepTransmit = exp(-fltSigma * fltStep);
				if (!bolDepthHalf) {
					float fltOptical = sun_optical_depth(vc3P);
					// Multiple-scattering approximation (3 octaves) keeps shadowed sides bright.
					float fltSun = exp(-fltOptical) * fltPhase + 0.5 * exp(-fltOptical * 0.25) * fltPhaseSoft + 0.25 * exp(-fltOptical * 0.0625) * 0.08;
					// Powder: darkens the sun-facing rim slightly, deepens folds.
					float fltPowder = 1.0 - exp(-fltSigma * 400.0);
					fltSun *= mix(1.0, fltPowder, 0.5) * (1.0 + fltSilverIntensity * pow(max(fltCosSun, 0.0), 8.0));
					// Ambient: sky from above; the SDF gives a cheap "how deep inside" occlusion.
					float fltHeight = clamp((vc3P.y - fltCloudBottom) / (fltCloudTop - fltCloudBottom), 0.0, 1.0);
					float fltAmbientOcclusion = exp(min(vc2S.x, 0.0) / 900.0);
					vec3 vc3Ambient = mix(vc3AmbientBottom, vc3AmbientTop, sqrt(fltHeight)) * mix(0.35, 1.0, fltAmbientOcclusion);
					vec3 vc3Scatter = vc3SunColor * fltSun + vc3Ambient;
					// Energy-conserving integration over the step.
					vc3Light += fltTransmit * vc3Scatter * (1.0 - fltStepTransmit);
				}
				float fltPrevTransmit = fltTransmit;
				fltTransmit *= fltStepTransmit;
				if (fltHalfOpaque < 0.0 && fltTransmit < 0.5) {
					// Exact point inside this step where transmittance crossed 0.5.
					fltHalfOpaque = fltT - fltStep * 0.5 + min(log(fltPrevTransmit / 0.5) / max(fltSigma, 1e-6), fltStep);
				}
			}
			fltT += fltStep;
		}
	}

	float fltAlpha = 1.0 - fltTransmit;
	if (fltEntry >= 0.0) {
		// Aerial perspective toward the horizon colour, and fade near the far limit.
		float fltFog = 1.0 - exp(-fltEntry / fltFogDistance);
		vc3Light = mix(vc3Light, vc3HorizonColor * fltAlpha, fltFog);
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
		vec4 vc4Clip = matPrevViewProj * vec4(vc3World, 1.0);
		if (vc4Clip.w > 0.0) {
			vec2 vc2PrevNdc = vc4Clip.xy / vc4Clip.w;
			vec2 vc2PrevUv = vec2(vc2PrevNdc.x * 0.5 + 0.5, 0.5 - vc2PrevNdc.y * 0.5);
			if (all(greaterThanEqual(vc2PrevUv, vec2(0.0))) && all(lessThanEqual(vc2PrevUv, vec2(1.0)))) {
				vec2 vc2HistSize = vec2(textureSize(texHistory, 0));
				float fltHalfTexel = 0.5 / vc2HistSize.x;
				vec2 vc2ColorUv = vec2(clamp(vc2PrevUv.x * 0.5, fltHalfTexel, 0.5 - fltHalfTexel), vc2PrevUv.y);
				vec4 vc4History = texture(texHistory, vc2ColorUv) / vec4(fltColorEncode, fltColorEncode, fltColorEncode, 1.0);
				// Disocclusion check against last frame's stored depth.
				ivec2 vc2iDepthPixel = ivec2(vec2(0.5 + vc2PrevUv.x * 0.5, vc2PrevUv.y) * vc2HistSize);
				vc2iDepthPixel = clamp(vc2iDepthPixel, ivec2(0), ivec2(vc2HistSize) - 1);
				float fltPrevEntry = decode_depth(unpack16(texelFetch(texHistory, vc2iDepthPixel, 0).rg));
				float fltBlend = fltHistoryBlend;
				if ((fltPrevEntry < 0.0) != (fltEntry < 0.0)) {
					fltBlend *= 0.5;
				}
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
