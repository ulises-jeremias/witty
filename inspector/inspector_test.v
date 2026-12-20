module inspector

import input
import osc
import terminal
import math
import ui

struct DetachableHeaderProbe {
mut:
	calls int
}

fn detachable_header_test_content(probe &DetachableHeaderProbe) {
	unsafe {
		mut value := probe
		value.calls++
	}
}

fn test_to_kibi_bytes_matches_source_integer_conversion() {
	assert to_kibi_bytes(0) == 0
	assert to_kibi_bytes(1023) == 0
	assert to_kibi_bytes(1024) == 1
	assert to_kibi_bytes(uint(1024) * 17 + 999) == 17
}

fn test_key_event_owns_data_and_formats_details() {
	mut source := input.KeyEvent{
		action:    .press
		key:       .unidentified
		mods:      input.Mods.init(true, true, false, false, false, false, input.SideInfo{})
		composing: true
		utf8:      'é'
	}
	mut event := KeyEvent.init(source)
	source.utf8 = 'changed'
	event.binding = [input.ActionCopyToClipboard{}]
	event.pty = [u8(0x1b), `a`, u8(0), u8(0x20), u8(0x7f)]

	assert event.event.utf8 == 'é'
	assert event.label() == 'Press: Shift+Ctrl+é (composing)'
	assert event.utf8_codepoints() == 'U+E9 '
	assert event.pty_text() == 'ESC a0x0 0x20 0x7F '

	event.deinit()
	assert event.event.utf8 == ''
	assert event.binding.len == 0
	assert event.pty.len == 0
}

fn test_inspector_key_stream_is_bounded_and_evicts_oldest() {
	mut value := Inspector.init()!
	defer {
		value.deinit()
	}
	for index in 0 .. 75 {
		assert value.record_key_event(KeyEvent.init(input.KeyEvent{
			key:  .key_a
			utf8: index.str()
		}))
	}
	assert value.key_events.len == max_key_events
	assert value.key_events[0].event.utf8 == '25'
	assert value.key_events[49].event.utf8 == '74'

	value.clear_key_events()
	assert value.key_events.len == 0
}

fn test_renderer_overlay_features_preserve_activation_order() {
	mut value := RendererInfo{}
	value.set_feature(.semantic_prompts, true)
	value.set_feature(.highlight_hyperlinks, true)
	value.set_feature(.semantic_prompts, true)
	assert value.overlay_features() == [.semantic_prompts, .highlight_hyperlinks]

	value.set_feature(.semantic_prompts, false)
	assert value.overlay_features() == [.highlight_hyperlinks]
}

fn test_inspector_public_renderer_info_and_pty_read_entry_points() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	defer {
		term.deinit()
	}
	mut value := Inspector.init()!
	defer {
		value.deinit()
	}

	mut renderer_info := value.renderer_info()
	renderer_info.set_feature(.semantic_prompts, true)
	assert value.renderer.overlay_features() == [.semantic_prompts]

	term.screens.active.cursor.x = 9
	value.record_pty_read(&term, '\x1b[2C'.bytes())!
	assert value.vt_stream.events.len == 1
	assert value.vt_stream.events[0].raw_description == '2 C'
	assert value.vt_stream.events[0].cursor.x == 9
}

fn test_key_stream_colors_match_pinned_ghostty() {
	assert action_color(.press) == u32(0x1a4a6f4a)
	assert action_color(.release) == u32(0x1a6a5a5a)
	assert action_color(.repeat) == u32(0x1a4a5a6f)
	assert hsv_to_rgba(0, 0.5, 0.9, 1) == u32(0xff7272e5)
}

fn test_pagelist_inspector_max_coord_tracks_regions() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 3
		rows: 2
	})!
	defer {
		term.deinit()
	}
	assert max_coord(&term.screens.active.pages, .active) or { panic('active region must exist') } == terminal.Coordinate{
		x: 2
		y: 1
	}
	assert max_coord(&term.screens.active.pages, .history) == none

	// Scroll one row into history.
	term.print_string('a\nb\nc')!
	assert max_coord(&term.screens.active.pages, .active) or { panic('active region must exist') } == terminal.Coordinate{
		x: 2
		y: 1
	}
	assert max_coord(&term.screens.active.pages, .history) or { panic('history region must exist') } == terminal.Coordinate{
		x: 2
		y: 0
	}
}

