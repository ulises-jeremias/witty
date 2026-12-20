module inspector

import input
import renderer
import terminal
import math
import ui
import encoding.utf8.validate

const max_key_events = 50

// KeyEvent is one keyboard event captured by the terminal inspector. It owns
// the cloned UTF-8, binding, and PTY data stored in its fields.
pub struct KeyEvent {
pub mut:
	event          input.KeyEvent
	binding        []input.Action
	pty            []u8
	imgui_selected bool
}

pub fn KeyEvent.init(event input.KeyEvent) KeyEvent {
	return KeyEvent{
		event: input.KeyEvent{
			...event
			utf8: event.utf8.clone()
		}
	}
}

pub fn (mut event KeyEvent) deinit() {
	event.event.utf8 = ''
	event.binding.clear()
	event.pty.clear()
}

// label is the text used for an event in the inspector's key stream.
pub fn (event &KeyEvent) label() string {
	mut result := match event.event.action {
		.press { 'Press: ' }
		.release { 'Release: ' }
		.repeat { 'Repeat: ' }
	}

	if event.event.mods.shift() {
		result += 'Shift+'
	}
	if event.event.mods.ctrl() {
		result += 'Ctrl+'
	}
	if event.event.mods.alt() {
		result += 'Alt+'
	}
	if event.event.mods.super_() {
		result += 'Super+'
	}
	result += if event.event.key == .unidentified && event.event.utf8.len > 0 {
		event.event.utf8
	} else {
		event.event.key.str()
	}
	if event.event.composing {
		result += ' (composing)'
	}
	return result
}

// utf8_codepoints formats the event text exactly as the key detail widget.
pub fn (event &KeyEvent) utf8_codepoints() string {
	mut writer := FixedDiagnosticWriter{
		data: []u8{len: 1024}
	}
	if validate.utf8_string(event.event.utf8) {
		for cp in event.event.utf8.runes() {
			writer.write('U+${u32(cp):X} ') or { break }
		}
	} else {
		writer.write('(invalid utf-8)') or {}
	}
	writer.write('\x00') or {}
	return writer.written_text()
}

// PTY text uses the source stream's 256-byte diagnostic writer.
pub fn (event &KeyEvent) pty_text() string {
	return event.pty_table_text()
}

// Inspector owns the inspection streams associated with one terminal surface.
pub struct Inspector {
pub mut:
	// This must remain the first field: renderer.RenderState treats its opaque
	// inspector pointer as this cycle-breaking bridge prefix.
	renderer_bridge renderer.InspectorOverlayBridge
	key_events      []KeyEvent
	mouse           InspectorMouse
	terminal_info   TerminalInfo
	vt_stream       VTStream
	renderer        RendererInfo
	// show_demo_window is kept for API compatibility; the ui-based inspector
	// has no Dear ImGui demo window.
	show_demo_window bool = true
mut:
	gui        Gui
	id_prefix  string
	active_tab InspectorTab
}

// InspectorTab is one of the inspector panels; they replace the former ImGui
// windows and are shown one at a time.
enum InspectorTab {
	terminal
	surface
	keyboard
	termio
	renderer
}

fn (tab InspectorTab) title() string {
	return match tab {
		.terminal { 'Terminal' }
		.surface { 'Surface' }
		.keyboard { 'Keyboard' }
		.termio { 'Terminal IO' }
		.renderer { 'Renderer' }
	}
}

const inspector_tabs = [InspectorTab.terminal, .surface, .keyboard, .termio, .renderer]
const inspector_tab_bar_h = 32.0
const inspector_body_pad = 10.0

pub struct InspectorMouse {
pub mut:
	last_xpos  f64
	last_ypos  f64
	last_point ?terminal.Pin
}

pub struct RendererInfo {
mut:
	features []renderer.OverlayFeature
}

// overlay_features returns an owned copy of the renderer debug overlays in
// their activation order, matching Ghostty's AutoArrayHashMap values view.
pub fn (self &RendererInfo) overlay_features() []renderer.OverlayFeature {
	return self.features.clone()
}

// deinit releases the renderer inspector's owned feature list.
pub fn (mut self RendererInfo) deinit() {
	self.features.clear()
}

fn (mut self RendererInfo) set_feature(feature renderer.OverlayFeature, enabled bool) {
	index := self.features.index(feature)
	if enabled {
		if index < 0 {
			self.features << feature
		}
	} else if index >= 0 {
		self.features.delete(index)
	}
}

