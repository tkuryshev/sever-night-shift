extends RefCounted
## Общие элементы интерфейса: графитовые панели, янтарные акценты.

const AMBER := Color(1.0, 0.68, 0.2)
const TEXT := Color(0.9, 0.93, 0.97)
const MUTED := Color(0.62, 0.68, 0.76)


static func style(bg: Color, border := Color(0, 0, 0, 0), margin := 18.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.border_width_left = 4 if border.a > 0.0 else 0
	s.set_corner_radius_all(6)
	s.set_content_margin_all(margin)
	return s


static func theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 24
	t.set_color("font_color", "Label", TEXT)
	t.set_stylebox("panel", "PanelContainer", style(Color(0.055, 0.07, 0.095, 0.84), AMBER))
	t.set_stylebox("normal", "Button", style(Color(0.11, 0.135, 0.175, 0.95), Color(0.35, 0.4, 0.48), 12.0))
	t.set_stylebox("hover", "Button", style(Color(0.19, 0.22, 0.28, 0.98), AMBER, 12.0))
	t.set_stylebox("pressed", "Button", style(Color(0.3, 0.23, 0.12, 0.98), AMBER, 12.0))
	t.set_stylebox("disabled", "Button", style(Color(0.09, 0.1, 0.12, 0.8), Color(0.2, 0.2, 0.22), 12.0))
	t.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	return t


static func label(text: String, size := 24, color := TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func button(text: String, action: Callable, width := 440.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 52)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.pressed.connect(action)
	return b


static func panel(parent: Control, preset: int, offset := Vector2.ZERO) -> VBoxContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	p.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, 24)
	p.position += offset
	var h := Control.GROW_DIRECTION_BOTH
	var v := Control.GROW_DIRECTION_BOTH
	if preset in [Control.PRESET_TOP_LEFT, Control.PRESET_BOTTOM_LEFT, Control.PRESET_CENTER_LEFT]:
		h = Control.GROW_DIRECTION_END
	elif preset in [Control.PRESET_TOP_RIGHT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_RIGHT]:
		h = Control.GROW_DIRECTION_BEGIN
	if preset in [Control.PRESET_TOP_LEFT, Control.PRESET_TOP_RIGHT, Control.PRESET_CENTER_TOP]:
		v = Control.GROW_DIRECTION_END
	elif preset in [Control.PRESET_BOTTOM_LEFT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_BOTTOM]:
		v = Control.GROW_DIRECTION_BEGIN
	p.grow_horizontal = h
	p.grow_vertical = v
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(box)
	return box
