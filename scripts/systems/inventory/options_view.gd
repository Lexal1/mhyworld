class_name OptionsView extends VBoxContainer
## The Options window's contents. Layout: scenes/ui/options_view.tscn.

const MUSIC_BUS := &"Music"


func _ready() -> void:
	var bus := AudioServer.get_bus_index(MUSIC_BUS)
	if bus >= 0:
		%Slider.set_value_no_signal(db_to_linear(AudioServer.get_bus_volume_db(bus))) # show the real volume
	for p in Global.graphics_presets:
		%Presets.add_item(p.display_name)
	%Presets.select(Global.graphics_presets.find(Global.graphics))


func _on_slider_value_changed(v: float) -> void:
	var bus := AudioServer.get_bus_index(MUSIC_BUS)
	if bus < 0: return
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(v, 0.0001)))
	AudioServer.set_bus_mute(bus, v <= 0.0)


func _on_preset_selected(i: int) -> void:
	Global.set_graphics(Global.graphics_presets[i])
