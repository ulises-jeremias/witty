module inspector

import terminal

pub struct ScreenInfo {
mut:
	cell_chooser CellChooser
}

// draw renders one screen's former Info, Cell and PageList windows as
// collapsing headers in the Terminal panel.
pub fn (mut self ScreenInfo) draw(mut context Gui, open bool, mut screen terminal.Screen, key terminal.ScreenKey, active_key terminal.ScreenKey, modify_other_keys_2 bool, palette [256]terminal.RGB) {
	if !open {
		return
	}
	if key != active_key {
		context.text_colored(Color{ r: 1.0, g: 0.8, b: 0.0 }, '⚠ Viewing inactive screen')
		context.separator()
	}

	if context.collapsing_header_default_open('Info') {
		context.indent()
		if context.collapsing_header_default_open('Cursor') {
			cursor_table(mut context, screen.cursor)
			context.separator()
			cursor_style(mut context, screen.cursor, palette)
		}
		if context.collapsing_header_default_open('Keyboard') {
			draw_screen_keyboard(mut context, screen, modify_other_keys_2)
		}
		if context.collapsing_header_default_open('Semantic Prompt') {
			semantic_prompt_table(mut context, screen.semantic_prompt)
		}
		if context.collapsing_header_default_open('Kitty Graphics') {
			kitty_graphics_table(mut context, screen)
		}
		if context.collapsing_header_default_open('Other Screen State') {
			internal_state_table(mut context, screen)
		}
		context.unindent()
	}

	if context.collapsing_header('Cell') {
		self.cell_chooser.draw(mut context, &screen.pages)
	}

	if context.collapsing_header('PageList') {
		draw_pagelist_inspector(mut context, mut screen.pages)
	}
}

// cursor_table renders the source cursor-specific table.
pub fn cursor_table(mut context Gui, cursor terminal.Cursor) {
	if !context.begin_table('table_cursor', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}
	draw_terminal_label(mut context, 'Position (x, y)', 'The current cursor position in the terminal grid (0-indexed).')
	context.table_set_column(1)
	context.text('(${cursor.x}, ${cursor.y})')

	draw_terminal_label(mut context, 'Hyperlink', 'The active OSC8 hyperlink for newly printed characters.')
	context.table_set_column(1)
	if hyperlink := cursor.hyperlink_state {
		context.text(hyperlink.uri)
	} else {
		context.text_disabled('(none)')
	}

	draw_terminal_label(mut context, 'Pending Wrap', "The 'last column flag' (LCF). If set, the next character will force a soft-wrap to the next line.")
	context.table_set_column(1)
	context.checkbox('##pending_wrap', cursor.pending_wrap)

	draw_terminal_label(mut context, 'Protected', 'If enabled, new characters will have the protected attribute set, preventing erasure by certain sequences.')
	context.table_set_column(1)
	context.checkbox('##protected', cursor.is_protected)
}

fn draw_screen_keyboard(mut context Gui, screen &terminal.Screen, modify_other_keys_2 bool) {
	if !context.begin_table('table_keyboard', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}
	kitty_flags := screen.kitty_keyboard.current().int()
	draw_screen_row(mut context, 'Mode', if kitty_flags != 0 { 'kitty' } else { 'legacy' })
	if kitty_flags != 0 {
		for flag in [
			KittyFlagInfo{ name: 'disambiguate_escape_codes', mask: 1 },
			KittyFlagInfo{ name: 'report_event_types', mask: 2 },
			KittyFlagInfo{ name: 'report_alternate_keys', mask: 4 },
			KittyFlagInfo{ name: 'report_all_keys_as_escape_codes', mask: 8 },
			KittyFlagInfo{ name: 'report_associated_text', mask: 16 },
		] {
			draw_screen_row(mut context, flag.name, (kitty_flags & flag.mask != 0).str())
		}
	} else {
		draw_screen_row(mut context, 'Xterm modify keys', modify_other_keys_2.str())
	}
}

struct KittyFlagInfo {
	name string
	mask u32
}

// semantic_prompt_table renders the source semantic-prompt table.
pub fn semantic_prompt_table(mut context Gui, prompt terminal.SemanticPrompt) {
	if !context.begin_table('##semantic_prompt', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}
	draw_terminal_label(mut context, 'Seen', 'Whether any semantic prompt markers (OSC 133) have been seen in this screen.')
	context.table_set_column(1)
	context.checkbox('##seen', prompt.seen)

	draw_terminal_label(mut context, 'Click Handling', "How click events are handled in prompts. Set via 'cl' or 'click_events' options in OSC 133.")
	context.table_set_column(1)
	match prompt.click {
		terminal.SemanticClickNone { context.text_disabled('(none)') }
		terminal.SemanticClickEvents { context.text('click_events') }
		terminal.SemanticClickCl {
			context.text(match prompt.click.cl {
				.line { 'cl=line' }
				.multiple { 'cl=multiple' }
				.conservative_vertical { 'cl=conservative_vertical' }
				.smart_vertical { 'cl=smart_vertical' }
			})
		}
	}
}

