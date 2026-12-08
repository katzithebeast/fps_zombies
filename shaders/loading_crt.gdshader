shader_type canvas_item;
// Načítací obrazovka B6 „Genom 3D“: zelený monitor – řádky, putující světlý pruh, vinětace a jemné
// blikání jasu. Obraz v pixelech 1280×720 (podle návrhu).

uniform float fade = 1.0;         // 0 = černo (přechod)

void fragment() {
	vec2 res = vec2(1280.0, 720.0);
	vec2 frag = UV * res;
	vec3 col = texture(TEXTURE, UV).rgb;
	// putující pruh (5 s na obrazovku)
	float by = fract(TIME / 5.0);
	float d = UV.y - by;
	col += vec3(0.498, 0.847, 0.573) * 0.06 * smoothstep(0.08, 0.0, abs(d + 0.02));
	// blikání jako v návrhu (hum 3,3 s: lehký pokles a krátký záškub)
	float ph = fract(TIME / 3.3);
	float hum = 1.0 - 0.07 * (0.5 - 0.5 * cos(ph * 6.28318)) - 0.3 * step(0.965, ph) * step(ph, 0.98);
	col *= hum;
	// řádky: 2 px tmavé, 2 px světlé
	col *= mod(floor(frag.y), 4.0) < 2.0 ? 0.72 : 1.0;
	// vinětace
	vec2 c = UV - 0.5;
	col *= 1.0 - 0.75 * smoothstep(0.30, 0.72, length(c * vec2(1.0, 1.0)));
	COLOR = vec4(col * fade, 1.0);
}
