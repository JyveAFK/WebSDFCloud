// WebClouds: the repeating cloud tile, shared by the march and the shadows.
//
// With bolNoRepeat, the sky is divided into patches. Each one uses the same tile
// with its own random shift, quarter turn and mirroring, so the pattern never
// comes round again. Patches overlap a little along wavy borders. Most places
// lie in one patch only and still take a single texture read.
// Keep in step with WebCloudPatches.gd.

uniform sampler3D texShape : filter_linear, repeat_enable;  // R = SDF, G = base density
uniform float fltTileSize = 20000.0;
// Slab heights in LOCAL (scene) coordinates: the script subtracts the floating-origin offset.
uniform float fltCloudBottom = 600.0;
uniform float fltCloudTop = 6600.0;
// Floating-origin offset in X/Z, wrapped to one tile so it stays small and precise.
uniform vec2 vc2ShapeOffset = vec2(0.0);
uniform float fltShapeSizeY = 48.0;
uniform float fltSdfRange = 2500.0;
uniform float fltSdfMargin = 400.0;

uniform bool bolNoRepeat = false;
uniform float fltPatchSize = 12000.0;
uniform float fltPatchBlend = 700.0;         // half the width patches overlap by
uniform ivec2 vc2iPatchBase = ivec2(0);      // patch the scene's origin is in
uniform vec2 vc2PatchOffset = vec2(0.0);     // and where in that patch it is

float shape_height(float fltY) {
	return clamp((fltY - fltCloudBottom) / (fltCloudTop - fltCloudBottom), 0.5 / fltShapeSizeY, 1.0 - 0.5 / fltShapeSizeY);
}

// Place in the tile for a place in one patch. vc2Rel = metres from its corner.
vec2 patch_uv(ivec2 vc2iPatch, vec2 vc2Rel) {
	uint intHash = uint(vc2iPatch.x) * 374761393u + uint(vc2iPatch.y) * 668265263u + 144665u;
	intHash = (intHash ^ (intHash >> 13u)) * 1274126177u;
	intHash ^= intHash >> 16u;
	vec2 vc2Shift = vec2(float(intHash & 4095u), float((intHash >> 12u) & 4095u)) / 4096.0;
	if ((intHash & 0x1000000u) != 0u) {
		vc2Rel = vec2(vc2Rel.y, -vc2Rel.x);
	}
	if ((intHash & 0x2000000u) != 0u) {
		vc2Rel = -vc2Rel;
	}
	if ((intHash & 0x4000000u) != 0u) {
		vc2Rel.x = -vc2Rel.x;
	}
	return vc2Rel / fltTileSize + vc2Shift;
}

// Raw texture value at a place in one patch.
vec2 patch_read(ivec2 vc2iPatch, vec2 vc2Rel, float fltV) {
	vec2 vc2Uv = patch_uv(vc2iPatch, vc2Rel);
	return texture(texShape, vec3(vc2Uv.x, fltV, vc2Uv.y)).rg;
}

// How much of a patch's cloud is there, by metres inside its border.
float patch_weight(float fltInside) {
	return smoothstep(-fltPatchBlend, fltPatchBlend * 0.5, fltInside);
}

struct Patches {
	vec2 vc2Flat;     // the place, from the corner of the patch the origin is in
	ivec2 vc2iPatch;  // the patch it is in
	ivec2 vc2iSide;   // which way the nearest neighbours lie
	vec2 vc2Edge;     // metres to the nearest borders
	vec2 vc2Own;      // share of this patch's cloud across each border
	vec2 vc2Next;     // and of the neighbour's
};

