// WebGas: cel-shaded gas (tear gas, smoke) drawn on a box around the gas.
//
// texReachA/B hold, for up to 8 releases (one per channel), how far the gas has
// to travel to get to each point, going AROUND walls. "Travel distance minus how
// far that release has spread" is a distance field whose surface is the gas
// front, so spreading only changes a uniform. Round puffs are added on top.
shader_type spatial;
render_mode unshaded, cull_front, depth_test_disabled, depth_draw_never, fog_disabled, shadows_disabled, blend_mix;

uniform sampler2D texSceneDepth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler3D texReachA : filter_linear, repeat_disable;
uniform sampler3D texReachB : filter_linear, repeat_disable;
uniform sampler3D texPuffs : filter_linear, repeat_enable;

#include "res://web_shared/shaders/web_push.gdshaderinc"

const int intMaxReleases = 8;
uniform int intReleaseCount = 0;                // highest channel in use + 1
uniform vec4 vc4SourceArray[intMaxReleases];    // xyz = source in field space, w = spread (metres)
uniform vec4 vc4StateArray[intMaxReleases];     // x = pattern scale, y = 0..1 broken up, z = puff height
uniform vec3 vc3FieldOrigin;                    // scene position of the field's low corner
uniform vec3 vc3FieldSize = vec3(72.0, 18.0, 72.0);
uniform vec3 vc3BoundsMin;                      // box around the live gas, field space
uniform vec3 vc3BoundsMax;
uniform float fltCellSize = 0.75;
uniform float fltPuffSize = 2.6;                // metres across one big puff (at pattern scale 1)
uniform vec3 vc3Churn = vec3(0.0);              // slow rolling of the pattern, metres

uniform vec3 vc3LightDir = vec3(0.4, 0.8, 0.3);
uniform vec3 vc3ColorLit = vec3(0.80, 0.55, 0.45);
uniform vec3 vc3ColorMid = vec3(0.63, 0.39, 0.33);
uniform vec3 vc3ColorShade = vec3(0.46, 0.27, 0.23);
uniform vec3 vc3ColorLine = vec3(0.24, 0.12, 0.10);
uniform float fltBrightness = 1.0;
uniform int intStyle = 0;                       // 0 = anime (flat tones, ink), 1 = fluffy, 2 = dusty
uniform float fltLineWidth = 1.6;               // pixels
uniform float fltVisibility = 2.5;              // metres you can see inside the gas
uniform float fltShadow = 0.45;                 // darkness of the gas's shadow on the ground
uniform int intMaxSteps = 80;

varying vec3 vc3WorldPos;

