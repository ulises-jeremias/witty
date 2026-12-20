module inspector

import math
import ui

// Gui is the inspector's immediate-mode widget builder. Its calls follow
// Dear ImGui's semantics (a flow-layout cursor, same_line, an ID stack, tables
// and widgets that report interaction through their return values), but each
// frame produces a tree of ui.Elements instead of ImGui draw lists.
//
// Interaction arrives between frames: the host reports a clicked, toggled or
// edited control by its id through Inspector.handle_control, and the widget
// emitting that id observes it on the next frame, the way an ImGui widget
// reports a click from the frame after the mouse was released.

// Color is a normalized RGBA color, the inspector's local stand-in for ImVec4.
pub struct Color {
pub:
	r f32
	g f32
	b f32
	a f32 = 1.0
}

fn (c Color) rgb() u32 {
	return (color_channel(c.r) << 16) | (color_channel(c.g) << 8) | color_channel(c.b)
}

fn color_channel(value f32) u32 {
	clamped := if value < 0 {
		f32(0)
	} else if value > 1 {
		f32(1)
	} else {
		value
	}
	return u32(math.round(f64(clamped) * 255.0))
}

// ImGui table, tree node and color-edit flag values kept by the widget code.
// The builder interprets the sizing, row background and color-input bits.
pub const table_flags_key_stream = (1 << 0) | (1 << 7) | (1 << 8) | (1 << 9) | (1 << 10) | (1 << 13) | (1 << 25)
pub const table_column_width_stretch = 1 << 3
pub const table_column_width_fixed = 1 << 4
pub const table_column_no_resize = 1 << 5
pub const table_column_prefer_sort_ascending = 1 << 14
pub const table_flags_borders_row_bg = (1 << 6) | (1 << 7) | (1 << 8) | (1 << 9) | (1 << 10)
pub const table_flags_borders_row_bg_sizing_fixed_fit = (1 << 6) | (1 << 7) | (1 << 8) | (1 << 9) | (1 << 10) | (1 << 13)
pub const table_flags_row_bg_sizing_fixed_fit = (1 << 6) | (1 << 13)
pub const table_flags_inner_v_row_bg_sizing_fixed_fit = (1 << 6) | (1 << 9) | (1 << 13)
pub const tree_node_flags_page_header = (1 << 2) | (1 << 10) | (1 << 12)
pub const color_edit_flags_none = 0
pub const color_edit_flags_no_inputs = 1 << 5
pub const color_edit_flags_style = (1 << 2) | (1 << 7) | (1 << 22)

const table_flag_row_bg = 1 << 6
const table_flag_sizing_fixed_fit = 1 << 13

const gui_text_size = 13.0
const gui_row_h = 20.0
const gui_text_line_h = 17.0
const gui_spacing_x = 8.0
const gui_spacing_y = 4.0
const gui_indent_w = 18.0
const gui_cell_pad_x = 4.0
const gui_cell_pad_y = 2.0
const gui_child_scrollbar_w = 14.0
const gui_default_item_w = 90.0

const gui_bg = u32(0x1e1f22)
const gui_fg = u32(0xe8e9ec)
const gui_disabled_fg = u32(0x8a8d93)
const gui_control_bg = u32(0x393c42)
const gui_header_bg = u32(0x2c3440)
const gui_selected_bg = u32(0x3d5a80)
const gui_child_bg = u32(0x232428)
const gui_border = u32(0x45484f)
const gui_stripe_bg = u32(0x26282c)

const gui_text_style = ui.TextStyle{
	color: gui_fg
	size:  gui_text_size
}
const gui_disabled_style = ui.TextStyle{
	color: gui_disabled_fg
	size:  gui_text_size
}
const gui_left_style = ui.TextStyle{
	color: gui_fg
	size:  gui_text_size
	align: .left
}
const gui_control_box = ui.BoxStyle{
	bg:     gui_control_bg
	radius: 3
}
const gui_transparent_box = ui.BoxStyle{
	transparent: true
}

// GuiBox is one flow-layout container: the panel body, a table cell, a child
// scroll region or a popup. Items are placed relative to its origin.
struct GuiBox {
mut:
	width     f64
	indent    f64
	cursor_y  f64
	prev_x    f64
	prev_y    f64
	line_h    f64
	same      bool
	content_w f64
	content_h f64
	elements  []ui.Element
	last      int = -1
}

