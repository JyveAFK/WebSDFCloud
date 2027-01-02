// WebClouds: one drop of water on the camera (see WebCloudLens). Every drop is
// a small quad that reads the finished picture behind it. A drop is a tiny lens,
// so it shows a wide piece of the view upside down: sky at the bottom.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D texScreen : hint_screen_texture, filter_linear, repeat_disable;
uniform float fltBend = 1.0;

varying flat vec4 vc4Drop;  // seed, stretch, direction it runs
varying flat vec2 vc2Look;  // radius in pixels, how solid

void vertex() {
	vc4Drop = INSTANCE_CUSTOM;
	vc2Look = COLOR.rg;
}

void fragment() {
	// From the middle of the drop, in radii, y down. (A QuadMesh has its UV y up.)
	vec2 vc2Flat = vec2(UV.x - 0.5, 0.5 - UV.y) * vc4Drop.y * 2.3;
	// Along the way it runs, and across it.
	vec2 vc2Shape = vec2(dot(vc2Flat, vec2(vc4Drop.w, -vc4Drop.z)), dot(vc2Flat, vc4Drop.zw));
	// Round in front; the back draws out into a narrow tail.
	float fltBack = max(-vc2Shape.y, 0.0) / vc4Drop.y;
	vc2Shape.y = vc2Shape.y < 0.0 ? -fltBack : vc2Shape.y;
	vc2Shape.x /= mix(1.0, 0.4, min(fltBack * (vc4Drop.y - 1.0), 1.0));
	float fltAngle = atan(vc2Shape.y, vc2Shape.x + 1e-5);
	// Not quite round, each in its own way.
	float fltSeed = vc4Drop.x * 6.2831853;
	float fltOut = length(vc2Shape) * (1.0 + 0.09 * sin(fltAngle * 2.0 + fltSeed) + 0.06 * sin(fltAngle * 3.0 + fltSeed * 2.7));
	float fltSoft = clamp(1.5 / vc2Look.x, 0.06, 0.6);
	float fltMask = 1.0 - smoothstep(1.0 - fltSoft, 1.0, fltOut);
	if (fltMask <= 0.0) {
		discard;
	}
	float fltRise = sqrt(max(1.0 - fltOut * fltOut, 0.0));
	// The picture behind, turned over, bent more toward the rim.
	vec2 vc2Offset = -vc2Flat * vc2Look.x * (2.5 + 5.0 * (1.0 - fltRise)) * fltBend;
	vec2 vc2At = SCREEN_UV + vc2Offset * SCREEN_PIXEL_SIZE;
	vec3 vc3Seen = textureLod(texScreen, clamp(vc2At, vec2(0.002), vec2(0.998)), 0.0).rgb;
	// Dark rim at the top, where the drop looks at the ground; light gathers below.
	float fltLower = vc2Flat.y * 0.5 + 0.5;
	float fltRim = smoothstep(0.55, 1.0, fltOut);
	vc3Seen *= 1.0 - fltRim * mix(0.62, 0.15, clamp(fltLower, 0.0, 1.0));
	vc3Seen *= 1.0 + 0.22 * smoothstep(0.2, 0.9, fltLower) * (1.0 - fltRim);
	// A glint of the brightest thing about: the sky above.
	float fltGlint = 1.0 - smoothstep(0.08, 0.26, length(vc2Flat - vec2(-0.32, -0.42)));
	vc3Seen += fltGlint * (0.10 + 0.5 * dot(vc3Seen, vec3(0.3, 0.6, 0.1))) * smoothstep(2.0, 5.0, vc2Look.x);
	COLOR = vec4(vc3Seen, fltMask * vc2Look.y * mix(0.75, 1.0, smoothstep(1.5, 4.0, vc2Look.x)));
}