// Which patches meet at a place, and how much each one counts.
Patches find_patches(vec2 vc2Xz) {
	Patches objFound;
	objFound.vc2Flat = vc2Xz + vc2PatchOffset;
	// Wavy borders. The waves fit a patch exactly, so they survive origin shifts.
	vec2 vc2Wave = fract(objFound.vc2Flat.yx / fltPatchSize + vec2(0.11, 0.33)) * 2.0 - 1.0;
	vec2 vc2Wavy = objFound.vc2Flat + 0.28 * fltPatchSize * vc2Wave * (1.0 - abs(vc2Wave));
	objFound.vc2iPatch = ivec2(floor(vc2Wavy / fltPatchSize));
	vec2 vc2In = vc2Wavy - vec2(objFound.vc2iPatch) * fltPatchSize;
	objFound.vc2iSide = ivec2(vc2In.x > fltPatchSize * 0.5 ? 1 : -1, vc2In.y > fltPatchSize * 0.5 ? 1 : -1);
	objFound.vc2Edge = min(vc2In, fltPatchSize - vc2In);
	objFound.vc2Own = vec2(patch_weight(objFound.vc2Edge.x), patch_weight(objFound.vc2Edge.y));
	objFound.vc2Next = vec2(patch_weight(-objFound.vc2Edge.x), patch_weight(-objFound.vc2Edge.y));
	return objFound;
}

vec2 sample_patches(vec3 vc3P) {
	float fltV = shape_height(vc3P.y);
	Patches objFound = find_patches(vc3P.xz);
	vec2 vc2Flat = objFound.vc2Flat;
	ivec2 vc2iPatch = objFound.vc2iPatch;
	ivec2 vc2iSide = objFound.vc2iSide;
	vec2 vc2Edge = objFound.vc2Edge;
	vec2 vc2Shape = patch_read(vc2iPatch + vc2iPatchBase, vc2Flat - vec2(vc2iPatch) * fltPatchSize, fltV);
	// Where no neighbour reaches yet, stop at the place where one starts to
	// (waves can make a border up to 1.6 times nearer than it looks).
	vec2 vc2Ahead = (vc2Edge - fltPatchBlend) / 1.6 + fltSdfMargin;
	if (min(vc2Edge.x, vc2Edge.y) > fltPatchBlend) {
		// Most of the sky: one patch, one read.
		return vec2(min((vc2Shape.r * 2.0 - 1.0) * fltSdfRange, min(vc2Ahead.x, vc2Ahead.y)), vc2Shape.g);
	}
	vec2 vc2Own = objFound.vc2Own;
	vec2 vc2Next = objFound.vc2Next;
	vc2Shape.g *= vc2Own.x * vc2Own.y;
	float fltDistance = (vc2Shape.r * 2.0 - 1.0) * fltSdfRange;
	for (int intI = 0; intI < 3; intI++) {
		bvec2 vc2Use = bvec2(intI != 1, intI != 0);  // across X, across Z, then the corner
		if (!((!vc2Use.x || vc2Next.x > 0.0) && (!vc2Use.y || vc2Next.y > 0.0))) {
			if (intI < 2) {
				fltDistance = min(fltDistance, vc2Use.x ? vc2Ahead.x : vc2Ahead.y);
			}
			continue;
		}
		ivec2 vc2iOther = vc2iPatch + ivec2(vc2Use.x ? vc2iSide.x : 0, vc2Use.y ? vc2iSide.y : 0);
		vec2 vc2Raw = patch_read(vc2iOther + vc2iPatchBase, vc2Flat - vec2(vc2iOther) * fltPatchSize, fltV);
		float fltWeight = (vc2Use.x ? vc2Next.x : vc2Own.x) * (vc2Use.y ? vc2Next.y : vc2Own.y);
		fltDistance = min(fltDistance, (vc2Raw.r * 2.0 - 1.0) * fltSdfRange);
		vc2Shape.g = max(vc2Shape.g, vc2Raw.g * fltWeight);
	}
	return vec2(fltDistance, vc2Shape.g);
}

// x = signed distance (metres), y = base density.
vec2 sample_shape(vec3 vc3P) {
	if (bolNoRepeat) {
		return sample_patches(vc3P);
	}
	vec2 vc2Raw = texture(texShape, vec3((vc3P.x + vc2ShapeOffset.x) / fltTileSize, shape_height(vc3P.y), (vc3P.z + vc2ShapeOffset.y) / fltTileSize)).rg;
	return vec2((vc2Raw.r * 2.0 - 1.0) * fltSdfRange, vc2Raw.g);
}
