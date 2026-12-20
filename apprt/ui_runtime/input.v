module ui_runtime

import apprt
import input
import log
import math
import ui

fn (mut app App) dispatch_key(event input.KeyEvent) {
	if app.core.key_event(mut app.runtime, event) { return }
	if current := app.active_pane() {
		mut pane := unsafe { current }
		pane.surface.key_callback(event) or { log.warn(err.msg()) }
	}
}

fn (mut app App) flush_pending_key(text string) {
	if mut pending := app.pending_key {
		app.pending_key = none
		pending.utf8 = text
		app.dispatch_key(pending)
	}
}

fn (app &App) pane_at(x f64, y f64) ?&Pane {
	if app.tabs.len == 0 { return none }
	tab := &app.tabs[app.active_tab]
	mut iterator := tab.tree.iterator()
	for {
		entry := iterator.next() or { break }
		if zoomed := tab.tree.zoomed {
			if entry.handle != zoomed { continue }
		}
		frame := entry.view.frame
		if x >= frame.x && y >= frame.y && x < frame.x + frame.width && y < frame.y + frame.height {
			return entry.view
		}
	}
	return none
}

enum PointerPhase {
	move
	down
	up
	scroll
}

fn (mut app App) pointer_event(phase PointerPhase, button input.MouseButton, x f64, y f64, dx f64, dy f64, mods input.Mods) bool {
	if app.dialog != none || app.palette || app.context_menu != none || app.over_find(x, y) { return false }
	mut pane := if app.mouse_buttons != 0 {
		app.pane_by_id(app.mouse_pane) or { return false }
	} else {
		app.pane_at(x, y) or { return false }
	}
	if phase == .down {
		ui.focus('')
		app.focus_pane_id(pane.id)
		if button == .right && !pane.surface.mouse_captured() {
			bounds := ui.bounds()
			app.context_menu = ui.rect(math.max(0, math.min(x, bounds.width - 180)),
				math.max(0, math.min(y, bounds.height - 160)), 180, 160)
			ui.request_refresh()
			return true
		}
		app.mouse_pane = pane.id
		app.mouse_buttons |= u32(1) << int(button)
	}
	scale := pane.host.content_scale.x
	pos := apprt.CursorPos{ x: f32(x - pane.frame.x) * scale, y: f32(y - pane.frame.y) * scale }
	pane.host.cursor_pos = pos
	pane.surface.cursor_pos_callback(pos, mods) or { log.warn(err.msg()) }
	if phase == .move { update_mouse_cursor(pane.cursor) }
	if phase in [.down, .up] {
		state := if phase == .down { input.MouseButtonState.press } else { .release }
		pane.surface.mouse_button_callback(state, button, mods) or { log.warn(err.msg()) }
		if phase == .up { app.mouse_buttons &= ~(u32(1) << int(button)) }
	} else if phase == .scroll {
		pane.surface.scroll_callback(dx, dy, input.ScrollMods{}) or {
			log.warn(err.msg())
		}
	}
	return true
}