fn test_vt_event_encodings_match_pinned_ghostty() {
	assert encode_vt_action(terminal.ParserAction(terminal.ParserPrint{ cp: u32(`A`) })) == "'A' (U+41)"
	assert encode_vt_action(terminal.ParserAction(terminal.ParserExecute{ code: 0x07 })) == 'BEL (0x7)'
	assert encode_vt_action(terminal.ParserAction(terminal.ParserExecute{ code: 0x19 })) == '? (0x19)'
	assert encode_vt_action(terminal.ParserAction(terminal.CSIAction{
		intermediates: [u8(`?`)]
		params:        [u16(1), 4]
		final_byte:    u8(`h`)
	})) == '? 1;4 h'
	assert encode_vt_action(terminal.ParserAction(terminal.ESCAction{
		intermediates: [u8(`(`)]
		final_byte:    u8(`B`)
	})) == '( B'
	osc_action := terminal.ParserAction(osc.Command(osc.HyperlinkStart{
		uri: 'https://example.com'
		id:  'link-id'
	}))
	assert encode_vt_action(osc_action) == 'hyperlink_start '
	assert vt_action_metadata(osc_action) == {
		'id':  'link-id'
		'uri': 'https://example.com'
	}
	kitty_sizing := terminal.ParserAction(osc.Command(osc.KittyTextSizing{
		scale:  2
		width:  3
		valign: .bottom
		text:   'hello'
	}))
	assert vt_action_metadata(kitty_sizing) == {
		'scale':       '2'
		'width':       '3'
		'numerator':   '0'
		'denominator': '0'
		'valign':      'bottom'
		'halign':      'left'
		'text':        'hello'
	}
}

fn test_vt_stream_filters_snapshots_and_sequence_gaps() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	defer {
		term.deinit()
	}
	mut stream := VTStream.init()
	defer {
		stream.deinit()
	}

	// Print is excluded by default but still advances the sequence.
	assert stream.vt_raw(terminal.ParserAction(terminal.ParserPrint{ cp: u32(`x`) }), &term)
	assert stream.events.len == 0
	term.screens.active.cursor.x = 7
	term.scrolling_region.top = 3
	assert !stream.vt_raw(terminal.ParserAction(terminal.ParserExecute{ code: 0x07 }), &term)
	assert stream.events.len == 1
	assert stream.events[0].seq == 2
	assert stream.events[0].cursor.x == 7
	assert stream.events[0].scrolling_region.top == 3
	term.screens.active.cursor.x = 12
	term.scrolling_region.top = 4
	assert stream.events[0].cursor.x == 7
	assert stream.events[0].scrolling_region.top == 3

	stream.paused = true
	assert stream.vt_raw(terminal.ParserAction(terminal.ParserExecute{ code: 0x08 }), &term)
	stream.paused = false
	stream.filter_text = 'does-not-match'
	assert stream.vt_raw(terminal.ParserAction(terminal.ParserExecute{ code: 0x09 }), &term)
	stream.filter_text = 'bel'
	assert !stream.vt_raw(terminal.ParserAction(terminal.ParserExecute{ code: 0x07 }), &term)
	assert stream.events.len == 2
	assert stream.events[1].seq == 5
}

fn test_vt_stream_parallel_parser_records_complete_actions() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	defer {
		term.deinit()
	}
	mut stream := VTStream.init()
	defer {
		stream.deinit()
	}

	term.screens.active.cursor.x = 9
	for i, _ in '\x1b[2C'.bytes() {
		stream.record_pty_read(&term, '\x1b[2C'.bytes()[i..i + 1]) or { panic(err) }
	}
	assert stream.events.len == 1
	assert stream.events[0].kind == .csi
	assert stream.events[0].raw_description == '2 C'
	assert stream.events[0].cursor.x == 9
	// The inspector parser only observes; the real terminal parser applies the
	// corresponding semantic action after inspection.
	assert term.screens.active.cursor.x == 9
}

fn test_vt_stream_is_bounded_and_navigation_matches_reverse_table() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 2
		rows: 2
	})!
	defer {
		term.deinit()
	}
	mut stream := VTStream.init()
	defer {
		stream.deinit()
	}
	for _ in 0 .. 101 {
		assert !stream.vt_raw(terminal.ParserAction(terminal.ParserExecute{ code: 0x07 }), &term)
	}
	assert stream.events.len == max_vt_events
	assert stream.events[0].seq == 2
	assert stream.events[99].seq == 101

	stream.navigate(.down)
	assert stream.selected_event_seq or { u32(0) } == u32(101)
	stream.navigate(.down)
	assert stream.selected_event_seq or { u32(0) } == u32(100)
	stream.navigate(.up)
	assert stream.selected_event_seq or { u32(0) } == u32(101)
	stream.reset()
	assert stream.events.len == 0
	assert stream.current_seq == 1
}

