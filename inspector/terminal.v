module inspector

import terminal

// DetachableHeader is the state from Ghostty's inspector/widgets.zig. The
// ui-based inspector has no detachable windows, so a header is always drawn
// attached, as a collapsing header.
pub struct DetachableHeader {
mut:
	detached     bool
	dock         bool = true
	window_first bool = true
}

// DetachableHeaderState is the state for Ghostty's callback-based detachable
// header helper. show_window is retained for callers; content is always shown
// beneath the header.
pub struct DetachableHeaderState {
pub mut:
	show_window bool
mut:
	first_show bool
}

// help_marker draws a disabled marker with a hover tooltip.
pub fn help_marker(mut context Gui, text string) {
	context.help_marker(text)
}

// detachable_header renders content beneath a collapsing header. V's generic
// callback is the counterpart of the source anytype context and comptime
// callback.
pub fn detachable_header[T](mut context Gui, label string, mut state DetachableHeaderState, value T, content_fn fn (T)) {
	state.first_show = false
	if context.collapsing_header(label) {
		content_fn(value)
	}
}

// window_end is kept for the source API; there are no detached windows.
pub fn (self &DetachableHeader) window_end(mut context Gui) {
	_ = self
	_ = context
}

// window always reports none: the header is attached and no window exists.
pub fn (mut self DetachableHeader) window(mut context Gui, label string) ?bool {
	_ = context
	_ = label
	return none
}

// header draws the collapsing header.
pub fn (mut self DetachableHeader) header(mut context Gui, label string) bool {
	self.detached = false
	return context.collapsing_header(label)
}

pub struct TerminalInfo {
mut:
	show_palette  bool
	misc_header   DetachableHeader
	layout_header DetachableHeader
	mouse_header  DetachableHeader
	color_header  DetachableHeader
	modes_header  DetachableHeader
	screens       map[terminal.ScreenKey]ScreenInfo
}

// draw renders the Terminal panel. The former palette and screen windows are
// shown inline below the headers, each with a Close button.
pub fn (mut self TerminalInfo) draw(mut context Gui, open bool, mut term terminal.Terminal) {
	if open {
		self.draw_open(mut context, mut term)
	}

	if self.show_palette {
		context.separator_text('256-Color Palette')
		context.push_id_str('palette_window')
		if context.small_button('Close') {
			self.show_palette = false
		} else {
			draw_terminal_palette(mut context, 'palette', term.colors.palette.current)
		}
		context.pop_id()
	}

	self.draw_screen_window(mut context, .primary, mut term)
	self.draw_screen_window(mut context, .alternate, mut term)
}

fn (mut self TerminalInfo) draw_open(mut context Gui, mut term terminal.Terminal) {
	draw_terminal_screens(mut context, mut term, mut self.screens)

	if self.misc_header.header(mut context, 'Misc') {
		draw_terminal_misc(mut context, term)
	}

	if self.layout_header.header(mut context, 'Layout') {
		draw_terminal_layout(mut context, mut term)
	}

	if self.mouse_header.header(mut context, 'Mouse') {
		draw_terminal_mouse(mut context, term)
	}

	if self.color_header.header(mut context, 'Color') {
		self.show_palette = draw_terminal_color(mut context, term, self.show_palette)
	}

	if self.modes_header.header(mut context, 'Modes') {
		draw_terminal_modes(mut context, term)
	}
}

fn (mut self TerminalInfo) draw_screen_window(mut context Gui, key terminal.ScreenKey, mut term terminal.Terminal) {
	if key !in self.screens {
		return
	}
	mut screen := term.screens.get(key) or {
		self.screens.delete(key)
		return
	}
	context.separator_text('Screen: ${key}')
	context.push_id_str('screen_${key}')
	defer {
		context.pop_id()
	}
	if context.small_button('Close') {
		self.screens.delete(key)
		return
	}
	mut info := self.screens[key]
	info.draw(mut context, true, mut screen, key, term.screens.active_key,
		term.flags.modify_other_keys_2(), term.colors.palette.current)
	self.screens[key] = info
}