void vertex() {
	vc3WorldPos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Distance to the smooth gas front, and which release is nearest.
float front(vec3 vc3P, out int intNearest) {
	vec3 vc3Uvw = clamp(vc3P / vc3FieldSize, vec3(0.0), vec3(1.0));
	vec4 vc4A = texture(texReachA, vc3Uvw);
	vec4 vc4B = intReleaseCount > 4 ? texture(texReachB, vc3Uvw) : vec4(1000.0);
	float fltBest = 1000.0;
	intNearest = 0;
	for (int intI = 0; intI < intMaxReleases; intI++) {
		if (intI >= intReleaseCount) {
			break;
		}
		float fltD = (intI < 4 ? vc4A[intI] : vc4B[intI - 4]) - vc4SourceArray[intI].w;
		if (vc4SourceArray[intI].w > 0.0 && fltD < fltBest) {
			fltBest = fltD;
			intNearest = intI;
		}
	}
	return fltBest;
}

// Full gas surface: the front plus two sizes of puff. The pattern is measured
// from the source and shrinks as the gas spreads, so puffs ride outward and swell.
vec3 pattern(vec3 vc3P, int intI) {
	return ((vc3P - vc4SourceArray[intI].xyz) * vc4StateArray[intI].x - vc3Churn) / (fltPuffSize * 6.0) + float(intI) * 0.37;
}

// bolPush: is anything pushing gas near this ray? (see near_pusher)
float gas(vec3 vc3P, bool bolPush) {
	Push objPush = Push(vc3P, -1e9, 1.0, 1e9, 0.0);
	int intI;
	float fltD;
	if (bolPush) {
		objPush = push_at(vc3P);
		if (objPush.fltNear <= 0.0) {
			// Pushed gas still has to be able to get here: not through a wall.
			float fltHere = front(vc3P, intI) - length(vc3P - objPush.vc3From) * 1.6 - fltCellSize;
			fltD = max(front(objPush.vc3From, intI), fltHere);
		} else {
			fltD = front(vc3P, intI);
		}
		vc3P = objPush.vc3From;
	} else {
		fltD = front(vc3P, intI);
	}
	float fltHeight = vc4StateArray[intI].z;
	if (fltD > fltHeight * 1.6) {
		return push_distance(fltD - fltHeight * 1.35, objPush);
	}
	vec3 vc3Q = pattern(vc3P, intI);
	// The root turns shallow domes into round balls with sharp folds.
	float fltBig = sqrt(max(texture(texPuffs, vc3Q).r * 1.45 - 0.45, 0.0));
	float fltSmall = sqrt(max(texture(texPuffs, vc3Q * 2.3 + 0.31).r * 1.45 - 0.45, 0.0));
	float fltPuffs = fltBig + 0.28 * fltSmall * (0.4 + 0.6 * fltBig);
	fltD -= fltHeight * fltPuffs;
	float fltBroken = vc4StateArray[intI].y;
	if (fltBroken > 0.0) {
		// Clearing: only the hearts of the puffs are left, and they shrink away.
		fltD = max(fltD, (fltBroken * 1.29 - fltPuffs) * fltPuffSize * 0.4);
	}
	if (bolPush) {
		// The wall of a hole is made of puffs as well.
		fltD = push_distance(fltD, objPush);
		fltD = max(fltD, objPush.fltHole + fltHeight * 0.6 * (0.7 - fltPuffs));
	}
	return fltD;
}

// Does a ray (up to fltEnd) pass through the reach of any pusher?
bool near_pusher(vec3 vc3Ro, vec3 vc3Rd, float fltEnd) {
	for (int intI = 0; intI < intMaxPushers; intI++) {
		if (intI >= intPusherCount) {
			break;
		}
		// A ball around the hole and its wake.
		vec3 vc3Middle = (vc4PushHeadArray[intI].xyz + vc4PushTailArray[intI].xyz) * 0.5;
		float fltBall = vc4PushHeadArray[intI].w * fltPushReach + distance(vc4PushHeadArray[intI].xyz, vc3Middle);
		vec3 vc3To = vc3Middle - vc3Ro;
		if (length(vc3To - vc3Rd * clamp(dot(vc3To, vc3Rd), 0.0, fltEnd)) < fltBall + 1.0) {
			return true;
		}
	}
	return false;
}

vec2 box_range(vec3 vc3Ro, vec3 vc3Rd) {
	vec3 vc3Safe = mix(vc3Rd, vec3(1e-6), lessThan(abs(vc3Rd), vec3(1e-6)));
	vec3 vc3Ta = (vc3BoundsMin - vc3Ro) / vc3Safe;
	vec3 vc3Tb = (vc3BoundsMax - vc3Ro) / vc3Safe;
	vec3 vc3Lo = min(vc3Ta, vc3Tb);
	vec3 vc3Hi = max(vc3Ta, vc3Tb);
	return vec2(max(max(vc3Lo.x, max(vc3Lo.y, vc3Lo.z)), 0.0), min(vc3Hi.x, min(vc3Hi.y, vc3Hi.z)));
}

vec3 shade(vec3 vc3P, vec3 vc3CameraRight, vec3 vc3CameraBack, float fltPixel, bool bolPush) {
	// Four taps give the surface direction; wider ones give calmer flat tones.
	float fltE = (intStyle == 0 ? 0.16 : (intStyle == 1 ? 0.10 : 0.35)) + fltPixel * 0.7;
	const vec2 vc2K = vec2(1.0, -1.0);
	vec3 vc3N = normalize(vc2K.xyy * gas(vc3P + vc2K.xyy * fltE, bolPush) + vc2K.yyx * gas(vc3P + vc2K.yyx * fltE, bolPush)
		+ vc2K.yxy * gas(vc3P + vc2K.yxy * fltE, bolPush) + vc2K.xxx * gas(vc3P + vc2K.xxx * fltE, bolPush));
	// Flat tones need light from the side to show form, so when the sun is behind
	// the camera the painted light slides round, the way an animator would cheat it.
	bool bolCel = intStyle == 0;
	vec3 vc3Key = vc3LightDir;
	if (bolCel) {
		float fltBehind = max(dot(vc3LightDir, vc3CameraBack), 0.0);
		vc3Key = normalize(vc3LightDir + (vc3CameraRight * 0.9 - vc3CameraBack) * fltBehind);
	}
	float fltSun = dot(vc3N, vc3Key) * 0.5 + 0.5;
	// Neighbouring puffs: folds between them, and puffs in the way of the light.
	float fltFold = clamp(gas(vc3P + vc3N * 0.5, bolPush) / 0.5, 0.0, 1.0);
	float fltBlocked = clamp(gas(vc3P + vc3Key * 1.2, bolPush) / 0.8 + 0.4, 0.0, 1.0);
	float fltTone = fltSun * mix(0.5, 1.0, fltBlocked) * mix(0.55, 1.0, fltFold);
	if (bolCel) {
		float fltSoft = 0.012 + fltPixel * 0.15;
		vec3 vc3C = mix(vc3ColorShade, vc3ColorMid, smoothstep(0.38 - fltSoft, 0.38 + fltSoft, fltTone));
		vc3C = mix(vc3C, vc3ColorLit, smoothstep(0.62 - fltSoft, 0.62 + fltSoft, fltTone));
		// Ink where two puffs meet: just off the surface there is still gas.
		float fltReach = 0.10 + fltPixel * fltLineWidth;
		float fltGap = (gas(vc3P + vc3N * fltReach, bolPush) - gas(vc3P, bolPush)) / fltReach;
		float fltInk = 1.0 - smoothstep(0.10, 0.28, fltGap);
		// And along the crease between puffs, fading out where the light floods it.
		int intI;
		if (bolPush) {
			vc3P = push_at(vc3P).vc3From;
		}
		front(vc3P, intI);
		float fltCrease = texture(texPuffs, pattern(vc3P, intI)).g;
		float fltWide = (0.02 + fltPixel * fltLineWidth * 0.35) * (1.0 - smoothstep(0.45, 0.85, fltTone));
		fltInk = max(fltInk, 1.0 - smoothstep(fltWide * 0.6, fltWide + 0.001, fltCrease));
		return mix(vc3C, vc3ColorLine, fltInk * (1.0 - smoothstep(0.0, 0.2, fltPixel)));
	}
	if (intStyle == 2) {
		// Dust scatters light all through itself: low contrast, no hard folds.
		return mix(vc3ColorShade, vc3ColorLit, smoothstep(0.1, 0.95, mix(fltTone, 0.6, 0.35)));
	}
	return mix(mix(vc3ColorShade, vc3ColorMid, smoothstep(0.05, 0.5, fltTone)), vc3ColorLit, smoothstep(0.45, 1.0, fltTone));
}

void fragment() {
	vec3 vc3Ro = CAMERA_POSITION_WORLD - vc3FieldOrigin;
	vec3 vc3Rd = normalize(vc3WorldPos - CAMERA_POSITION_WORLD);

	// How far this ray gets before it meets the scene. Compatibility uses OpenGL
	// depth (-1..1), Forward+ and Mobile use Vulkan depth (0..1, reversed).
	float fltRaw = texture(texSceneDepth, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 vc3Ndc = vec3(SCREEN_UV, fltRaw) * 2.0 - 1.0;
	bool bolSky = fltRaw >= 0.999999;
#else
	vec3 vc3Ndc = vec3(SCREEN_UV * 2.0 - 1.0, fltRaw);
	bool bolSky = fltRaw <= 0.000001;
#endif
	vec4 vc4View = INV_PROJECTION_MATRIX * vec4(vc3Ndc, 1.0);
	float fltScene = bolSky ? 1e6 : length(vc4View.xyz / vc4View.w);

	vec2 vc2Range = box_range(vc3Ro, vc3Rd);
	float fltEnd = min(vc2Range.y, fltScene);
	float fltT = vc2Range.x;
	bool bolPush = intPusherCount > 0 && near_pusher(vc3Ro, vc3Rd, fltEnd);
	// Size of one pixel at distance 1 (Compatibility flips the projection, hence abs).
	float fltPixelScale = 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);

	vec3 vc3Color = vec3(0.0);
	bool bolCel = intStyle == 0;
	float fltClear = 1.0;      // what still shows through
	float fltLast = 1e3;
	float fltNearest = 1e3;    // closest pass so far, in pixels
	float fltLastT = fltT;
	bool bolHit = false;
	bool bolLine = false;
	bool bolDone = false;

	if (vc2Range.x < fltEnd) {
		// Camera inside the gas: thick haze until the ray leaves it.
		if (vc2Range.x <= 0.0 && gas(vc3Ro, bolPush) < 0.0) {
			float fltInside = 0.0;
			for (int intI = 0; intI < 24; intI++) {
				float fltStep = fltVisibility * 0.2;
				fltT += fltStep;
				if (fltT >= fltEnd || fltInside > fltVisibility * 4.0) {
					break;
				}
				if (gas(vc3Ro + vc3Rd * fltT, bolPush) > 0.0) {
					break;
				}
				fltInside += fltStep;
			}
			fltClear = exp(-min(fltInside, fltEnd) / fltVisibility * 1.4);
			vc3Color = mix(vc3ColorShade, vc3ColorMid, 0.55 + 0.35 * vc3Rd.y) * (1.0 - fltClear);
		}
		// Soft styles see through thin puff edges to the gas behind, so the ray may
		// go on after a hit. Anime puffs are solid: one hit and done.
		int intStep = 0;
		for (int intLayer = 0; intLayer < (bolCel ? 1 : 3); intLayer++) {
			bolHit = false;
			bolDone = false;
			fltLast = 1e3;
			fltLastT = fltT;
			if (fltClear > 0.03) {
				for (; intStep < 160; intStep++) {
					if (intStep >= intMaxSteps || fltT >= fltEnd) {
						bolDone = fltT >= fltEnd;
						break;
					}
					float fltPixel = fltT * fltPixelScale;
					float fltD = gas(vc3Ro + vc3Rd * fltT, bolPush);
					if (fltD < max(0.004, fltPixel * 0.4)) {
						bolHit = true;
						// The step may have gone a little deep: home in on the surface.
						float fltOut = fltLastT;
						for (int intJ = 0; intJ < 5 && fltD < 0.0; intJ++) {
							float fltMid = (fltOut + fltT) * 0.5;
							if (gas(vc3Ro + vc3Rd * fltMid, bolPush) < 0.0) {
								fltT = fltMid;
							} else {
								fltOut = fltMid;
							}
						}
						break;
					}
					// Skimmed past a puff without touching it: that is its outline.
					if (bolCel && fltNearest < fltLineWidth && fltD > fltPixel * fltLineWidth * 2.5) {
						bolLine = true;
						break;
					}
					fltNearest = min(fltNearest, fltD / fltPixel);
					fltLast = fltD;
					fltLastT = fltT;
					// Unreached cells read as "far", so never jump more than two cells.
					fltT += clamp(fltD * 0.6, fltPixel * 0.35, fltCellSize * 2.0);
				}
			}
			// Out of steps means the ray is still scraping along a puff: call it a hit.
			if (!bolHit && !bolDone && fltClear > 0.03 && fltLast < fltT * fltPixelScale * 12.0) {
				bolHit = true;
			}
			if (bolLine) {
				float fltNear = smoothstep(1.0, 4.0, fltT);
				vc3Color += fltClear * fltNear * vc3ColorLine;
				fltClear *= 1.0 - fltNear;
			}
			if (bolHit) {
				float fltPixel = fltT * fltPixelScale;
				// Right in front of the camera the surface melts into the haze inside.
				float fltSolid = mix(1.0 - exp(-(fltScene - fltT) / fltVisibility * 1.4), 1.0, smoothstep(0.5, 3.0, fltT));
				if (!bolCel) {
					// Soft styles thin out where little gas lies behind the surface.
					float fltStep = intStyle == 1 ? 0.22 : 0.75;
					float fltThick = 0.0;
					for (int intI = 1; intI <= 6; intI++) {
						float fltAt = fltT + fltStep * float(intI);
						if (fltAt > fltEnd) {
							break;
						}
						fltThick += fltStep * clamp(-gas(vc3Ro + vc3Rd * fltAt, bolPush) / (fltStep * 2.0), 0.0, 1.0);
					}
					fltSolid *= 1.0 - exp(-fltThick / (fltStep * 0.75));
				}
				vc3Color += fltClear * fltSolid * shade(vc3Ro + vc3Rd * fltT, INV_VIEW_MATRIX[0].xyz, INV_VIEW_MATRIX[2].xyz, fltPixel, bolPush);
				fltClear *= 1.0 - fltSolid;
			}
			if (!bolHit || bolDone || fltClear < 0.04 || intStep >= intMaxSteps) {
				break;
			}
			// Out the other side of this puff.
			for (int intI = 0; intI < 10; intI++) {
				fltT += intStyle == 1 ? 0.2 : 0.5;
				if (gas(vc3Ro + vc3Rd * fltT, bolPush) > 0.02) {
					break;
				}
			}
		}
	}
	vc3Color *= fltBrightness;

	// Shadow of the gas on whatever is behind it.
	if (!bolSky && fltClear > 0.03 && fltShadow > 0.0 && vc3LightDir.y > 0.05) {
		vec3 vc3S = vc3Ro + vc3Rd * fltScene;
		float fltDark = 0.0;
		for (int intI = 0; intI < 4; intI++) {
			vec3 vc3Q = vc3S + vc3LightDir * (0.6 + float(intI) * 1.1);
			if (all(greaterThan(vc3Q, vc3BoundsMin)) && all(lessThan(vc3Q, vc3BoundsMax))) {
				fltDark = max(fltDark, 1.0 - smoothstep(-0.12, 0.12, gas(vc3Q, intPusherCount > 0)));
			}
		}
		fltClear *= 1.0 - fltDark * fltShadow;
	}
	ALPHA = 1.0 - fltClear;
	ALBEDO = vc3Color / max(ALPHA, 1e-3);
}