fn test_vt_key_action_layout_matches_source() {
	assert sizeof(VTKeyAction) == 1
	assert [VTKeyAction.down, .none_, .up].map(u8(it)) == [u8(0), 1, 2]
}

fn test_imgui_text_filter_semantics() {
	assert imgui_text_filter_pass('', 'anything')
	assert imgui_text_filter_pass('abc,xyz', 'prefix XYZ suffix')
	assert imgui_text_filter_pass('-abc', 'xyz')
	assert !imgui_text_filter_pass('-abc', 'ABC')
	assert !imgui_text_filter_pass('abc', 'xyz')
	assert !imgui_text_filter_pass('file', 'FİLE')
}

fn test_key_diagnostics_stop_at_source_fixed_buffer_capacity() {
	mut event := KeyEvent.init(input.KeyEvent{ utf8: 'a'.repeat(100) })
	event.pty = []u8{len: 300, init: `a`}
	event.binding = []input.Action{len: 40, init: input.ActionCopyToClipboard{}}
	assert event.utf8_table_codepoints().len == 128
	assert event.utf8_table_codepoints() == 'U+61 '.repeat(25) + 'U+6'
	assert event.pty_text() == 'a'.repeat(256)
	assert event.binding_table_text().len == 256
}

fn test_native_filter_retains_imgui_blank_rules_and_input_capacity() {
	assert !imgui_text_filter_pass('\nabc\n', 'abc')
	assert imgui_text_filter_pass('\tabc\t', 'ABC')
	assert !imgui_text_filter_pass('a'.repeat(256) + ',xyz', 'xyz')
	assert imgui_text_filter_pass('abc,-abc', 'abc')
	assert !imgui_text_filter_pass('-abc,abc', 'abc')
}

fn test_reflected_metadata_retains_source_container_type_names() {
	color := terminal.ParserAction(osc.Command(osc.ColorOperationCommand{}))
	metadata := vt_action_metadata(color)
	assert metadata['requests'] == 'segmented_list.SegmentedList(terminal.osc.parsers.color.Request,2)'
	kitty := terminal.ParserAction(osc.Command(osc.KittyColorOSC{}))
	kitty_metadata := vt_action_metadata(kitty)
	assert kitty_metadata['list'] == 'array_list.Aligned(terminal.kitty.color.OSC.Request,null)'
	assert 'allocated' !in kitty_metadata
	progress := terminal.ParserAction(osc.Command(osc.ProgressReport{
		state:    .set
		progress: u8(42)
	}))
	assert vt_action_metadata(progress)['progress'] == '42'
	missing := terminal.ParserAction(osc.Command(osc.ProgressReport{}))
	assert vt_action_metadata(missing)['progress'] == '(unset)'
	bools := terminal.ParserAction(osc.Command(osc.ConEmuXtermEmulation{
		keyboard: false
		output:   true
	}))
	assert vt_action_metadata(bools)['keyboard'] == 'false'
	assert vt_action_metadata(bools)['output'] == 'true'
}

fn test_text_filter_retains_input() {
	mut filter := TextFilter.create('abc')
	assert filter.get() == 'abc'
	filter.set('x'.repeat(300))
	assert filter.get().len == 255
	filter.set('')
	assert filter.pass('anything')
}

fn test_public_key_detail_renders_fields_and_bindings() {
	mut g := Gui{}
	g.begin_frame('detail/', 600)
	mut event := KeyEvent.init(input.KeyEvent{
		key:       .key_a
		utf8:      'é'
		composing: true
		mods:      input.Mods.init(true, true, true, true, false, false, input.SideInfo{})
	})
	event.binding = [input.ActionCopyToClipboard{}]
	event.pty = [u8(0x1b), `a`, u8(0)]
	event.render(mut g)
	// The source public renderer handles a fixed-buffer formatting error.
	event.event.utf8 = 'a'.repeat(1024)
	event.render(mut g)
	elements, height := g.end_frame()
	assert elements.len == 2
	assert height > 0
	texts := collect_texts(elements)
	assert 'Triggered Binding' in texts
	assert 'U+E9 ' in texts
	assert '(error rendering utf-8)' in texts
}

