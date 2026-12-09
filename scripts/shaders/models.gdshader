shader_type spatial;
render_mode blend_mix, cull_back, depth_prepass_alpha, /*shadows_disabled,*/ specular_disabled, vertex_lighting;
#define MODELS_BLEND
#include "res://scripts/shaders/models_common.gdshaderinc"