fn draw_terminal_screens(mut context Gui, mut term terminal.Terminal, mut screens map[terminal.ScreenKey]ScreenInfo) {
	if !context.begin_table('screens', 3, table_flags_borders_row_bg_sizing_fixed_fit) {
		return
	}
	defer {
		context.end_table()
	}
	context.table_setup_column('Screen', table_column_width_fixed, 0)
	context.table_setup_column('Status', table_column_width_fixed, 0)
	context.table_setup_column('', table_column_width_fixed, 0)
	context.screens_table_headers('A terminal can have multiple screens, only one of which is active at a time. Each screen has its own grid, contents, and other state. This section allows you to inspect the different screens managed by the terminal.')

	for key in [terminal.ScreenKey.primary, .alternate] {
		initialized := term.screens.get(key) != none
		active := term.screens.active_key == key
		context.table_next_row()
		context.table_set_column(0)
		context.text(key.str())
		context.table_set_column(1)
		if active {
			context.text_colored(Color{ r: 0.4, g: 1.0, b: 0.4 }, 'active')
		} else if initialized {
			context.text_colored(Color{ r: 0.6, g: 0.6, b: 0.6 }, 'initialized')
		} else {
			context.text_colored(Color{ r: 0.4, g: 0.4, b: 0.4 }, '(not initialized)')
		}
		context.table_set_column(2)
		context.push_id_int(int(key))
		context.begin_disabled(!initialized)
		if context.button('View') && key !in screens {
			screens[key] = ScreenInfo{}
		}
		context.end_disabled()
		context.pop_id()
	}
}

fn draw_terminal_misc(mut context Gui, term &terminal.Terminal) {
	if !context.begin_table('table_misc', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}

	draw_terminal_label(mut context, 'Working Directory',
		'The current working directory reported by the shell.')
	context.table_set_column(1)
	if term.pwd.len > 0 {
		context.text(term.pwd)
	} else {
		context.text_disabled('(none)')
	}

	draw_terminal_label(mut context, 'Focused', 'Whether the terminal itself is currently focused.')
	context.table_set_column(1)
	context.checkbox('##focused', term.flags.focused())

	draw_terminal_label(mut context, 'Previous Char',
		'The previously printed character, used only for the REP sequence.')
	context.table_set_column(1)
	if previous := term.previous_char {
		context.text('U+${previous:04X}')
	} else {
		context.text_disabled('(none)')
	}
}

fn draw_terminal_layout(mut context Gui, mut term terminal.Terminal) {
	if !context.begin_table('table_layout', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}

	draw_terminal_label(mut context, 'Grid', 'The size of the terminal grid in columns and rows.')
	context.table_set_column(1)
	context.text('${term.cols}c x ${term.rows}r')

	draw_terminal_label(mut context, 'Pixels', 'The size of the terminal grid in pixels.')
	context.table_set_column(1)
	context.text('${term.width_px}w x ${term.height_px}h')

	draw_terminal_label(mut context, 'Scroll Region',
		'The scrolling region boundaries (top, bottom, left, right).')
	context.table_set_column(1)
	context.push_item_width_for_text('00000')
	defer {
		context.pop_item_width()
	}

	mut override := term.scrolling_region
	mut changed := false
	max_row := if term.rows > 0 { term.rows - 1 } else { u16(0) }
	max_col := if term.cols > 0 { term.cols - 1 } else { u16(0) }

	context.align_text_to_frame_padding()
	context.text('T:')
	context.same_line()
	mut input_changed, mut updated := context.input_u16('##scroll_top', override.top)
	if input_changed {
		override.top = if updated > max_row { max_row } else { updated }
		changed = true
	}

	context.same_line()
	context.text('B:')
	context.same_line()
	input_changed, updated = context.input_u16('##scroll_bottom', override.bottom)
	if input_changed {
		override.bottom = if updated > max_row { max_row } else { updated }
		changed = true
	}

	context.same_line()
	context.text('L:')
	context.same_line()
	input_changed, updated = context.input_u16('##scroll_left', override.left)
	if input_changed {
		override.left = if updated > max_col { max_col } else { updated }
		changed = true
	}

	context.same_line()
	context.text('R:')
	context.same_line()
	input_changed, updated = context.input_u16('##scroll_right', override.right)
	if input_changed {
		override.right = if updated > max_col { max_col } else { updated }
		changed = true
	}

	if changed && override.top < override.bottom && override.left < override.right {
		term.scrolling_region = override
	}
}

fn draw_terminal_mouse(mut context Gui, term &terminal.Terminal) {
	if !context.begin_table('table_mouse', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}

	draw_terminal_label(mut context, 'Event Mode',
		'The mouse event reporting mode set by the application.')
	context.table_set_column(1)
	context.text(terminal_enum_name(term.flags.mouse_event().str()))

	draw_terminal_label(mut context, 'Format', 'The mouse event encoding format.')
	context.table_set_column(1)
	context.text(terminal_enum_name(term.flags.mouse_format().str()))

	draw_terminal_label(mut context, 'Shape', 'The current mouse cursor shape set by the application.')
	context.table_set_column(1)
	context.text(terminal_enum_name(term.mouse_shape.str()))

	draw_terminal_label(mut context, 'Shift Capture',
		'XTSHIFTESCAPE state for capturing shift in mouse protocol.')
	context.table_set_column(1)
	if term.flags.mouse_shift_capture() == .null_ {
		context.text_disabled('(unset)')
	} else {
		context.text(terminal_enum_name(term.flags.mouse_shift_capture().str()))
	}
}

