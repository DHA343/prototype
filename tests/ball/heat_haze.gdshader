shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

varying vec2 forward_axis;

void vertex() {
	forward_axis = normalize(MODEL_MATRIX[0].xy);
}

void fragment() {
	vec2 point = UV * 4.0 - 2.0;
	float distance_from_center = length(point);
	vec2 radial = point / max(distance_from_center, 0.001);
	float outside_ball = smoothstep(1.0, 1.21, distance_from_center);
	float envelope = outside_ball * (1.0 - smoothstep(1.52, 1.92, distance_from_center));
	envelope *= smoothstep(0.04, 0.69, radial.x);
	vec2 side_axis = vec2(-forward_axis.y, forward_axis.x);
	vec2 screen_radial = forward_axis * radial.x + side_axis * radial.y;
	vec2 bend = screen_radial * 3.5 + side_axis * sin(point.y * 9.0) * 1.8;
	vec2 read_uv = SCREEN_UV + bend * envelope * SCREEN_PIXEL_SIZE;
	COLOR = vec4(texture(screen_texture, read_uv).rgb, envelope);
}