// Builder tests.

fn collect_ids(elements []ui.Element, mut out []string) {
	for el in elements {
		if el.id.len > 0 {
			out << el.id
		}
		collect_ids(el.children, mut out)
	}
}

fn element_ids(elements []ui.Element) []string {
	mut out := []string{}
	collect_ids(elements, mut out)
	return out
}

fn collect_texts_into(elements []ui.Element, mut out []string) {
	for el in elements {
		if el.text.len > 0 {
			out << el.text
		}
		collect_texts_into(el.children, mut out)
	}
}

fn collect_texts(elements []ui.Element) []string {
	mut out := []string{}
	collect_texts_into(elements, mut out)
	return out
}

fn count_elements(elements []ui.Element) int {
	mut count := elements.len
	for el in elements {
		count += count_elements(el.children)
	}
	return count
}

fn find_id(ids []string, suffix string) string {
	for id in ids {
		if id.ends_with(suffix) {
			return id
		}
	}
	return ''
}

fn build_controls(mut g Gui) {
	_ = g.button('Clear')
	g.push_id_int(3)
	_ = g.button('View')
	g.pop_id()
	_ = g.button('View')
	_ = g.button('View')
	_, _ = g.checkbox('Enable##flag', false)
	_ = g.collapsing_header('Misc')
}

fn test_gui_ids_are_stable_unique_and_prefixed() {
	mut g := Gui{}
	g.begin_frame('insp/p/x/', 400)
	build_controls(mut g)
	first, _ := g.end_frame()
	g.begin_frame('insp/p/x/', 400)
	build_controls(mut g)
	second, _ := g.end_frame()
	ids := element_ids(first)
	assert ids == element_ids(second)
	assert ids == ['insp/p/x/Clear', 'insp/p/x/3/View', 'insp/p/x/View', 'insp/p/x/View~1',
		'insp/p/x/Enable##flag', 'insp/p/x/Misc']
	// The visible checkbox title drops the ImGui `##` id suffix.
	assert 'Enable' in collect_texts(first)
	ui.validate_element_tree(ui.view('root', ui.rect(0, 0, 400, 400), ui.BoxStyle{}, first))!
}

fn test_gui_click_presses_button_on_next_frame_only() {
	mut g := Gui{}
	g.begin_frame('a/', 300)
	assert !g.button('Go')
	g.end_frame()
	g.click('a/Go')
	g.begin_frame('a/', 300)
	assert g.button('Go')
	g.end_frame()
	g.begin_frame('a/', 300)
	assert !g.button('Go')
	g.end_frame()

	// Disabled controls ignore clicks and emit no id.
	g.click('a/Go')
	g.begin_frame('a/', 300)
	g.begin_disabled(true)
	assert !g.button('Go')
	g.end_disabled()
	elements, _ := g.end_frame()
	assert element_ids(elements).len == 0
}

fn test_gui_click_toggles_checkbox_and_opens_headers() {
	mut g := Gui{}
	g.begin_frame('a/', 300)
	changed, value := g.checkbox('Overlay', false)
	assert !changed && !value
	assert !g.collapsing_header('Misc')
	assert g.collapsing_header_default_open('Info')
	assert !g.tree_node('Page 0')
	g.end_frame()

	g.click('a/Overlay')
	g.click('a/Misc')
	g.click('a/Info')
	g.click('a/Page 0')
	g.begin_frame('a/', 300)
	changed2, value2 := g.checkbox('Overlay', false)
	assert changed2 && value2
	assert g.collapsing_header('Misc')
	assert !g.collapsing_header_default_open('Info')
	assert g.tree_node('Page 0')
	// An open tree node scopes the ids of its contents.
	_ = g.button('Inner')
	g.tree_pop()
	elements, _ := g.end_frame()
	assert 'a/Page 0/Inner' in element_ids(elements)

	// Open state persists without further clicks.
	g.begin_frame('a/', 300)
	assert g.collapsing_header('Misc')
	assert !g.collapsing_header_default_open('Info')
	g.set_next_item_open(true)
	assert g.collapsing_header('Forced')
	g.end_frame()
}

