class_name ComponentPalette extends Resource
## Colour of each component. The addition particles use it.

@export var colors: Dictionary[StringName, Color] = {}
@export var fallback := Color.WHITE

func color_of(id: StringName) -> Color:
	return colors.get(id, fallback) as Color
