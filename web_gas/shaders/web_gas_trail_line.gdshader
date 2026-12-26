// WebGas: outline of the trail puffs, a slightly larger inside-out copy.
shader_type spatial;
render_mode unshaded, cull_front, fog_disabled;

uniform vec3 vc3ColorLine = vec3(0.24, 0.12, 0.10);
uniform float fltBrightness = 1.0;
uniform float fltLineWidth = 1.6;  // pixels

void vertex() {
	vec4 vc4Clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	vec3 vc3ViewNormal = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vc4Clip.xy += normalize(vc3ViewNormal.xy + 1e-5) * fltLineWidth * 2.0 / VIEWPORT_SIZE * vc4Clip.w;
	POSITION = vc4Clip;
}

void fragment() {
	ALBEDO = vc3ColorLine * fltBrightness;
}