// SurfaceInfo is the runtime-neutral projection consumed by Ghostty's Surface
// inspector widget. Core creates it while holding the renderer-state mutex.
pub struct SurfaceInfo {
pub:
	screen_width     u32
	screen_height    u32
	grid_columns     u32
	grid_rows        u32
	cell_width       u32
	cell_height      u32
	padding_top      u32
	padding_bottom   u32
	padding_left     u32
	padding_right    u32
	font_points      f32
	font_pixels      f64
	hover_grid_x     u32
	hover_grid_y     u32
	hover_terminal_x i64
	hover_terminal_y i64
	click_pressed    [input.mouse_button_max]bool
	click_grid_x     u32
	click_grid_y     u32
	left_click_xpos  f64
	left_click_ypos  f64
}

pub fn Inspector.init() !Inspector {
	return Inspector{
		renderer_bridge: renderer.InspectorOverlayBridge{
			overlay_features_fn: inspector_overlay_features
			record_pty_read_fn:  inspector_record_pty_read
		}
		key_events:      []KeyEvent{cap: 2}
		vt_stream:       VTStream.init()
	}
}

fn inspector_overlay_features(ptr voidptr) []renderer.OverlayFeature {
	if isnil(ptr) {
		return []renderer.OverlayFeature{}
	}
	insp := unsafe { &Inspector(ptr) }
	return insp.renderer.overlay_features()
}

fn inspector_record_pty_read(ptr voidptr, t &terminal.Terminal, data []u8) ! {
	if isnil(ptr) {
		return
	}
	mut insp := unsafe { &Inspector(ptr) }
	insp.vt_stream.record_pty_read(t, data)!
}

pub fn (mut self Inspector) deinit() {
	self.clear_key_events()
	self.vt_stream.deinit()
	self.renderer.deinit()
}

pub fn (mut self Inspector) clear_key_events() {
	for mut event in self.key_events {
		event.deinit()
	}
	self.key_events.clear()
}

// renderer_info returns the mutable renderer inspector panel, matching the
// source convenience accessor.
pub fn (mut self Inspector) renderer_info() &RendererInfo {
	return &self.renderer
}

// record_pty_read advances the inspector's parallel parser for every byte in
// the read before the real terminal parser mutates its state. V's translated
// parser owns its event allocations, so no allocator argument is required.
pub fn (mut self Inspector) record_pty_read(term &terminal.Terminal, data []u8) ! {
	self.vt_stream.record_pty_read(term, data)!
}

// record_key_event appends to Ghostty's bounded 50-event stream, evicting and
// deinitializing the oldest event after the limit is reached.
pub fn (mut self Inspector) record_key_event(event KeyEvent) bool {
	if self.key_events.len == max_key_events {
		mut oldest := self.key_events[0]
		oldest.deinit()
		self.key_events.delete(0)
	}
	self.key_events << event
	return true
}

// view builds one frame of the inspector inside frame (absolute window
// coordinates). Every control id it emits starts with id_prefix.
pub fn (mut self Inspector) view(id_prefix string, frame ui.Rect, surface_info SurfaceInfo, mut term terminal.Terminal) ui.Element {
	self.id_prefix = id_prefix
	mut tabs := []ui.Element{cap: inspector_tabs.len}
	mut x := 6.0
	for tab in inspector_tabs {
		title := tab.title()
		width := gui_measure(title) + 24
		active := tab == self.active_tab
		tabs << ui.button('${id_prefix}tab/${tab}', title, ui.rect(x, 5, width, 24), ui.BoxStyle{
			bg:     if active { gui_selected_bg } else { gui_control_bg }
			radius: 4
		}, ui.TextStyle{
			...gui_text_style
			bold: active
		})
		x += width + 4
	}
	body_frame := ui.rect(0, inspector_tab_bar_h, frame.width, math.max(1, frame.height - inspector_tab_bar_h))
	content_w := math.max(1, body_frame.width - 2 * inspector_body_pad - gui_child_scrollbar_w)
	self.gui.begin_frame('${id_prefix}p/${self.active_tab}/', content_w)
	match self.active_tab {
		.terminal {
			self.terminal_info.draw(mut self.gui, true, mut term)
		}
		.surface {
			draw_surface_info(mut self.gui, true, surface_info)
		}
		.keyboard {
			self.draw_key_stream(mut self.gui, true)
		}
		.termio {
			self.vt_stream.draw(mut self.gui, term.colors.palette.current)
		}
		.renderer {
			self.renderer.draw(mut self.gui, true)
		}
	}
	elements, content_h := self.gui.end_frame()
	return ui.view('${id_prefix}root', frame, ui.BoxStyle{ bg: gui_bg }, [
		ui.view('${id_prefix}tabs', ui.rect(0, 0, frame.width, inspector_tab_bar_h), ui.BoxStyle{
			bg: gui_child_bg
		}, tabs),
		ui.scroll('${id_prefix}body/${self.active_tab}', body_frame, gui_bg, [
			ui.view('', ui.rect(inspector_body_pad, inspector_body_pad, content_w, content_h +
				inspector_body_pad), gui_transparent_box, elements),
		]),
	])
}

