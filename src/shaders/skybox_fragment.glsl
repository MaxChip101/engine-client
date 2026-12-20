#version 450 core
in vec3 v_dir;

layout(binding = 0) uniform samplerCube cubemap;

out vec4 frag;

void main() {
    vec4 c = texture(cubemap, v_dir);
    if (c.a < 0.01) discard;
    frag = c;
    //frag = vec4(normalize(v_dir) * 0.5 + 0.5, 1.0);
}