fn (b &GuiBox) avail() f64 {
	start := if b.same { b.prev_x } else { b.indent }
	return math.max(1.0, b.width - start)
}

fn (mut b GuiBox) place(width f64, height f64) ui.Rect {
	mut x := b.indent
	mut y := b.cursor_y
	mut line_h := height
	if b.same {
		x = b.prev_x
		y = b.prev_y
		line_h = math.max(b.line_h, height)
	}
	b.same = false
	b.prev_x = x + width + gui_spacing_x
	b.prev_y = y
	b.line_h = line_h
	b.cursor_y = y + line_h + gui_spacing_y
	b.content_w = math.max(b.content_w, x + width)
	b.content_h = math.max(b.content_h, y + line_h)
	return ui.rect(x, y, width, height)
}

fn (mut b GuiBox) push(el ui.Element) {
	b.elements << el
	b.last = b.elements.len - 1
}

struct GuiColumn {
	label string
	flags int
	width f64
}

struct GuiRow {
mut:
	cells  []GuiBox
	bg     u32
	alpha  f64
	has_bg bool
	header bool
}

struct GuiTable {
mut:
	key      string
	columns  int
	flags    int
	depth    int
	avail    f64
	setup    []GuiColumn
	widths   []f64
	rows     []GuiRow
	row      GuiRow
	row_open bool
	col      int = -1
}

fn (t &GuiTable) cell_width(index int) f64 {
	width := if index < t.widths.len { t.widths[index] } else { t.avail / f64(t.columns) }
	return math.max(1.0, width - 2 * gui_cell_pad_x)
}

fn (t &GuiTable) stretches(index int) bool {
	if index < t.setup.len {
		flags := t.setup[index].flags
		if flags & table_column_width_stretch != 0 {
			return true
		}
		if flags & table_column_width_fixed != 0 {
			return false
		}
	}
	if t.flags & table_flag_sizing_fixed_fit != 0 {
		return false
	}
	// ImGui stretches every column of a plain table; label/value tables read
	// better with fixed labels and a stretched final column.
	return index == t.columns - 1
}

struct GuiChild {
	id      string
	avail   f64
	max_h   f64
	bg      u32
	popup   bool
	pop_ids int
}

struct Gui {
mut:
	prefix        string
	ids           []string
	boxes         []GuiBox
	tables        []GuiTable
	children      []GuiChild
	used          map[string]int
	pending       map[string]bool
	clicked       map[string]bool
	field_text    map[string]string
	edited        map[string]bool
	edited_now    map[string]bool
	fields        map[string]bool
	next_fields   map[string]bool
	open          map[string]bool
	next_open     ?bool
	column_widths map[string][]f64
	disabled      []bool
	item_widths   []f64
	next_width    f64
	combos        []string
	popups        []string
}

// begin_frame starts a new frame whose ids start with prefix and whose
// content is laid out width units wide.
fn (mut g Gui) begin_frame(prefix string, width f64) {
	g.prefix = prefix
	g.ids.clear()
	g.boxes = [GuiBox{
		width: width
	}]
	g.tables.clear()
	g.children.clear()
	g.used.clear()
	g.clicked = g.pending.clone()
	g.pending.clear()
	g.edited_now = g.edited.clone()
	g.edited.clear()
	g.next_fields.clear()
	g.next_open = none
	g.disabled.clear()
	g.item_widths.clear()
	g.next_width = 0
	g.combos.clear()
	g.popups.clear()
}

// end_frame closes any widget left open and returns the frame's elements
// with the height they occupy.
fn (mut g Gui) end_frame() ([]ui.Element, f64) {
	for g.tables.len > 0 {
		g.end_table()
	}
	for g.children.len > 0 {
		g.end_child()
	}
	for g.boxes.len > 1 {
		g.boxes.pop()
	}
	g.fields = g.next_fields.clone()
	g.clicked.clear()
	g.edited_now.clear()
	root := g.boxes[0]
	return root.elements, root.content_h
}

// click records a control activation for the next frame.
fn (mut g Gui) click(id string) {
	g.pending[id] = true
}

// is_field reports whether id was emitted as a text field last frame.
fn (g &Gui) is_field(id string) bool {
	return id in g.fields
}

// set_field_text records a text field's edited contents for the next frame.
fn (mut g Gui) set_field_text(id string, text string) {
	g.field_text[id] = text.clone()
	g.edited[id] = true
}