fn draw_terminal_color(mut context Gui, term &terminal.Terminal, show_palette bool) bool {
	mut updated_show_palette := show_palette
	context.text_wrapped('Color state for the terminal. Note these colors only apply to the palette and unstyled colors. Many modern terminal applications use direct RGB colors which are not reflected here.')
	context.separator()

	if !context.begin_table('table_color', 2, 0) {
		return updated_show_palette
	}
	defer {
		context.end_table()
	}

	draw_terminal_label(mut context, 'Background', 'Unstyled cell background color.')
	context.table_set_column(1)
	draw_dynamic_rgb(mut context, 'bg_color', term.colors.background)

	draw_terminal_label(mut context, 'Foreground', 'Unstyled cell foreground color.')
	context.table_set_column(1)
	draw_dynamic_rgb(mut context, 'fg_color', term.colors.foreground)

	draw_terminal_label(mut context, 'Cursor', 'Cursor coloring set by escape sequences.')
	context.table_set_column(1)
	draw_dynamic_rgb(mut context, 'cursor_color', term.colors.cursor)

	draw_terminal_label(mut context, 'Palette', 'The 256-color palette.')
	context.table_set_column(1)
	if context.button('View') {
		updated_show_palette = true
	}
	return updated_show_palette
}

fn draw_terminal_modes(mut context Gui, term &terminal.Terminal) {
	if !context.begin_table('table_modes', 3, table_flags_row_bg_sizing_fixed_fit) {
		return
	}
	defer {
		context.end_table()
	}

	context.table_setup_column('', table_column_no_resize, 0)
	context.table_setup_column('Number', table_column_prefer_sort_ascending, 0)
	context.table_setup_column('Name', table_column_width_stretch, 0)
	context.table_headers_row()

	$for enum_value in terminal.Mode.values {
		mode := terminal.Mode(enum_value.value)
		context.table_next_row()
		context.push_id_int(int(mode))
		context.table_set_column(0)
		context.checkbox('##checkbox', term.modes.get(mode))
		context.table_set_column(1)
		prefix := if terminal.mode_is_ansi(mode) { '' } else { '?' }
		context.text('${prefix}${terminal.mode_value(mode)}')
		context.table_set_column(2)
		context.text(enum_value.name)
		context.pop_id()
	}
}

fn draw_dynamic_rgb(mut context Gui, label string, rgb terminal.DynamicRGB) bool {
	columns := if rgb.override_color != none { 2 } else { 1 }
	if !context.begin_table(label, columns, 1 << 13) {
		return false
	}
	defer {
		context.end_table()
	}

	if rgb.override_color != none {
		context.table_setup_column('##label', table_column_width_fixed, 0)
	}
	context.table_setup_column('##value', table_column_width_stretch, 0)

	if color := rgb.override_color {
		context.table_next_row()
		context.table_set_column(0)
		context.text('override:')
		context.same_line()
		help_marker(mut context, 'Overridden color set by escape sequences.')
		context.table_set_column(1)
		context.color_edit3('##override', gui_color(color), color_edit_flags_none)
	}

	context.table_next_row()
	context.table_set_column(0)
	if color := rgb.default_color {
		if rgb.override_color != none {
			context.text('default:')
			context.same_line()
			help_marker(mut context, 'Default color from configuration.')
			context.table_set_column(1)
		}
		context.color_edit3('##default', gui_color(color), color_edit_flags_none)
	} else {
		context.text_disabled('(unset)')
	}
	return false
}

fn draw_terminal_palette(mut context Gui, label string, palette [256]terminal.RGB) {
	context.push_id_str(label)
	defer {
		context.pop_id()
	}
	for row in 0 .. 16 {
		for col in 0 .. 16 {
			index := row * 16 + col
			palette_color := palette[index]
			if col > 0 {
				context.same_line()
			}
			context.push_id_int(index)
			context.color_edit3('##color', gui_color(palette_color),
				color_edit_flags_no_inputs)
			context.item_tooltip('${index}: #${palette_color.r:02X}${palette_color.g:02X}${palette_color.b:02X}')
			context.pop_id()
		}
	}
}

fn draw_terminal_label(mut context Gui, label string, help string) {
	context.table_next_row()
	context.table_set_column(0)
	context.text(label)
	context.same_line()
	help_marker(mut context, help)
}

fn terminal_enum_name(value string) string {
	return if value.ends_with('_') { value[..value.len - 1] } else { value }
}

fn gui_color(color terminal.RGB) Color {
	return Color{
		r: f32(color.r) / 255.0
		g: f32(color.g) / 255.0
		b: f32(color.b) / 255.0
	}
}