// handle_control consumes a control id from a previous view(): returns false
// for ids that do not start with this inspector's id prefix.
pub fn (mut self Inspector) handle_control(id string) bool {
	if self.id_prefix.len == 0 || !id.starts_with(self.id_prefix) {
		return false
	}
	rest := id[self.id_prefix.len..]
	if rest.starts_with('tab/') {
		name := rest['tab/'.len..]
		for tab in inspector_tabs {
			if tab.str() == name {
				self.active_tab = tab
			}
		}
		return true
	}
	if self.gui.is_field(id) {
		self.gui.set_field_text(id, ui.text(id))
	} else {
		self.gui.click(id)
	}
	return true
}

// draw renders the source renderer-info widget.
pub fn (mut self RendererInfo) draw(mut context Gui, open bool) {
	if !open {
		return
	}

	context.set_next_item_open(true)
	if !context.collapsing_header('Overlays') {
		return
	}

	context.separator_text('Hyperlinks')
	mut hyperlinks := self.features.contains(.highlight_hyperlinks)
	_, hyperlinks = context.checkbox('Overlay Hyperlinks', hyperlinks)
	context.same_line()
	help_marker(mut context, 'When enabled, highlights OSC8 hyperlinks.')
	self.set_feature(.highlight_hyperlinks, hyperlinks)

	context.separator_text('Semantic Prompts')
	mut semantic_prompts := self.features.contains(.semantic_prompts)
	_, semantic_prompts = context.checkbox('Overlay Semantic Prompts', semantic_prompts)
	context.same_line()
	help_marker(mut context, 'When enabled, highlights OSC 133 semantic prompts.')
	self.set_feature(.semantic_prompts, semantic_prompts)

	context.indent()
	defer {
		context.unindent()
	}
	context.text_disabled('Colors:')

	prompt_rgb := renderer.OverlayColor.semantic_prompt.rgb()
	_ = context.color_button('##prompt_color', Color{
		r: f32(prompt_rgb.r) / 255.0
		g: f32(prompt_rgb.g) / 255.0
		b: f32(prompt_rgb.b) / 255.0
	})
	context.same_line()
	context.text('Prompt')

	input_rgb := renderer.OverlayColor.semantic_input.rgb()
	_ = context.color_button('##input_color', Color{
		r: f32(input_rgb.r) / 255.0
		g: f32(input_rgb.g) / 255.0
		b: f32(input_rgb.b) / 255.0
	})
	context.same_line()
	context.text('Input')
}

fn draw_surface_info(mut context Gui, open bool, info SurfaceInfo) {
	if !open {
		return
	}
	if context.collapsing_header('Help') {
		context.text_wrapped('This window displays information about the surface (window). A surface is the graphical area that displays the terminal content. It includes dimensions, font sizing, and mouse state information specific to this window instance.')
	}

	context.separator_text('Dimensions')
	draw_dimensions_table(mut context, info)
	context.separator_text('Font')
	draw_font_table(mut context, info)
	context.separator_text('Mouse')
	draw_mouse_table(mut context, info)
}

fn draw_dimensions_table(mut context Gui, info SurfaceInfo) {
	_ = context.begin_table('table_size', 2, 0)
	defer {
		context.end_table()
	}
	draw_info_row(mut context, 'Screen Size', '${info.screen_width}px x ${info.screen_height}px')
	draw_info_row(mut context, 'Grid Size', '${info.grid_columns}c x ${info.grid_rows}r')
	draw_info_row(mut context, 'Cell Size', '${info.cell_width}px x ${info.cell_height}px')
	draw_info_row(mut context, 'Window Padding',
		'T=${info.padding_top} B=${info.padding_bottom} L=${info.padding_left} R=${info.padding_right} px')
}