fn gui_display(label string) string {
	index := label.index('##') or { return label }
	return label[..index]
}

fn (g &Gui) path(label string) string {
	mut result := g.prefix
	for id in g.ids {
		result += '${id}/'
	}
	return result + label
}

// make_id composes a control id from the ID stack. A label repeated within
// one scope gets a stable ordinal suffix so the tree never holds duplicates.
fn (mut g Gui) make_id(label string) string {
	id := g.path(label)
	count := g.used[id]
	g.used[id] = count + 1
	return if count == 0 { id } else { '${id}~${count}' }
}

fn (mut g Gui) push_id_str(value string) {
	g.ids << value
}

fn (mut g Gui) push_id_int(value int) {
	g.ids << value.str()
}

fn (mut g Gui) pop_id() {
	if g.ids.len > 0 {
		g.ids.delete_last()
	}
}

fn (g &Gui) is_disabled() bool {
	return true in g.disabled
}

fn (mut g Gui) begin_disabled(disabled bool) {
	g.disabled << disabled
}

fn (mut g Gui) end_disabled() {
	if g.disabled.len > 0 {
		g.disabled.delete_last()
	}
}

fn (mut g Gui) was_clicked(id string) bool {
	return !g.is_disabled() && id in g.clicked
}

// ensure_cell opens a table column when content arrives in a table row that
// has no current column, as ImGui does for the first column.
fn (mut g Gui) ensure_cell() {
	if g.tables.len > 0 && g.boxes.len == g.tables.last().depth {
		g.table_next_column()
	}
}

fn (mut g Gui) top_index() int {
	g.ensure_cell()
	return g.boxes.len - 1
}

fn (mut g Gui) avail() f64 {
	index := g.top_index()
	return g.boxes[index].avail()
}

// place reserves width x height at the cursor of the current container.
fn (mut g Gui) place(width f64, height f64) ui.Rect {
	index := g.top_index()
	return g.boxes[index].place(width, height)
}

fn (mut g Gui) push(el ui.Element) {
	index := g.boxes.len - 1
	g.boxes[index].push(el)
}

fn (mut g Gui) item_width(fallback f64) f64 {
	if g.next_width > 0 {
		width := g.next_width
		g.next_width = 0
		return width
	}
	if g.item_widths.len > 0 {
		return g.item_widths.last()
	}
	return fallback
}

fn gui_measure(text string) f64 {
	return ui.measure_text_width(text, gui_text_style)
}

fn (mut g Gui) set_next_item_width_for_text(text string) {
	g.next_width = gui_measure(text) + 2 * gui_spacing_x
}

fn (mut g Gui) push_item_width_for_text(text string) {
	g.item_widths << gui_measure(text) + 2 * gui_spacing_x
}

fn (mut g Gui) pop_item_width() {
	if g.item_widths.len > 0 {
		g.item_widths.delete_last()
	}
}

// align_text_to_frame_padding is a no-op: text and framed controls share one
// row height, so they are already aligned.
fn (mut g Gui) align_text_to_frame_padding() {}

fn (mut g Gui) same_line() {
	index := g.top_index()
	g.boxes[index].same = true
}

fn (mut g Gui) new_line() {
	index := g.top_index()
	if g.boxes[index].same {
		g.boxes[index].same = false
	} else {
		g.boxes[index].cursor_y += gui_row_h + gui_spacing_y
		g.boxes[index].content_h = math.max(g.boxes[index].content_h, g.boxes[index].cursor_y)
	}
}

fn (mut g Gui) indent() {
	index := g.top_index()
	g.boxes[index].indent += gui_indent_w
}

fn (mut g Gui) unindent() {
	index := g.top_index()
	g.boxes[index].indent = math.max(0.0, g.boxes[index].indent - gui_indent_w)
}

fn (mut g Gui) styled_text(value string, style ui.TextStyle) {
	lines := value.split('\n')
	mut width := 0.0
	for line in lines {
		width = math.max(width, ui.measure_text_width(line, style))
	}
	if lines.len <= 1 {
		r := g.place(math.max(width, 1), gui_row_h)
		g.push(ui.label('', value, r, style))
		return
	}
	height := f64(lines.len) * gui_text_line_h + 4
	r := g.place(math.max(width, 1), height)
	g.push(ui.label('', value, r, ui.TextStyle{
		...style
		lines:  0
		valign: .top
	}))
}

fn (mut g Gui) text(value string) {
	g.styled_text(value, gui_text_style)
}

