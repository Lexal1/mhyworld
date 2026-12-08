class_name WeatherChance extends Resource
## One entry of a WeatherTable: a weather, how likely it is, and the hours it can happen.

@export var weather: WeatherType
@export var weight := 1.0 ## Relative to the other entries that are allowed right now.
## Hours (0-24) when this can be picked. If from > to it wraps past midnight. from == to = any time.
@export_range(0.0, 24.0) var from_hour := 0.0
@export_range(0.0, 24.0) var to_hour := 0.0


func allowed_at(hour: float) -> bool:
	if is_equal_approx(from_hour, to_hour): return true
	if from_hour < to_hour: return hour >= from_hour and hour < to_hour
	return hour >= from_hour or hour < to_hour