fn draw_font_table(mut context Gui, info SurfaceInfo) {
	_ = context.begin_table('table_font', 2, 0)
	defer {
		context.end_table()
	}
	draw_info_row(mut context, 'Size (Points)', '${info.font_points:.2f} pt')
	draw_info_row(mut context, 'Size (Pixels)', '${info.font_pixels:.2f} px')
}

fn draw_mouse_table(mut context Gui, info SurfaceInfo) {
	_ = context.begin_table('table_mouse', 2, 0)
	defer {
		context.end_table()
	}
	draw_info_row(mut context, 'Hover Grid', 'row=${info.hover_grid_y}, col=${info.hover_grid_x}')
	draw_info_row(mut context, 'Hover Point',
		'(${info.hover_terminal_x}px, ${info.hover_terminal_y}px)')

	context.table_next_row()
	context.table_set_column(0)
	context.text('Click State')
	context.table_set_column(1)
	mut any_click := false
	for pressed in info.click_pressed {
		if pressed {
			any_click = true
			break
		}
	}
	if !any_click {
		context.text('none')
	} else {
		labels := ['?', 'L', 'R', 'M', '{4}', '{5}', '{6}', '{7}', '{8}', '{9}', '{10}']
		for i, pressed in info.click_pressed {
			if pressed {
				context.same_line()
				context.text(labels[i])
			}
		}
	}

	draw_info_row(mut context, 'Click Grid', 'row=${info.click_grid_y}, col=${info.click_grid_x}')
	draw_info_row(mut context, 'Click Point',
		'(${u32(info.left_click_xpos)}px, ${u32(info.left_click_ypos)}px)')
}

fn draw_info_row(mut context Gui, label string, value string) {
	context.table_next_row()
	context.table_set_column(0)
	context.text(label)
	context.table_set_column(1)
	context.text(value)
}

fn (mut self Inspector) draw_key_stream(mut context Gui, open bool) {
	if !open {
		return
	}
	if self.key_events.len == 0 {
		context.text('No recorded key events. Press a key with the terminal focused to record it.')
		return
	}

	if context.button('Clear') {
		self.clear_key_events()
	}
	context.separator()

	if !context.begin_table('table_key_events', 6, table_flags_key_stream) {
		return
	}
	defer {
		context.end_table()
	}
	context.table_setup_scroll_freeze(0, 1)
	context.table_setup_column('Action', table_column_width_fixed, 80)
	context.table_setup_column('Key', table_column_width_fixed, 160)
	context.table_setup_column('Mods', table_column_width_fixed, 150)
	context.table_setup_column('UTF-8', table_column_width_fixed, 80)
	context.table_setup_column('PTY Encoding', table_column_width_stretch, 0)
	context.table_setup_column('Binding', table_column_width_stretch, 0)
	context.table_headers_row()

	for offset in 0 .. self.key_events.len {
		index := self.key_events.len - offset - 1
		mut event := &self.key_events[index]
		context.push_id_int(index)

		context.table_next_row()
		context.table_set_bg_color(1, action_color(event.event.action))

		context.table_set_column(0)
		context.text_colored(action_text_color(event.event.action), event.event.action.str())

		context.table_set_column(1)
		key_name := if event.event.key == .unidentified && event.event.utf8.len > 0 {
			event.event.utf8
		} else {
			event.event.key.str()
		}
		context.text_colored(rgba_color(key_color(event.event.key)), key_name)
		if event.event.composing {
			context.same_line()
			context.text_colored(Color{ r: 1.0, g: 0.6, b: 0.0 }, '*')
			context.item_tooltip('Composing (dead key)')
		}

		context.table_set_column(2)
		draw_modifiers(mut context, event.event.mods)

		context.table_set_column(3)
		if event.event.utf8.len == 0 {
			context.text_disabled('-')
		} else {
			context.text(event.utf8_table_codepoints())
		}

		context.table_set_column(4)
		if event.pty.len == 0 {
			context.text_disabled('-')
		} else {
			context.text(event.pty_table_text())
		}

		context.table_set_column(5)
		if event.binding.len == 0 {
			context.text_disabled('-')
		} else {
			context.text(event.binding_table_text())
		}

		context.pop_id()
	}
}

