shader_type canvas_item;
// 透明的格子只要上下左右碰到雞，就塗成外框。

uniform vec4 outline_color : source_color = vec4(0.133, 0.125, 0.204, 1.0);
// 著火時整隻染色。這裡會蓋掉節點的 modulate，所以要從這裡乘。
uniform vec4 body_tint : source_color = vec4(1.0);

void fragment() {
	vec4 here = texture(TEXTURE, UV);
	float near = max(
		max(texture(TEXTURE, UV + vec2(TEXTURE_PIXEL_SIZE.x, 0.0)).a, texture(TEXTURE, UV - vec2(TEXTURE_PIXEL_SIZE.x, 0.0)).a),
		max(texture(TEXTURE, UV + vec2(0.0, TEXTURE_PIXEL_SIZE.y)).a, texture(TEXTURE, UV - vec2(0.0, TEXTURE_PIXEL_SIZE.y)).a)
	);
	COLOR = here.a > 0.5 ? vec4(here.rgb * body_tint.rgb, 1.0) : outline_color * step(0.5, near);
}
