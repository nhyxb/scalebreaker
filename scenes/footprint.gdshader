shader_type spatial;
render_mode unshaded, blend_mix, cull_front, depth_test_disabled, depth_draw_never, fog_disabled;

uniform sampler2D scene_depth : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D sole_mask : filter_linear_mipmap, repeat_disable;
uniform float opacity = 1.0;
uniform float side = 1.0;
uniform float box_margin = 1.45;
uniform vec3 sun_dir = vec3(-0.437, 0.669, 0.601);

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

// Project onto the visible scene depth buffer with baked recessed normal lighting,
// boot tread grooves, displaced rim lip, and radiating surface cracks.
void fragment() {
	float depth = texture(scene_depth, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV, depth) * 2.0 - 1.0;
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#endif
	vec4 world = INV_VIEW_MATRIX * INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	vec3 point = world.xyz / world.w;
	vec3 area_normal = cross(dFdx(point), dFdy(point));
	if (depth <= 0.0 || abs(area_normal.y) < length(area_normal) * 0.72) {
		discard;
	}
	vec3 offset = point - MODEL_MATRIX[3].xyz;
	vec3 x_axis = MODEL_MATRIX[0].xyz;
	vec3 z_axis = MODEL_MATRIX[2].xyz;
	vec2 sole_box = vec2(dot(offset, x_axis) / dot(x_axis, x_axis),
			dot(offset, z_axis) / dot(z_axis, z_axis));
	float projection_height = length(MODEL_MATRIX[1].xyz);
	if (abs(offset.y) >= projection_height || max(abs(sole_box.x), abs(sole_box.y)) >= 1.0) {
		discard;
	}

	vec2 uv = sole_box * 0.5 + 0.5;
	vec4 baked = texture(sole_mask, uv);
	vec2 slope_local = baked.rg * 2.0 - 1.0;
	float cavity = baked.b;
	float sd = (0.5 - baked.a) / 0.9;

	// Sole coordinates normalized to [-1, 1] at the true foot outline.
	vec2 sole = sole_box * box_margin;
	vec2 tread = vec2(sole.x * side, sole.y);

	// Analytical tread lug relief + normal perturbation inside the cavity.
	float wave_arg = tread.y * 3.5 + abs(tread.x) * 0.24;
	float saw = fract(wave_arg) - 0.5;
	float blocks = smoothstep(0.08, 0.24, abs(saw));
	float lug_slope_y = sign(saw) * smoothstep(0.26, 0.08, abs(saw)) * smoothstep(0.04, 0.14, abs(saw));
	float seam = smoothstep(0.05, 0.14, abs(tread.x + 0.14));
	float midsole = smoothstep(0.03, 0.16, abs(tread.y - 0.24));
	float tread_depth = mix(0.35, 1.0, blocks) * mix(0.45, 1.0, seam * midsole);

	vec2 total_slope = slope_local + vec2(0.0, lug_slope_y * 0.55) * cavity;
	vec3 x_dir = normalize(x_axis);
	vec3 z_dir = normalize(z_axis);
	vec3 world_n = normalize(vec3(0.0, 1.0, 0.0) + x_dir * total_slope.x + z_dir * total_slope.y);
	float ndotl = dot(world_n, normalize(sun_dir));
	float relief = clamp((ndotl - 0.56) * 2.1, -1.0, 1.0);

	// Recessed sole interior: shadow side dark, sunlit inner wall catches warm edge light.
	vec3 cavity_dark = vec3(0.14, 0.125, 0.11);
	vec3 cavity_base = vec3(0.26, 0.235, 0.205);
	vec3 cavity_lit = vec3(0.62, 0.57, 0.50);
	vec3 sole_col = mix(cavity_base, cavity_dark, (1.0 - tread_depth) * 0.65);
	sole_col = mix(sole_col, cavity_lit, max(relief, 0.0) * 0.72);
	sole_col = mix(sole_col, cavity_dark * 0.75, max(-relief, 0.0) * 0.68);

	// Raised displaced rim lip just outside the sole edge (tight taper so no halo on dark asphalt).
	float rim_band = smoothstep(-0.02, 0.03, sd) * (1.0 - smoothstep(0.06, 0.12, sd));
	vec3 rim_col = mix(vec3(0.20, 0.18, 0.16), vec3(0.56, 0.52, 0.47), relief * 0.5 + 0.5);
	float rim_alpha = rim_band * (0.42 + 0.24 * abs(relief));

	// Crisp jagged radial fracture cracks radiating from the rim edge.
	float crack_zone = (1.0 - smoothstep(0.55, 0.90, cavity))
			* smoothstep(-0.01, 0.03, sd) * (1.0 - smoothstep(0.16, 0.42, sd));
	float crack_mask = 0.0;
	if (crack_zone > 0.02) {
		float ang = atan(sole.y, sole.x) + 3.14159265;
		float seg = floor(sd * 14.0);
		float ray_a = ang * (13.0 / 6.2831853);
		float id_a = floor(ray_a);
		float jitter_a = (hash11(id_a * 17.3 + seg) - 0.5) * 0.14;
		float dist_a = abs(fract(ray_a + jitter_a) - 0.5);
		float len_a = 0.50 + 0.50 * hash11(id_a + 19.3);
		float c_a = (1.0 - smoothstep(0.015, 0.055, dist_a)) * (1.0 - smoothstep(0.12 * len_a, 0.40 * len_a, sd));

		float ray_b = ang * (23.0 / 6.2831853) + 0.41;
		float id_b = floor(ray_b);
		float jitter_b = (hash11(id_b * 29.1 + seg * 2.0) - 0.5) * 0.16;
		float dist_b = abs(fract(ray_b + jitter_b) - 0.5);
		float len_b = 0.40 + 0.45 * hash11(id_b + 73.1);
		float c_b = (1.0 - smoothstep(0.012, 0.045, dist_b)) * (1.0 - smoothstep(0.08 * len_b, 0.30 * len_b, sd));

		crack_mask = clamp(max(c_a, c_b * 0.8) * crack_zone, 0.0, 1.0);
	}
	vec3 crack_col = vec3(0.11, 0.10, 0.09);

	float sole_alpha = cavity * 0.92;
	float combined_alpha = clamp(max(sole_alpha, max(rim_alpha, crack_mask * 0.92)), 0.0, 1.0);
	if (combined_alpha < 0.01) {
		discard;
	}
	vec3 col = mix(rim_col, sole_col, clamp(cavity * 1.25, 0.0, 1.0));
	col = mix(col, crack_col, crack_mask * (1.0 - cavity * 0.85));

	float reach = max(150.0, max(length(x_axis), length(z_axis)) * 125.0);
	float distance_fade = 1.0 - smoothstep(reach, reach * 1.85, distance(point, CAMERA_POSITION_WORLD));

	ALBEDO = col;
	ALPHA = combined_alpha * opacity * distance_fade;
}
