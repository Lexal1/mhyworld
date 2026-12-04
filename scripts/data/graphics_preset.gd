class_name GraphicsPreset extends Resource
## One graphics quality level. Global holds the list, DayNight and World react to it.

@export var id: StringName = &""
@export var display_name := ""
@export_range(2, 32) var render_distance := 10          ## Chunks across on X and Z.
@export_range(2, 16) var vertical_render_distance := 5
@export_range(0.1, 1.0) var fog_scale := 1.0            ## Multiplies the fog end distance. Lower = fog closer.
@export var shadows := true                             ## Sun shadows.
@export var cloud_shadows := true                       ## Cloud shadows on the terrain.
@export var sky_shader := true                          ## false = flat colour sky.
