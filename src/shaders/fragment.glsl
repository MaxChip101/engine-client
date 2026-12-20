#version 450 core
in vec2 v_uv;

layout(binding = 0) uniform sampler2D tex;

out vec4 frag;

void main() {
    vec4 c = texture(tex, v_uv);
    if (c.a < 0.01) discard;
    frag = c;
}