fn test_gui_combo_and_selectable() {
	mut g := Gui{}
	g.begin_frame('c/', 400)
	assert !g.begin_combo('##region', 'viewport')
	g.end_frame()
	g.click('c/##region')
	g.begin_frame('c/', 400)
	assert g.begin_combo('##region', 'viewport')
	assert !g.selectable('active', false)
	g.end_combo()
	g.end_frame()
	g.click('c/active')
	g.begin_frame('c/', 400)
	assert g.begin_combo('##region', 'viewport')
	assert g.selectable('active', false)
	g.end_combo()
	g.end_frame()
	// Picking an option closes the combo.
	g.begin_frame('c/', 400)
	assert !g.begin_combo('##region', 'active')
	g.end_frame()
}

fn test_gui_text_fields_report_edits() {
	mut g := Gui{}
	g.begin_frame('f/', 400)
	changed, value := g.input_u16('##top', 3)
	assert !changed && value == 3
	g.end_frame()
	assert g.is_field('f/##top')
	assert !g.is_field('f/other')
	g.set_field_text('f/##top', '70000')
	g.begin_frame('f/', 400)
	changed2, value2 := g.input_u16('##top', 3)
	assert changed2 && value2 == 0xffff
	g.end_frame()
	g.set_field_text('f/##top', 'abc')
	g.begin_frame('f/', 400)
	changed3, value3 := g.input_u16('##top', 7)
	assert !changed3 && value3 == 7
	elements, _ := g.end_frame()
	// Unparsable text in progress is shown as typed.
	assert 'abc' in collect_texts(elements)
}

fn test_gui_table_column_widths() {
	mut g := Gui{}
	g.begin_frame('t/', 500)
	assert g.begin_table('info', 2, 0)
	for label in ['a', 'a much longer label'] {
		g.table_next_row()
		g.table_set_column(0)
		g.text(label)
		g.table_set_column(1)
		g.text('value')
	}
	g.end_table()
	assert g.begin_table('fixed', 3, table_flags_row_bg_sizing_fixed_fit)
	g.table_setup_column('Wide', table_column_width_fixed, 120)
	g.table_setup_column('B', 0, 0)
	g.table_setup_column('Rest', table_column_width_stretch, 0)
	g.table_headers_row()
	// table_next_column wraps to a new row after the last column.
	for _ in 0 .. 6 {
		g.table_next_column()
		g.text('x')
	}
	g.end_table()
	elements, height := g.end_frame()
	assert elements.len == 2
	assert height > 0

	info := g.column_widths['t/info']
	label_w := ui.measure_text_width('a much longer label', gui_text_style) + 2 * gui_cell_pad_x
	assert info.len == 2
	assert math.abs(info[0] - label_w) < 0.001
	assert math.abs(info[0] + info[1] - 500) < 0.001

	fixed := g.column_widths['t/fixed']
	assert math.abs(fixed[0] - (120 + 2 * gui_cell_pad_x)) < 0.001
	b_w := math.max(ui.measure_text_width('B', ui.TextStyle{ ...gui_text_style, bold: true }),
		ui.measure_text_width('x', gui_text_style)) + 2 * gui_cell_pad_x
	assert math.abs(fixed[1] - b_w) < 0.001
	assert math.abs(fixed[0] + fixed[1] + fixed[2] - 500) < 0.001

	// Header row plus two wrapped data rows.
	table_view := elements[1]
	assert collect_texts([table_view]).filter(it == 'x').len == 6
	assert table_view.frame.height > 3 * gui_row_h
}

fn test_detachable_header_shows_content_when_open() {
	mut g := Gui{}
	mut state := DetachableHeaderState{
		show_window: true
	}
	mut probe := &DetachableHeaderProbe{}
	g.begin_frame('d/', 300)
	detachable_header(mut g, 'Detached', mut state, probe, detachable_header_test_content)
	g.end_frame()
	assert probe.calls == 0
	g.click('d/Detached')
	g.begin_frame('d/', 300)
	detachable_header(mut g, 'Detached', mut state, probe, detachable_header_test_content)
	g.end_frame()
	assert probe.calls == 1
	assert !state.first_show
}

fn test_inspector_handle_control_rejects_foreign_ids() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 20
		rows: 5
	})!
	defer {
		term.deinit()
	}
	mut value := Inspector.init()!
	defer {
		value.deinit()
	}
	assert !value.handle_control('insp/tab/surface')
	_ = value.view('insp/', ui.rect(0, 0, 600, 400), SurfaceInfo{}, mut term)
	assert !value.handle_control('other/tab/surface')
	assert !value.handle_control('find-query')
	assert value.handle_control('insp/tab/surface')
	assert value.active_tab == .surface
	assert value.handle_control('insp/p/surface/unknown')
}

