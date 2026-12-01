shader_type canvas_item;
render_mode unshaded;

instance uniform int pattern : hint_enum("Stripes", "Hex Tiles", "Mottled") = 0;
instance uniform float spacing : hint_range(32.0, 128.0, 1.0) = 64.0;
uniform vec4 ink : source_color = vec4(0.48, 0.59, 0.67, 0.5);

varying vec2 playfield_position;

float hex_tone(vec2 point) {
	const vec2 lattice = vec2(1.0, 1.7320508);
	vec2 first = mod(point + lattice * 0.5, lattice) - lattice * 0.5;
	vec2 second = mod(point, lattice) - lattice * 0.5;
	vec2 nearest = dot(first, first) < dot(second, second) ? first : second;
	float column = round((point.x - nearest.x) * 2.0);
	return mod(column, 3.0) * 0.5;
}

float cell_value(vec2 cell) {
	return fract(sin(dot(cell, vec2(127.1, 311.7))) * 43758.5453);
}

float sample_noise(vec2 point) {
	vec2 cell = floor(point);
	vec2 weight = smoothstep(vec2(0.0), vec2(1.0), fract(point));
	float top = mix(cell_value(cell), cell_value(cell + vec2(1.0, 0.0)), weight.x);
	float bottom = mix(cell_value(cell + vec2(0.0, 1.0)), cell_value(cell + vec2(1.0)), weight.x);
	return mix(top, bottom, weight.y);
}

void vertex() {
	playfield_position = VERTEX;
}

void fragment() {
	vec2 point = playfield_position / spacing;
	float coverage;
	if (pattern == 0) {
		float band = cos(PI * dot(point, vec2(0.70710678)));
		coverage = 0.18 * smoothstep(-0.08, 0.08, band);
	} else if (pattern == 1) {
		coverage = 0.22 * hex_tone(point);
	} else {
		float broad = sample_noise(point * 0.55);
		float detail = sample_noise(point * 1.65 + vec2(13.0, 19.0));
		coverage = 0.32 * mix(broad, detail, 0.25);
	}
	COLOR.rgb = mix(COLOR.rgb, ink.rgb, coverage * ink.a);
}