// kitty_graphics_table renders the source Kitty graphics storage table.
pub fn kitty_graphics_table(mut context Gui, screen &terminal.Screen) {
	storage := &screen.kitty_images
	if !storage.enabled() {
		context.text_disabled('(Kitty graphics are disabled)')
		return
	}
	if !context.begin_table('##kitty_graphics', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}
	draw_screen_row(mut context, 'Memory Usage', '${storage.total_bytes} bytes (${to_kibi_bytes(storage.total_bytes)} KiB)')
	draw_screen_row(mut context, 'Memory Limit', '${storage.total_limit} bytes (${to_kibi_bytes(storage.total_limit)} KiB)')
	draw_screen_row(mut context, 'Image Count', storage.images.len.str())
	draw_screen_row(mut context, 'Placement Count', storage.placements.len.str())
	draw_screen_row(mut context, 'Image Loading', (storage.loading != none).str())
}

// internal_state_table renders the source screen-memory state table.
pub fn internal_state_table(mut context Gui, screen &terminal.Screen) {
	if !context.begin_table('##terminal_state', 2, 0) {
		return
	}
	defer {
		context.end_table()
	}
	page_bytes := screen.pages.page_size
	max_bytes := screen.pages.max_size()
	draw_screen_row(mut context, 'Memory Usage', '${page_bytes} bytes (${to_kibi_bytes(page_bytes)} KiB)')
	draw_screen_row(mut context, 'Memory Limit', '${max_bytes} bytes (${to_kibi_bytes(max_bytes)} KiB)')
	draw_screen_row(mut context, 'Viewport Location', screen.pages.viewport.str())
}

// table renders the source shared style table. The explicit context and
// resolve flag replace Zig's process-global ImGui context and optional palette.
pub fn table(mut context Gui, style terminal.CellStyle, palette [256]terminal.RGB, resolve_palette bool) {
	if !context.begin_table('style', 2, 0) {
		return
	}
	draw_terminal_label(mut context, 'Foreground', 'The foreground (text) color')
	context.table_set_column(1)
	color(mut context, 'fg', style.fg_color, palette, resolve_palette)
	draw_terminal_label(mut context, 'Background', 'The background (cell) color')
	context.table_set_column(1)
	color(mut context, 'bg', style.bg_color, palette, resolve_palette)
	draw_terminal_label(mut context, 'Underline', 'The underline color, if underlines are enabled.')
	context.table_set_column(1)
	color(mut context, 'underline', style.underline_color, palette, resolve_palette)

	draw_style_flag(mut context, style.flags.bold(), 'bold', 'Text will be rendered with bold weight.')
	draw_style_flag(mut context, style.flags.italic(), 'italic', 'Text will be rendered in italic style.')
	draw_style_flag(mut context, style.flags.faint(), 'faint', 'Text will be rendered with reduced intensity.')
	draw_style_flag(mut context, style.flags.blink(), 'blink', 'Text will blink.')
	draw_style_flag(mut context, style.flags.inverse(), 'inverse', 'Foreground and background colors are swapped.')
	draw_style_flag(mut context, style.flags.invisible(), 'invisible', 'Text will be invisible (hidden).')
	draw_style_flag(mut context, style.flags.strikethrough(), 'strikethrough', 'Text will have a line through it.')
	context.end_table()
	context.text_disabled('(Any styles not shown are not currently set)')
}

// cursor_style renders the cursor's style through the shared style table.
pub fn cursor_style(mut context Gui, cursor terminal.Cursor, palette [256]terminal.RGB) {
	table(mut context, cursor.style, palette, true)
}

fn draw_style_flag(mut context Gui, enabled bool, name string, help string) {
	if !enabled {
		return
	}
	draw_terminal_label(mut context, name, help)
	context.table_set_column(1)
	context.text('true')
}

// color renders one source style color row.
pub fn color(mut context Gui, id string, color terminal.StyleColor, palette [256]terminal.RGB, resolve_palette bool) {
	context.push_id_str(id)
	defer {
		context.pop_id()
	}
	match color {
		terminal.StyleColorNone { context.text('default') }
		terminal.StyleColorPalette {
			idx := (color as terminal.StyleColorPalette).index
			context.text('Palette ${idx}')
			if resolve_palette {
				context.color_edit3('color_fg', gui_color(palette[int(idx)]), color_edit_flags_style)
			}
		}
		terminal.StyleColorRgb {
			context.color_edit3('color_fg', gui_color((color as terminal.StyleColorRgb).rgb), color_edit_flags_style)
		}
	}
}

fn draw_screen_row(mut context Gui, label string, value string) {
	context.table_next_row()
	context.table_set_column(0)
	context.text(label)
	context.table_set_column(1)
	context.text(value)
}