fn (mut g Gui) text_disabled(value string) {
	g.styled_text(value, gui_disabled_style)
}

fn (mut g Gui) text_colored(color Color, value string) {
	g.styled_text(value, ui.TextStyle{
		...gui_text_style
		color: color.rgb()
	})
}

fn (mut g Gui) text_wrapped(value string) {
	width := g.avail()
	style := ui.TextStyle{
		...gui_text_style
		lines:  0
		valign: .top
	}
	lines := ui.wrap_text_to_width(value, gui_text_style, width).len
	r := g.place(width, f64(math.max(lines, 1)) * gui_text_line_h + 4)
	g.push(ui.label('', value, r, style))
}

// readonly_text shows a value that ImGui drew as a read-only input field.
fn (mut g Gui) readonly_text(label string, value string) {
	_ = label
	g.text(value)
}

// item_tooltip attaches hover help to the most recently emitted item. It
// replaces ImGui's `if item_hovered() { tooltip(...) }`, since the ui runtime
// shows tooltips itself.
fn (mut g Gui) item_tooltip(value string) {
	index := g.boxes.len - 1
	last := g.boxes[index].last
	if last < 0 || last >= g.boxes[index].elements.len {
		return
	}
	g.boxes[index].elements[last] = ui.with_tooltip(g.boxes[index].elements[last], value)
}

fn (mut g Gui) help_marker(value string) {
	g.text_disabled('(?)')
	g.item_tooltip(value)
}

fn (mut g Gui) separator() {
	width := g.avail()
	r := g.place(width, 5)
	g.push(ui.view('', ui.rect(r.x, r.y + 2, r.width, 1), ui.BoxStyle{ bg: gui_border }, []))
}

fn (mut g Gui) separator_text(label string) {
	width := g.avail()
	r := g.place(width, gui_row_h + 4)
	style := ui.TextStyle{
		...gui_text_style
		bold: true
	}
	text_w := ui.measure_text_width(label, style)
	line_x := text_w + gui_spacing_x
	mut children := [ui.label('', label, ui.rect(0, 2, text_w, gui_row_h), style)]
	if line_x < r.width {
		children << ui.view('', ui.rect(line_x, 2 + gui_row_h / 2, r.width - line_x, 1),
			ui.BoxStyle{ bg: gui_border }, [])
	}
	g.push(ui.view('', r, gui_transparent_box, children))
}

fn (mut g Gui) framed_button(label string, small bool) bool {
	id := g.make_id(label)
	display := gui_display(label)
	pad := if small { 4.0 } else { 10.0 }
	width := gui_measure(display) + 2 * pad
	r := g.place(width, gui_row_h)
	if g.is_disabled() {
		g.push(ui.view('', r, gui_control_box, [
			ui.label('', display, ui.rect(0, 0, r.width, r.height), ui.TextStyle{
				...gui_disabled_style
				align: .center
			}),
		]))
		return false
	}
	g.push(ui.button(id, display, r, gui_control_box, gui_text_style))
	return g.was_clicked(id)
}

fn (mut g Gui) button(label string) bool {
	return g.framed_button(label, false)
}

fn (mut g Gui) small_button(label string) bool {
	return g.framed_button(label, true)
}

// checkbox returns whether the box was toggled and its new value.
fn (mut g Gui) checkbox(label string, value bool) (bool, bool) {
	id := g.make_id(label)
	display := gui_display(label)
	mut width := 20.0
	if display.len > 0 {
		width += gui_measure(display) + 4
	}
	r := g.place(width, gui_row_h)
	disabled := g.is_disabled()
	style := if disabled { gui_disabled_style } else { gui_text_style }
	g.push(ui.checkbox(if disabled { '' } else { id }, display, value, r, style))
	if g.was_clicked(id) {
		return true, !value
	}
	return false, value
}

fn (mut g Gui) set_next_item_open(open bool) {
	g.next_open = open
}

fn (mut g Gui) header_state(id string, default_open bool) bool {
	mut open := g.open[id] or { default_open }
	if forced := g.next_open {
		open = forced
		g.next_open = none
	}
	if g.was_clicked(id) {
		open = !open
	}
	g.open[id] = open
	return open
}

fn gui_arrow(open bool) string {
	return if open { '▾ ' } else { '▸ ' }
}