fn draw_modifiers(mut context Gui, mods input.Mods) {
	if mods.empty() {
		context.text_disabled('-')
		return
	}
	tooltip := modifiers_tooltip(mods)
	for enabled_label in [
		ModifierBadge{mods.shift(), 'S'},
		ModifierBadge{mods.ctrl(), 'C'},
		ModifierBadge{mods.alt(), 'A'},
		ModifierBadge{mods.super_(), 'M'},
	] {
		if !enabled_label.enabled {
			continue
		}
		_ = context.small_button(enabled_label.label)
		context.item_tooltip(tooltip)
		context.same_line()
	}
	context.new_line()
}

struct ModifierBadge {
	enabled bool
	label   string
}

fn modifiers_tooltip(mods input.Mods) string {
	mut names := []string{cap: 4}
	if mods.shift() {
		names << 'Shift'
	}
	if mods.ctrl() {
		names << 'Ctrl'
	}
	if mods.alt() {
		names << 'Alt'
	}
	if mods.super_() {
		names << 'Super'
	}
	return names.join('+')
}

fn action_color(action input.KeyAction) u32 {
	return match action {
		.press { 0x1a4a6f4a }
		.release { 0x1a6a5a5a }
		.repeat { 0x1a4a5a6f }
	}
}

fn action_text_color(action input.KeyAction) Color {
	return match action {
		.press {
			Color{
				r: 0.4
				g: 1.0
				b: 0.4
			}
		}
		.release {
			Color{
				r: 0.6
				g: 0.6
				b: 1.0
			}
		}
		.repeat {
			Color{
				r: 1.0
				g: 1.0
				b: 0.4
			}
		}
	}
}

fn key_color(key input.Key) u32 {
	hue := f32(u32(key) * 47) / 256.0
	return hsv_to_rgba(hue, 0.5, 0.9, 1.0)
}

fn hsv_to_rgba(h f32, s f32, v f32, a f32) u32 {
	i := u32(h * 6.0)
	f := h * 6.0 - f32(i)
	p := v * (1.0 - s)
	q := v * (1.0 - f * s)
	t := v * (1.0 - (1.0 - f) * s)
	mut r := f32(0)
	mut g := f32(0)
	mut b := f32(0)
	match i % 6 {
		0 {
			r = v
			g = t
			b = p
		}
		1 {
			r = q
			g = v
			b = p
		}
		2 {
			r = p
			g = v
			b = t
		}
		3 {
			r = p
			g = q
			b = v
		}
		4 {
			r = t
			g = p
			b = v
		}
		else {
			r = v
			g = p
			b = q
		}
	}

	return (u32(a * 255.0) << 24) | (u32(b * 255.0) << 16) | (u32(g * 255.0) << 8) | u32(r * 255.0)
}

fn rgba_color(value u32) Color {
	return Color{
		r: f32(value & 0xff) / 255.0
		g: f32((value >> 8) & 0xff) / 255.0
		b: f32((value >> 16) & 0xff) / 255.0
		a: f32((value >> 24) & 0xff) / 255.0
	}
}

fn (event &KeyEvent) utf8_table_codepoints() string {
	mut writer := FixedDiagnosticWriter{
		data: []u8{len: 128}
	}
	if validate.utf8_string(event.event.utf8) {
		for cp in event.event.utf8.runes() {
			writer.write('U+${u32(cp):X} ') or { break }
		}
	} else {
		writer.write('?') or {}
	}
	writer.write('\x00') or {}
	return writer.written_text()
}

fn (event &KeyEvent) pty_table_text() string {
	mut writer := FixedDiagnosticWriter{
		data: []u8{len: 256}
	}
	for byte in event.pty {
		if byte == 0x1b {
			writer.write('ESC ') or { break }
		} else if byte > 0x20 && byte < 0x7f {
			writer.write(byte.ascii_str()) or { break }
		} else {
			writer.write('0x${byte:X} ') or { break }
		}
	}
	writer.write('\x00') or {}
	return writer.written_text()
}

fn (event &KeyEvent) binding_table_text() string {
	mut writer := FixedDiagnosticWriter{
		data: []u8{len: 256}
	}
	for index, action in event.binding {
		if index > 0 { writer.write(', ') or { break } }
		writer.write(action.tag().str()) or { break }
	}
	writer.write('\x00') or {}
	return writer.written_text()
}
