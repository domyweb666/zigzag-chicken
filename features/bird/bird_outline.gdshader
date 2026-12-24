shader_type canvas_item;
// 透明的格子只要上下左右碰到圖，就塗成外框。外框外面可以再加一圈顏色，標出該撞還是該閃。

uniform vec4 outline_color : source_color = vec4(0.133, 0.125, 0.204, 1.0);
// 平常是透明的，雞才不會多一圈。
uniform vec4 ring_color : source_color = vec4(0.0);
// 著火時整隻染色。這裡會蓋掉節點的 modulate，所以要從這裡乘。
uniform vec4 body_tint : source_color = vec4(1.0);

void fragment() {
	vec4 here = texture(TEXTURE, UV);
	float near = max(
		max(texture(TEXTURE, UV + vec2(TEXTURE_PIXEL_SIZE.x, 0.0)).a, texture(TEXTURE, UV - vec2(TEXTURE_PIXEL_SIZE.x, 0.0)).a),
		max(texture(TEXTURE, UV + vec2(0.0, TEXTURE_PIXEL_SIZE.y)).a, texture(TEXTURE, UV - vec2(0.0, TEXTURE_PIXEL_SIZE.y)).a)
	);
	COLOR = here.a > 0.5 ? vec4(here.rgb * body_tint.rgb, 1.0) : outline_color * step(0.5, near);
	if (ring_color.a > 0.0 && here.a <= 0.5 && near < 0.5) {
		// 只看兩格和三格外的八個方向，不整片掃過，手機才不會太吃力。
		// 直接寫在這裡：TEXTURE 傳進自訂函式的話，打包時會報錯。
		float ring_near = 0.0;
		for (int side = -1; side <= 1; side += 2) {
			float way = float(side);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(2.0 * way, 0.0) * TEXTURE_PIXEL_SIZE).a);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(0.0, 2.0 * way) * TEXTURE_PIXEL_SIZE).a);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(3.0 * way, 0.0) * TEXTURE_PIXEL_SIZE).a);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(0.0, 3.0 * way) * TEXTURE_PIXEL_SIZE).a);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(way, way) * TEXTURE_PIXEL_SIZE).a);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(way, -way) * TEXTURE_PIXEL_SIZE).a);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(2.0 * way, 2.0 * way) * TEXTURE_PIXEL_SIZE).a);
			ring_near = max(ring_near, texture(TEXTURE, UV + vec2(2.0 * way, -2.0 * way) * TEXTURE_PIXEL_SIZE).a);
		}
		COLOR = ring_color * step(0.5, ring_near);
	}
}