fn (mut g Gui) collapsing_header_open(label string, default_open bool) bool {
	id := g.make_id(label)
	open := g.header_state(id, default_open)
	width := g.avail()
	r := g.place(width, gui_row_h + 2)
	g.push(ui.button(id, gui_arrow(open) + gui_display(label), r, ui.BoxStyle{
		bg:     gui_header_bg
		radius: 3
	}, ui.TextStyle{
		...gui_left_style
		bold: true
	}))
	return open
}

fn (mut g Gui) collapsing_header(label string) bool {
	return g.collapsing_header_open(label, false)
}

fn (mut g Gui) collapsing_header_default_open(label string) bool {
	return g.collapsing_header_open(label, true)
}

// tree_node draws an expandable row. When it returns true the caller must
// call tree_pop, which closes the indent and ID scope it opened.
fn (mut g Gui) tree_node(label string) bool {
	id := g.make_id(label)
	open := g.header_state(id, false)
	text := gui_arrow(open) + gui_display(label)
	r := g.place(gui_measure(text) + 8, gui_row_h)
	g.push(ui.button(id, text, r, gui_transparent_box, gui_left_style))
	if open {
		g.indent()
		g.push_id_str(label)
	}
	return open
}

fn (mut g Gui) tree_node_flags(label string, flags int) bool {
	_ = flags
	return g.tree_node(label)
}

fn (mut g Gui) tree_pop() {
	g.pop_id()
	g.unindent()
}

// selectable is a full-width row button, or an inline option inside an open
// combo. It returns true on the frame after it was clicked.
fn (mut g Gui) selectable(label string, selected bool) bool {
	id := g.make_id(label)
	display := gui_display(label)
	in_combo := g.combos.len > 0
	if in_combo {
		g.same_line()
	}
	width := if in_combo { gui_measure(display) + 12 } else { g.avail() }
	r := g.place(width, gui_row_h)
	box := if selected {
		ui.BoxStyle{
			bg:     gui_selected_bg
			radius: 3
		}
	} else if in_combo {
		gui_control_box
	} else {
		gui_transparent_box
	}
	disabled := g.is_disabled()
	style := if disabled { gui_disabled_style } else { gui_left_style }
	g.push(ui.button(if disabled { '' } else { id }, display, r, box, style))
	clicked := g.was_clicked(id)
	if clicked && in_combo {
		g.open[g.combos.last()] = false
	}
	return clicked
}

// selectable_bool toggles selected when clicked, like ImGui's bool* form.
fn (mut g Gui) selectable_bool(label string, selected bool) (bool, bool) {
	if g.selectable(label, selected) {
		return true, !selected
	}
	return false, selected
}

fn (mut g Gui) set_item_default_focus() {}

// begin_combo draws the combo's preview button. While open, its options are
// laid out inline after it; picking one closes the combo.
fn (mut g Gui) begin_combo(label string, preview string) bool {
	id := g.make_id(label)
	mut open := g.open[id] or { false }
	if g.was_clicked(id) {
		open = !open
	}
	if g.is_disabled() {
		open = false
	}
	g.open[id] = open
	text := preview + ' ▾'
	width := math.max(g.item_width(0), gui_measure(text) + 16)
	r := g.place(width, gui_row_h)
	if g.is_disabled() {
		g.push(ui.view('', r, gui_control_box, [
			ui.label('', text, ui.rect(0, 0, r.width, r.height), gui_disabled_style),
		]))
	} else {
		g.push(ui.button(id, text, r, gui_control_box, gui_text_style))
	}
	if open {
		g.combos << id
	}
	return open
}

fn (mut g Gui) end_combo() {
	if g.combos.len > 0 {
		g.combos.delete_last()
	}
}

fn gui_parse_uint(text string) ?u64 {
	value := text.trim_space()
	if value.len == 0 || value.len > 19 {
		return none
	}
	for c in value {
		if !c.is_digit() {
			return none
		}
	}
	return value.u64()
}

// input_text is a single-line text field. It returns whether its text was
// edited since the last frame and the current text.
fn (mut g Gui) input_text(label string, value string) (bool, string) {
	id := g.make_id(label)
	g.next_fields[id] = true
	mut current := value
	mut changed := false
	if id in g.edited_now {
		current = g.field_text[id] or { value }
		changed = current != value
	}
	g.emit_field(id, current, g.item_width(g.avail()))
	return changed, current
}

