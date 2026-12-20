module ui2_runtime

import input
import log
import ui

// Hosted UI2 delivers terminal escape sequences or UTF-8 from the compositor.
fn vinix_key(text string, normalized string) bool {
	mut app := g_app
	if !app.ready { return false }
	if normalized == 'escape' {
		if app.dialog != none || app.palette || app.context_menu != none {
			app.dialog = none
			app.palette = false
			app.context_menu = none
			ui.focus('')
			ui.request_refresh()
			return true
		}
		if mut pane := app.active_pane() {
			if pane.search {
				pane.end_find()
				ui.request_refresh()
				return true
			}
		}
	}
	if app.dialog != none || app.palette || app.context_menu != none || ui.focused_id() == 'find-query'
		|| ui.focused_id().starts_with('insp-') {
		return false
	}
	if event := vinix_key_event(text, normalized) {
		app.dispatch_key(event)
	} else if mut pane := app.active_pane() {
		// Vinix sends function and navigation keys as encoded terminal input.
		pane.surface.text_callback(text) or { log.warn(err.msg()) }
	}
	return true
}

fn vinix_key_event(text string, normalized string) ?input.KeyEvent {
	mut name := normalized
	mut mods := input.Mods{}
	if normalized == text && text.len == 1 && text[0] <= 26 {
		// Older console drivers report Ctrl chords as a single control byte.
		mods.set_ctrl(true)
		name = if text[0] == 0 { ' ' } else { u8(`a` + text[0] - 1).ascii_str() }
	}
	if name == '\x1b[Z' {
		name = 'tab'
		mods.set_shift(true)
	}
	for name.contains('+') && name.len > 1 {
		match name.all_before('+') {
			'ctrl' { mods.set_ctrl(true) }
			'alt' { mods.set_alt(true) }
			'cmd' { mods.set_super(true) }
			'shift' { mods.set_shift(true) }
			else { break }
		}
		name = name.all_after('+')
	}
	mut unshifted := u32(0)
	if name.len == 1 {
		byte := name[0]
		lower := name.to_lower()
		unshifted = u32(lower[0])
		name = match true {
			lower[0] >= `a` && lower[0] <= `z` { 'key_${lower}' }
			byte >= `0` && byte <= `9` { 'digit_${name}' }
			byte == ` ` { 'space' }
			else { '' }
		}
	}
	name = match name {
		'left', 'right', 'up', 'down' { 'arrow_${name}' }
		'forward_delete' { 'delete' }
		'\x1b[2~' { 'insert' }
		'\x1bOP', '\x1b[11~' { 'f1' }
		'\x1bOQ', '\x1b[12~' { 'f2' }
		'\x1bOR', '\x1b[13~' { 'f3' }
		'\x1bOS', '\x1b[14~' { 'f4' }
		'\x1b[15~' { 'f5' }
		'\x1b[17~' { 'f6' }
		'\x1b[18~' { 'f7' }
		'\x1b[19~' { 'f8' }
		'\x1b[20~' { 'f9' }
		'\x1b[21~' { 'f10' }
		'\x1b[23~' { 'f11' }
		'\x1b[24~' { 'f12' }
		else { name }
	}
	key := input.key_from_name(name) or {
		if text.len > 0 && text[0] > 31 && text[0] != 127 {
			return input.KeyEvent{ utf8: text }
		}
		return none
	}
	utf8 := if text.len > 0 && text[0] > 31 && text[0] != 127 { text } else { '' }
	return input.KeyEvent{ key: key, mods: mods, unshifted_codepoint: unshifted, utf8: utf8 }
}

fn vinix_pointer(phase_number int, button_number int, scroll int, x f64, y f64) bool {
	mut app := g_app
	phase := match phase_number {
		0 { PointerPhase.move }
		1 { PointerPhase.down }
		2 { PointerPhase.up }
		3, 4 { PointerPhase.scroll }
		else { return false }
	}
	button := match button_number {
		1 { input.MouseButton.left }
		2 { input.MouseButton.middle }
		3 { input.MouseButton.right }
		4 { input.MouseButton.four }
		else { input.MouseButton.unknown }
	}
	dx := if phase_number == 4 { f64(scroll) } else { 0.0 }
	dy := if phase_number == 3 { f64(scroll) } else { 0.0 }
	return app.pointer_event(phase, button, x, y, dx, dy, input.Mods{})
}
