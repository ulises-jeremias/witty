module ui_runtime

import apprt
import input
import log
import math
import terminal
import ui

fn (mut app App) dispatch_key(event input.KeyEvent) {
	if app.core.key_event(mut app.runtime, event) { return }
	if current := app.active_pane() {
		mut pane := unsafe { current }
		pane.surface.key_callback(event) or { log.warn(err.msg()) }
	}
}

pub fn (mut app App) flush_pending_key(text string) {
	if mut pending := app.pending_key {
		app.pending_key = none
		pending.utf8 = text
		app.dispatch_key(pending)
	}
}

pub fn (mut app App) update_preedit(text ?string) {
	if current := app.active_pane() {
		mut pane := unsafe { current }
		if text == none && !pane.has_preedit {
			return
		}
		pane.has_preedit = text != none
		pane.surface.preedit_callback(text) or { log.warn(err.msg()) }
	}
}

pub fn scroll_mods_from_deltas(dx f64, dy f64) input.ScrollMods {
	has_fractional := (dx != 0 && math.trunc(dx) != dx) || (dy != 0 && math.trunc(dy) != dy)
	return input.ScrollMods.init(has_fractional, .none_)
}

pub fn scale_scroll_deltas(dx f64, dy f64, scroll_mods input.ScrollMods) (f64, f64) {
	if scroll_mods.precision() {
		// Sokol normalizes precision trackpad/Wayland deltas by ~0.1x; scale back
		// toward pixels for Surface.scroll_callback's precision pixel accumulator.
		return dx * 10.0, dy * 10.0
	}
	return dx, dy
}

fn (mut app App) apply_scrollbar_drag(mut pane Pane, y f64) {
	row := scrollbar_row_for_y(pane, y - app.scrollbar_drag_offset)
	pane.surface.perform_binding_action(input.ActionScrollToRow{ value: row }) or {
		log.warn(err.msg())
		return
	}
	if pane.scrollbar.total > pane.scrollbar.len {
		max_offset := pane.scrollbar.total - pane.scrollbar.len
		clamped := if row < 0 {
			uint(0)
		} else if uint(row) > max_offset {
			max_offset
		} else {
			uint(row)
		}
		pane.scrollbar = terminal.Scrollbar{
			total:  pane.scrollbar.total
			offset: clamped
			len:    pane.scrollbar.len
		}
	}
	ui.request_refresh()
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
	if app.scrollbar_dragging {
		if mut drag_pane := app.pane_by_id(app.scrollbar_drag_pane) {
			if phase == .move {
				app.apply_scrollbar_drag(mut drag_pane, y)
				return true
			}
			if phase == .up && button == .left {
				app.apply_scrollbar_drag(mut drag_pane, y)
				app.scrollbar_dragging = false
				app.scrollbar_drag_pane = 0
				app.mouse_buttons &= ~(u32(1) << int(button))
				return true
			}
		} else {
			app.scrollbar_dragging = false
			app.scrollbar_drag_pane = 0
		}
	}
	mut pane := if app.mouse_buttons != 0 {
		app.pane_by_id(app.mouse_pane) or { return false }
	} else {
		app.pane_at(x, y) or { return false }
	}
	if app.runtime.config.scrollbar != .never {
		if track := pane.scrollbar_track() {
			if rect_contains(track, x, y) {
				if phase == .down && button == .left {
					ui.focus('')
					app.focus_pane_id(pane.id)
					thumb := pane.scrollbar_frame() or { ui.rect(track.x, y, track.width, 12) }
					app.scrollbar_drag_offset = if rect_contains(thumb, x, y) {
						y - thumb.y
					} else {
						thumb.height * 0.5
					}
					app.scrollbar_dragging = true
					app.scrollbar_drag_pane = pane.id
					app.mouse_pane = pane.id
					app.mouse_buttons |= u32(1) << int(button)
					app.apply_scrollbar_drag(mut pane, y)
					return true
				}
				if phase == .move && app.mouse_buttons == 0 {
					update_mouse_cursor(default_arrow_cursor())
					return true
				}
			}
		}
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
		scroll_mods := scroll_mods_from_deltas(dx, dy)
		scaled_dx, scaled_dy := scale_scroll_deltas(dx, dy, scroll_mods)
		pane.surface.scroll_callback(scaled_dx, scaled_dy, scroll_mods) or {
			log.warn(err.msg())
		}
	}
	return true
}