fn (mut g Gui) input_uint(label string, value u64, maximum u64) (bool, u64) {
	id := g.make_id(label)
	g.next_fields[id] = true
	mut result := value
	raw := g.field_text[id] or { '' }
	has_raw := id in g.field_text
	if id in g.edited_now {
		if parsed := gui_parse_uint(raw) {
			result = math.min(parsed, maximum)
		}
	}
	// Keep the user's text while it still means the shown value (or is not a
	// number yet), so an edit in progress is not overwritten.
	mut shown := result.str()
	if has_raw {
		if parsed := gui_parse_uint(raw) {
			if math.min(parsed, maximum) == result {
				shown = raw
			}
		} else {
			shown = raw
		}
	}
	g.emit_field(id, shown, g.item_width(gui_default_item_w))
	return result != value, result
}

fn (mut g Gui) emit_field(id string, text string, width f64) {
	r := g.place(width, gui_row_h)
	if g.is_disabled() {
		g.push(ui.view('', r, gui_control_box, [
			ui.label('', text, ui.rect(4, 0, math.max(1, r.width - 8), r.height), ui.TextStyle{
				...gui_disabled_style
				align: .left
			}),
		]))
		return
	}
	g.push(ui.text_field_with_change(id, '', text, r, gui_control_box, gui_left_style,
		ui.keyboard_default))
}

fn (mut g Gui) input_u16(label string, value u16) (bool, u16) {
	changed, result := g.input_uint(label, u64(value), 0xffff)
	return changed, u16(result)
}

fn (mut g Gui) input_u32(label string, value u32) (bool, u32) {
	changed, result := g.input_uint(label, u64(value), 0xffffffff)
	return changed, u32(result)
}

fn gui_hex(color Color) string {
	return '#${color_channel(color.r):02X}${color_channel(color.g):02X}${color_channel(color.b):02X}'
}

fn (mut g Gui) swatch(color Color) {
	r := g.place(gui_row_h - 2, gui_row_h - 2)
	g.push(ui.with_tooltip(ui.view('', r, ui.BoxStyle{
		bg:            color.rgb()
		opacity:       f64(color.a)
		radius:        2
		border_color:  gui_border
		border_left:   1
		border_top:    1
		border_right:  1
		border_bottom: 1
	}, []), gui_hex(color)))
}

// color_edit3 shows a read-only swatch followed by the hex value, or the
// swatch alone with color_edit_flags_no_inputs. Editing is not supported.
fn (mut g Gui) color_edit3(label string, color Color, flags int) bool {
	_ = label
	g.swatch(color)
	if flags & color_edit_flags_no_inputs == 0 {
		g.same_line()
		g.text(gui_hex(color))
	}
	return false
}

fn (mut g Gui) color_button(label string, color Color) bool {
	_ = label
	g.swatch(color)
	return false
}

// Tables. Each cell is laid out in its own container; end_table sizes the
// columns (fixed columns fit their widest cell, stretch columns share the
// remaining width) and positions the rows. Cell content is built with the
// widths the table had on the previous frame.

fn (mut g Gui) begin_table(id string, columns int, flags int) bool {
	g.ensure_cell()
	avail := g.boxes.last().avail()
	key := g.make_id(id)
	count := math.max(columns, 1)
	widths := g.column_widths[key] or { []f64{len: count, init: avail / f64(count)} }
	g.tables << GuiTable{
		key:     key
		columns: count
		flags:   flags
		depth:   g.boxes.len
		avail:   avail
		widths:  widths
	}
	return true
}

fn (mut g Gui) table_setup_column(label string, flags int, width f64) {
	if g.tables.len == 0 {
		return
	}
	index := g.tables.len - 1
	g.tables[index].setup << GuiColumn{
		label: label
		flags: flags
		width: width
	}
}

fn (mut g Gui) table_setup_scroll_freeze(columns int, rows int) {
	_ = columns
	_ = rows
}

fn (mut g Gui) table_headers_row() {
	if g.tables.len == 0 {
		return
	}
	index := g.tables.len - 1
	g.table_next_row()
	g.tables[index].row.header = true
	setup := g.tables[index].setup.clone()
	for column, info in setup {
		g.table_set_column(column)
		g.styled_text(gui_display(info.label), ui.TextStyle{
			...gui_text_style
			bold: true
		})
	}
}

// screens_table_headers is a header row whose last column holds help_marker.
fn (mut g Gui) screens_table_headers(help string) {
	if g.tables.len == 0 {
		return
	}
	g.table_headers_row()
	index := g.tables.len - 1
	last := g.tables[index].columns - 1
	g.table_set_column(last)
	g.same_line()
	g.help_marker(help)
}

