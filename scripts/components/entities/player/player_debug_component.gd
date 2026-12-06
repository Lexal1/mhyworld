class_name PlayerDebugComponent extends PlayerComponent
## Debug keys: screenshot and HUD toggle.


func tick(_delta: float) -> void:
	if Input.is_action_just_pressed("debug2"):
		DirAccess.make_dir_recursive_absolute("user://screenshots")
		var path := "user://screenshots/SCREENSHOT-%s.png" % Time.get_unix_time_from_system()
		var img := get_viewport().get_texture().get_image()
		var bytes := Jxl.encode_lossy(img)
		var f := FileAccess.open("user://screenshots/SCREENSHOT-%s.jxl" % Time.get_unix_time_from_system(), FileAccess.WRITE)
		f.store_buffer(bytes)
		f.close()

	if Input.is_action_just_pressed("debug1"):
		player.hud.visible = not player.hud.visible
