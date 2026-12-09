shader_type spatial;
// Opaque pass, but fully transparent texels are cut out (leaves and other see-through tiles).
render_mode cull_back, specular_disabled, vertex_lighting;
#define MODELS_CUTOUT
#include "res://scripts/shaders/models_common.gdshaderinc"