fn (mut g Gui) close_cell() {
	index := g.tables.len - 1
	if index < 0 {
		return
	}
	col := g.tables[index].col
	if col >= 0 && g.boxes.len == g.tables[index].depth + 1 {
		g.tables[index].row.cells[col] = g.boxes.pop()
	}
}

fn (mut g Gui) finish_row() {
	index := g.tables.len - 1
	g.close_cell()
	if g.tables[index].row_open {
		g.tables[index].rows << g.tables[index].row
		g.tables[index].row_open = false
	}
}

fn (mut g Gui) table_next_row() {
	if g.tables.len == 0 {
		return
	}
	index := g.tables.len - 1
	g.finish_row()
	t := g.tables[index]
	mut cells := []GuiBox{cap: t.columns}
	for column in 0 .. t.columns {
		cells << GuiBox{
			width: t.cell_width(column)
		}
	}
	g.tables[index].row = GuiRow{
		cells: cells
	}
	g.tables[index].row_open = true
	g.tables[index].col = -1
}

fn (mut g Gui) table_set_column(column int) {
	if g.tables.len == 0 {
		return
	}
	index := g.tables.len - 1
	if !g.tables[index].row_open {
		g.table_next_row()
	}
	g.close_cell()
	col := math.min(math.max(column, 0), g.tables[index].columns - 1)
	g.tables[index].col = col
	g.boxes << g.tables[index].row.cells[col]
}

fn (mut g Gui) table_next_column() bool {
	if g.tables.len == 0 {
		return false
	}
	index := g.tables.len - 1
	if !g.tables[index].row_open {
		g.table_next_row()
	}
	mut col := g.tables[index].col + 1
	if col >= g.tables[index].columns {
		g.table_next_row()
		col = 0
	}
	g.table_set_column(col)
	return true
}

// table_set_bg_color colors the current row. color is ImGui's ABGR ImU32.
fn (mut g Gui) table_set_bg_color(target int, color u32) {
	if g.tables.len == 0 || target == 3 {
		return
	}
	index := g.tables.len - 1
	g.tables[index].row.bg = ((color & 0xff) << 16) | (color & 0xff00) | ((color >> 16) & 0xff)
	g.tables[index].row.alpha = f64((color >> 24) & 0xff) / 255.0
	g.tables[index].row.has_bg = true
}

fn (mut g Gui) end_table() {
	if g.tables.len == 0 {
		return
	}
	g.finish_row()
	t := g.tables.pop()
	widths, natural_w := t.layout()
	g.column_widths[t.key] = widths
	mut total_w := 0.0
	for width in widths {
		total_w += width
	}
	mut children := []ui.Element{}
	mut y := 0.0
	for row_index, row in t.rows {
		mut content_h := gui_row_h
		for cell in row.cells {
			content_h = math.max(content_h, cell.content_h)
		}
		row_h := content_h + 2 * gui_cell_pad_y
		if row.has_bg {
			children << ui.view('', ui.rect(0, y, total_w, row_h), ui.BoxStyle{
				bg:      row.bg
				opacity: row.alpha
			}, [])
		} else if !row.header && t.flags & table_flag_row_bg != 0 && row_index % 2 == 1 {
			children << ui.view('', ui.rect(0, y, total_w, row_h), ui.BoxStyle{ bg: gui_stripe_bg },
				[])
		}
		mut x := 0.0
		for column, cell in row.cells {
			if cell.elements.len > 0 {
				children << ui.view('', ui.rect(x + gui_cell_pad_x, y + gui_cell_pad_y,
					math.max(1, widths[column] - 2 * gui_cell_pad_x), content_h), gui_transparent_box,
					cell.elements)
			}
			x += widths[column]
		}
		y += row_h
		if row.header {
			children << ui.view('', ui.rect(0, y - 1, total_w, 1), ui.BoxStyle{ bg: gui_border },
				[])
		}
	}
	index := g.boxes.len - 1
	r := g.boxes[index].place(math.min(natural_w, total_w), y)
	g.boxes[index].push(ui.view('', ui.rect(r.x, r.y, total_w, y), gui_transparent_box,
		children))
}

