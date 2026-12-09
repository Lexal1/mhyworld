shader_type spatial;
// Opaque pass, no alpha at all: the cheapest variant, for tiles with no transparent texels.
render_mode cull_back, specular_disabled, vertex_lighting;
#include "res://scripts/shaders/models_common.gdshaderinc"
