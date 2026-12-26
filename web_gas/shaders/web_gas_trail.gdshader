// WebGas: the puffs of a canister's trail (MultiMesh spheres), in the same cel
// colours as the gas. The outline is web_gas_trail_line on the next pass.
shader_type spatial;
render_mode unshaded, fog_disabled;

uniform vec3 vc3LightDir = vec3(0.4, 0.8, 0.3);
uniform vec3 vc3ColorLit = vec3(0.80, 0.55, 0.45);
uniform vec3 vc3ColorMid = vec3(0.63, 0.39, 0.33);
uniform vec3 vc3ColorShade = vec3(0.46, 0.27, 0.23);
uniform float fltBrightness = 1.0;

varying vec3 vc3Normal;

void vertex() {
	vc3Normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	float fltTone = dot(normalize(vc3Normal), vc3LightDir) * 0.5 + 0.5;
	vec3 vc3C = mix(vc3ColorShade, vc3ColorMid, smoothstep(0.29, 0.31, fltTone));
	ALBEDO = mix(vc3C, vc3ColorLit, smoothstep(0.59, 0.61, fltTone)) * fltBrightness;
}
