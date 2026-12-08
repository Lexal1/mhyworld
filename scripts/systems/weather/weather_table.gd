class_name WeatherTable extends Resource
## The weathers a biome can have. Several biomes can share one table.

@export var entries: Array[WeatherChance] = []


## Entries usable at `hour`, optionally only those that may follow `previous`.
func candidates(hour: float, previous: WeatherType, check_follow := true) -> Array[WeatherChance]:
	var out: Array[WeatherChance] = []
	for e in entries:
		if e.weather == null or e.weight <= 0.0 or not e.allowed_at(hour): continue
		if check_follow and previous != null:
			if e.weather == previous: continue
			if not e.weather.can_follow.is_empty() and not e.weather.can_follow.has(previous.id): continue
		out.push_back(e)
	return out


func allows(weather: WeatherType, hour: float) -> bool:
	for e in entries:
		if e.weather == weather and e.weight > 0.0 and e.allowed_at(hour): return true
	return false
