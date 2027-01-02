// WebClouds: the moving dust / fog front (WebCloudFront) or the single storm
// (WebCloudStorm), shared by the march, the shadow code and the weather map. One non-repeating box volume, or two while it morphs.
// matFrontInv is a rigid transform, so distances mean the same in both spaces.

uniform bool bolFront = false;
uniform sampler3D texFrontA : filter_linear, repeat_disable;  // R = SDF, G = base density
uniform sampler3D texFrontB : filter_linear, repeat_disable;  // the shape being morphed to
uniform float fltFrontMorph = 0.0;                            // 0 = only A
uniform mat4 matFrontInv;                                     // scene space to front space
uniform vec3 vc3FrontBoxMin = vec3(-8000.0, -200.0, -1000.0);
uniform vec3 vc3FrontBoxSize = vec3(16000.0, 2900.0, 7000.0);
uniform float fltFrontSdfRange = 1500.0;
uniform float fltFrontStrength = 1.0;
uniform vec2 vc2FrontRise = vec2(1.0);   // how far A and B are stretched upward
uniform float fltFrontBase = 1000.0;     // from this height, in front space

// Where in a stretched shape's bake a place is.
vec3 front_uvw(vec3 vc3Local, float fltRise) {
	if (vc3Local.y > fltFrontBase) {
		vc3Local.y = fltFrontBase + (vc3Local.y - fltFrontBase) / fltRise;
	}
	return (vc3Local - vc3FrontBoxMin) / vc3FrontBoxSize;
}

// x = safe distance to skip (metres), y = base density, z = distance blended
// through a morph (for shading, so nothing jumps when it ends). vc3Local is in front space
// and must be inside the box.
vec3 sample_front(vec3 vc3Local) {
	vec2 vc2Raw = texture(texFrontA, front_uvw(vc3Local, vc2FrontRise.x)).rg;
	// A squashed shape is nearer than its baked distance says.
	vc2Raw.r = (vc2Raw.r * 2.0 - 1.0) * min(vc2FrontRise.x, 1.0);
	vec3 vc3Shape = vec3(vc2Raw, vc2Raw.r);
	if (fltFrontMorph > 0.0) {
		// Both shapes can hold dust mid-morph, so only the smaller distance is safe.
		vec2 vc2Next = texture(texFrontB, front_uvw(vc3Local, vc2FrontRise.y)).rg;
		vc2Next.r = (vc2Next.r * 2.0 - 1.0) * min(vc2FrontRise.y, 1.0);
		vc3Shape = vec3(min(vc2Raw.r, vc2Next.r), mix(vc2Raw, vc2Next, fltFrontMorph).yx);
	}
	return vec3(vc3Shape.x * fltFrontSdfRange, vc3Shape.y * fltFrontStrength, vc3Shape.z * fltFrontSdfRange);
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
