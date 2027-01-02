// WebClouds: the moving dust / fog front (WebCloudFront) or the single storm
// (WebCloudStorm), shared by the march, the shadow code and the weather map. One
// box volume, or two while it morphs. A WebCloudStormWall draws it end to end.
// matFrontInv is a rigid transform, so distances mean the same in both spaces.

uniform bool bolFront = false;
uniform sampler3D texFrontA : filter_linear, repeat_enable;   // R = SDF, G = base density
uniform sampler3D texFrontB : filter_linear, repeat_enable;   // the shape being morphed to
uniform float fltFrontMorph = 0.0;                            // 0 = only A
uniform bool bolFrontSolidMorph = false;                      // storms: grow from one shape to the other, see solid_morph()
uniform mat4 matFrontInv;                                     // scene space to front space
uniform vec3 vc3FrontBoxMin = vec3(-8000.0, -200.0, -1000.0);
uniform vec3 vc3FrontBoxSize = vec3(16000.0, 2900.0, 7000.0);
uniform vec3 vc3FrontBakeMin = vec3(-8000.0, -200.0, -1000.0);  // the baked piece
uniform vec3 vc3FrontBakeSize = vec3(16000.0, 2900.0, 7000.0);
uniform float fltFrontRepeat = 0.0;      // length of a piece that repeats along X, 0 = just once
uniform vec4 vc4FrontBend = vec4(0.0);   // x = bow, y = wander, z = height variation, w = half the length
uniform float fltFrontSdfRange = 1500.0;
uniform float fltFrontStrength = 1.0;
uniform vec2 vc2FrontRise = vec2(1.0);   // how far A and B are stretched upward
uniform float fltFrontBase = 1000.0;     // from this height, in front space

// Bends of a repeating line at a place along it: x = metres swept back, y =
// height against the bake, z = 0..1 how much cloud is left, w = how much shorter
// distances get. Keep in step with WebCloudStormWall.get_warp().
vec4 front_warp(float fltX) {
	if (fltFrontRepeat <= 0.0) {
		return vec4(0.0, 1.0, 1.0, 1.0);
	}
	float fltTurn = fltX / fltFrontRepeat * 6.2831853;
	float fltAlong = fltX / vc4FrontBend.w;
	float fltFromEnd = vc4FrontBend.w - abs(fltX);
	float fltFull = smoothstep(0.0, 14000.0, fltFromEnd);
	return vec4(
		vc4FrontBend.x * fltAlong * fltAlong + vc4FrontBend.y * (sin(fltTurn * 0.37 + 1.3) + 0.5 * sin(fltTurn * 0.83 + 0.4)),
		(1.0 + vc4FrontBend.z * (0.6 * sin(fltTurn * 0.43 + 2.0) + 0.4 * sin(fltTurn * 1.07))) * mix(0.35, 1.0, fltFull),
		smoothstep(0.0, 3500.0, fltFromEnd),
		mix(0.55, 0.75, fltFull));
}

// Where in a stretched shape's bake a place is. Only X may wrap round.
vec3 front_uvw(vec3 vc3Local, float fltRise, vec3 vc3Texels) {
	if (vc3Local.y > fltFrontBase) {
		vc3Local.y = fltFrontBase + (vc3Local.y - fltFrontBase) / fltRise;
	}
	vec3 vc3Uvw = (vc3Local - vc3FrontBakeMin) / vc3FrontBakeSize;
	vec3 vc3Inside = clamp(vc3Uvw, 0.5 / vc3Texels, 1.0 - 0.5 / vc3Texels);
	return vec3(fltFrontRepeat > 0.0 ? vc3Uvw.x : vc3Inside.x, vc3Inside.yz);
}

// Density part way from one shape to the other. Plain mixing gives thin cloud
// wherever only one of them has any, and the noise breaks that up into specks.
// Here the cloud stays solid and its surface moves, where the blended distance
// (metres) says. Keep in step with WebCloudStorm._mix_density().
float solid_morph(float fltA, float fltB, float fltMorph, float fltDistance) {
	float fltSolid = max(fltA, fltB) * smoothstep(100.0, -200.0, fltDistance);
	float fltShare = smoothstep(0.0, 0.08, fltMorph) * (1.0 - smoothstep(0.92, 1.0, fltMorph));
	return mix(mix(fltA, fltB, fltMorph), fltSolid, fltShare);
}

// x = safe distance to skip (metres), y = base density, z = distance blended
// through a morph (for shading, so nothing jumps when it ends). vc3Local is in front space
// and must be inside the box.
vec3 sample_front(vec3 vc3Local) {
	vec4 vc4Warp = front_warp(vc3Local.x);
	vc3Local.z -= vc4Warp.x;
	vec2 vc2Rise = vc2FrontRise * vc4Warp.y;
	vec3 vc3Texels = vec3(textureSize(texFrontA, 0));
	vec2 vc2Raw = textureLod(texFrontA, front_uvw(vc3Local, vc2Rise.x, vc3Texels), 0.0).rg;
	// A squashed shape is nearer than its baked distance says.
	vc2Raw.r = (vc2Raw.r * 2.0 - 1.0) * min(vc2Rise.x, 1.0);
	vec3 vc3Shape = vec3(vc2Raw, vc2Raw.r);
	if (fltFrontMorph > 0.0) {
		// Both shapes can hold dust mid-morph, so only the smaller distance is safe.
		vec2 vc2Next = textureLod(texFrontB, front_uvw(vc3Local, vc2Rise.y, vc3Texels), 0.0).rg;
		vc2Next.r = (vc2Next.r * 2.0 - 1.0) * min(vc2Rise.y, 1.0);
		vc3Shape = vec3(min(vc2Raw.r, vc2Next.r), mix(vc2Raw, vc2Next, fltFrontMorph).yx);
		if (bolFrontSolidMorph) {
			vc3Shape.y = solid_morph(vc2Raw.g, vc2Next.g, fltFrontMorph, vc3Shape.z * fltFrontSdfRange * vc4Warp.w);
		}
	}
	return vec3(vc3Shape.x * fltFrontSdfRange * vc4Warp.w, vc3Shape.y * fltFrontStrength * vc4Warp.z, vc3Shape.z * fltFrontSdfRange);
}

bool inside_front(vec3 vc3Local) {
	vec3 vc3Rel = vc3Local - vc3FrontBoxMin;
	return all(greaterThanEqual(vc3Rel, vec3(0.0))) && all(lessThanEqual(vc3Rel, vc3FrontBoxSize));
}

// Ray distance range inside the front's box, in front space; x > y means no hit.
vec2 front_range(vec3 vc3Ro, vec3 vc3Rd, float fltMaxT) {
	vec3 vc3Safe = mix(vc3Rd, vec3(1e-6), lessThan(abs(vc3Rd), vec3(1e-6)));
	vec3 vc3Ta = (vc3FrontBoxMin - vc3Ro) / vc3Safe;
	vec3 vc3Tb = (vc3FrontBoxMin + vc3FrontBoxSize - vc3Ro) / vc3Safe;
	vec3 vc3Lo = min(vc3Ta, vc3Tb);
	vec3 vc3Hi = max(vc3Ta, vc3Tb);
	return vec2(max(max(vc3Lo.x, max(vc3Lo.y, vc3Lo.z)), 0.0), min(min(vc3Hi.x, min(vc3Hi.y, vc3Hi.z)), fltMaxT));
}