fn test_inspector_view_builds_every_tab() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	defer {
		term.deinit()
	}
	term.print_string('hello\nworld')!
	mut value := Inspector.init()!
	defer {
		value.deinit()
	}
	mut event := KeyEvent.init(input.KeyEvent{
		action:    .press
		key:       .key_a
		mods:      input.Mods.init(true, false, false, true, false, false, input.SideInfo{})
		utf8:      'A'
		composing: true
	})
	event.binding = [input.ActionCopyToClipboard{}]
	event.pty = [u8(`A`)]
	value.record_key_event(event)
	value.record_pty_read(&term, '\x1b[2C\x07\x1b]8;;https://example.com\x1b\\'.bytes())!
	value.terminal_info.screens[.primary] = ScreenInfo{}
	info := SurfaceInfo{
		screen_width:  800
		screen_height: 600
		grid_columns:  80
		grid_rows:     24
		cell_width:    10
		cell_height:   20
		font_points:   13
		font_pixels:   17.333
	}
	frame := ui.rect(10, 20, 800, 600)
	prefix := 'insp-1/'
	_ = value.view(prefix, frame, info, mut term)
	for tab in inspector_tabs {
		assert value.handle_control('${prefix}tab/${tab}')
		mut root := value.view(prefix, frame, info, mut term)
		// Open every collapsing header and tree node, then build again.
		mut clicked := map[string]bool{}
		for _ in 0 .. 3 {
			for id in element_ids([root]) {
				name := id.all_after_last('/')
				if id !in clicked && name in ['Misc', 'Layout', 'Mouse', 'Color', 'Modes', 'Cell',
					'PageList', 'Page 0', 'Details', 'Filter'] {
					clicked[id] = true
					assert value.handle_control(id)
				}
			}
			root = value.view(prefix, frame, info, mut term)
		}
		assert root.frame == frame
		assert count_elements([root]) > 10
		ids := element_ids([root])
		for id in ids {
			assert id.starts_with(prefix), id
		}
		ui.validate_element_tree(root)!
		texts := collect_texts([root])
		match tab {
			.terminal {
				assert 'Screen: primary' in texts
				assert 'Scroll Region' in texts
				assert 'Viewing rows 0..23 of 24' in texts
			}
			.surface {
				assert '80c x 24r' in texts
			}
			.keyboard {
				assert 'Clear' in texts
				assert 'press' in texts
				assert 'S' in texts && 'M' in texts
			}
			.termio {
				assert '2 C' in texts
				assert 'Changed filter settings will only affect future events.' in texts
			}
			.renderer {
				assert 'Overlay Hyperlinks' in texts
			}
		}
	}
}

fn test_inspector_controls_change_state() {
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	defer {
		term.deinit()
	}
	mut value := Inspector.init()!
	defer {
		value.deinit()
	}
	frame := ui.rect(0, 0, 800, 600)
	prefix := 'i/'

	// Renderer overlay checkbox.
	mut root := value.view(prefix, frame, SurfaceInfo{}, mut term)
	assert value.handle_control('${prefix}tab/renderer')
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	overlay := find_id(element_ids([root]), '/Overlay Hyperlinks')
	assert overlay.len > 0
	assert value.handle_control(overlay)
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	assert value.renderer.overlay_features() == [.highlight_hyperlinks]

	// Scroll region text field.
	assert value.handle_control('${prefix}tab/terminal')
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	assert value.handle_control(find_id(element_ids([root]), '/Layout'))
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	top := find_id(element_ids([root]), '##scroll_top')
	assert top.len > 0
	value.gui.set_field_text(top, '2')
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	assert term.scrolling_region.top == 2

	// Pause button in the Terminal IO tab.
	assert value.handle_control('${prefix}tab/termio')
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	pause := find_id(element_ids([root]), 'Pause##pause_play')
	assert pause.len > 0
	assert value.handle_control(pause)
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	assert value.vt_stream.paused
	// Like ImGui, the label reflects the new state from the following frame.
	root = value.view(prefix, frame, SurfaceInfo{}, mut term)
	assert find_id(element_ids([root]), 'Resume##pause_play').len > 0
}