// layout returns the column widths and the table's natural width (its
// widest content, before stretch columns take up the remaining space).
fn (t &GuiTable) layout() ([]f64, f64) {
	mut natural := []f64{len: t.columns}
	for row in t.rows {
		for column, cell in row.cells {
			natural[column] = math.max(natural[column], cell.content_w + 2 * gui_cell_pad_x)
		}
	}
	mut widths := []f64{len: t.columns}
	mut fixed_w := 0.0
	mut stretch_count := 0
	for column in 0 .. t.columns {
		if t.stretches(column) {
			stretch_count++
			continue
		}
		mut width := natural[column]
		if column < t.setup.len && t.setup[column].width > 0 {
			width = math.max(width, t.setup[column].width + 2 * gui_cell_pad_x)
		}
		widths[column] = width
		fixed_w += width
	}
	mut natural_w := fixed_w
	if stretch_count > 0 {
		share := math.max(40.0, (t.avail - fixed_w) / f64(stretch_count))
		for column in 0 .. t.columns {
			if t.stretches(column) {
				widths[column] = share
				natural_w += math.min(natural[column], share)
			}
		}
	}
	return widths, natural_w
}

// Child regions: scrollable boxes, list boxes and inline popups.

fn (mut g Gui) begin_child_box(label string, max_h f64, bg u32, popup bool) {
	g.ensure_cell()
	avail := g.boxes.last().avail()
	id := g.make_id(label)
	inset := if popup { 16.0 } else { gui_child_scrollbar_w }
	g.push_id_str(label)
	g.children << GuiChild{
		id:    id
		avail: avail
		max_h: max_h
		bg:    bg
		popup: popup
	}
	g.boxes << GuiBox{
		width: math.max(1, avail - inset)
	}
}

fn (mut g Gui) end_child() {
	if g.children.len == 0 {
		return
	}
	// Close tables opened inside the child before its box is popped.
	for g.tables.len > 0 && g.tables.last().depth >= g.boxes.len {
		g.end_table()
	}
	child := g.children.pop()
	g.pop_id()
	box := g.boxes.pop()
	index := g.boxes.len - 1
	if child.popup {
		r := g.boxes[index].place(child.avail, box.content_h + 16)
		g.boxes[index].push(ui.view('', r, ui.BoxStyle{
			bg:            child.bg
			radius:        4
			border_color:  gui_border
			border_left:   1
			border_top:    1
			border_right:  1
			border_bottom: 1
		}, [
			ui.view('', ui.rect(8, 8, math.max(1, r.width - 16), box.content_h), gui_transparent_box,
				box.elements),
		]))
		return
	}
	height := math.max(gui_row_h, math.min(box.content_h + 4, child.max_h))
	r := g.boxes[index].place(child.avail, height)
	g.boxes[index].push(ui.scroll(child.id, r, child.bg, box.elements))
}

fn (mut g Gui) begin_rows_child(label string, visible_rows u32) bool {
	rows := f64(visible_rows) + 1
	g.begin_child_box(label, rows * (gui_row_h + 2 * gui_cell_pad_y) + 4, gui_child_bg,
		false)
	return true
}

fn (mut g Gui) begin_list_box(label string) bool {
	g.begin_child_box(label, 7 * (gui_row_h + gui_spacing_y), gui_child_bg, false)
	return true
}

fn (mut g Gui) begin_bindings_list(label string, count uint) bool {
	rows := if count < 5 { f64(count) } else { 5.0 }
	g.begin_child_box(label, rows * (gui_row_h + gui_spacing_y) + 4, gui_child_bg, false)
	return true
}

fn (mut g Gui) end_list_box() {
	g.end_child()
}

fn (g &Gui) popup_key(name string) string {
	return g.path('popup:${name}')
}

fn (mut g Gui) open_popup(name string) {
	g.open[g.popup_key(name)] = true
}

// begin_popup_modal draws an open popup inline, as a bordered panel at the
// cursor. ImGui's modal blocking of other input is not reproduced.
fn (mut g Gui) begin_popup_modal(name string) bool {
	key := g.popup_key(name)
	if !(g.open[key] or { false }) {
		return false
	}
	g.popups << key
	g.begin_child_box(name, 0, gui_child_bg, true)
	return true
}

fn (mut g Gui) end_popup() {
	if g.popups.len > 0 {
		g.popups.delete_last()
	}
	g.end_child()
}

fn (mut g Gui) close_current_popup() {
	if g.popups.len > 0 {
		g.open[g.popups.last()] = false
	}
}
