shader_type canvas_item;
render_mode unshaded;

uniform vec4 rim_color : source_color = vec4(1.0, 0.91, 0.62, 1.0);
uniform vec4 inner_color : source_color = vec4(1.0, 0.26, 0.045, 1.0);

void fragment() {
	vec2 point = UV * 4.0 - 2.0;
	float lateral = abs(point.y);
	float radius = length(point);

	// Measure across the bow so the bright edge stays narrow as it sweeps backward.
	float bow = 1.62 - 1.05 * lateral * lateral;
	float slope = 2.10 * lateral;
	float offset = (point.x - bow) / sqrt(1.0 + slope * slope);
	float pixel = max(0.5 * (abs(dFdx(offset)) + abs(dFdy(offset))), 0.01);

	float front = 1.0 - smoothstep(0.20, 1.45, lateral);
	float ends = 1.0 - smoothstep(0.98, 1.60, lateral);
	float outside_ball = smoothstep(1.03, 1.21, radius);
	float rim = 1.0 - smoothstep(0.035, 0.07 + pixel, abs(offset));
	float heat = smoothstep(-0.48, -0.08, offset) * (1.0 - smoothstep(-0.08, 0.0, offset));
	float pulse = 0.5 + 0.5 * cos(10.0 * lateral - 30.0 * TIME + 1.2 * point.y);
	float flow = mix(1.0, mix(0.55, 1.0, pulse), smoothstep(0.25, 0.80, lateral));
	vec4 bow_color = mix(inner_color, rim_color, rim * mix(0.37, 1.0, front));
	float bow_opacity = max(rim * mix(0.58, 1.0, front), heat * flow * 0.84);
	bow_opacity *= bow_color.a * ends * outside_ball;

	// The two paths sweep back across the visible face as they approach the sides.
	float path = point.x + 0.64 * point.y * point.y;
	float outer_streak = 1.0 - smoothstep(0.04, 0.17, abs(path - 0.84));
	float inner_streak = 1.0 - smoothstep(0.02, 0.13, abs(path - 0.60));
	float surface = smoothstep(0.12, 0.49, point.x) * smoothstep(0.35, 0.83, radius);
	surface *= 1.0 - smoothstep(0.95, 1.04, radius);
	vec4 surface_color = mix(inner_color, rim_color, mix(0.30, 0.68, pulse));
	float surface_opacity = (0.62 * outer_streak + 0.34 * inner_streak) * surface;
	surface_opacity *= surface_color.a * mix(0.55, 1.0, pulse);

	float visible_surface = surface_opacity * (1.0 - bow_opacity);
	float opacity = bow_opacity + visible_surface;
	vec3 light_rgb = bow_color.rgb * bow_opacity + surface_color.rgb * visible_surface;
	COLOR = vec4(light_rgb / max(opacity, 0.001), opacity);
}
