class_name HotbarUI extends Control
## The revolver hotbar. Layout: scenes/ui/hotbar.tscn. All slots sit on a circle
## whose centre is below the screen, so only the top of the ring is visible.

@export var slot_scene: PackedScene
@export var radius := 100.0         ## Ring radius in pixels.
@export var selected_height := 48.0 ## How far above the screen bottom the selected slot sits.
@export var scroll_time := 0.15

var _hotbar: Hotbar
var _slots: Array[HotbarSlot] = []
var _pos := 0.0    ## Where the ring is turned to, in slots. Never wrapped, so it can keep counting.
var _target := 0.0
var _tween: Tween


func _ready() -> void:
	for i in Hotbar.SLOT_COUNT:
		var s: HotbarSlot = slot_scene.instantiate()
		add_child(s)
		_slots.push_back(s)
	_layout()


func setup(h: Hotbar) -> void:
	_hotbar = h
	h.changed.connect(_refresh_icons)
	h.selected_changed.connect(_on_selected_changed)
	_pos = float(h.selected)
	_target = _pos
	_refresh_icons()
	_layout()


func _refresh_icons() -> void:
	$Animation.play("RESET")
	for i in _slots.size():
		_slots[i].set_item(_hotbar.slots[i], _hotbar.kinds[i])


func _on_selected_changed(step: int) -> void:
	$Animation.play("RESET")
	_target += step
	if _tween != null: _tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tween.tween_method(_set_pos, _pos, _target, scroll_time)


func _set_pos(p: float) -> void:
	_pos = p
	_layout()


func _layout() -> void:
	var n := _slots.size()
	var ring_centre := Vector2(0.0, radius - selected_height) # y grows downward
	for i in n:
		var d := wrapf(i - _pos, -n / 2.0, n / 2.0) # signed distance from the selected slot
		var angle := d * TAU / n
		var c := ring_centre + Vector2(sin(angle), -cos(angle)) * radius
		_slots[i].position = c - _slots[i].size * 0.5
		_slots[i].set_tilt(d)


func _on_timer_timeout() -> void:
	$Animation.play("fade")
