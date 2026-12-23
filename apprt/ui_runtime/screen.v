module ui_runtime

import apprt
import datastruct
import input
import internal_os
import log
import math
import ui

const bar_height = 34.0
const scrollbar_box = ui.BoxStyle{ bg: 0x686b71, radius: 2 }
const foreground = ui.TextStyle{ color: 0xe8e9ec, size: 13 }
const panel = ui.BoxStyle{ bg: 0x25272b, radius: 6 }
const control = ui.BoxStyle{ bg: 0x393c42, radius: 4 }
const split_divider = ui.BoxStyle{ bg: 0x3b3e44 }

enum DialogAction {
	none
	quit
	close
	close_tabs
	clipboard
}

struct Dialog {
	title     string
	message   string
	button    string
	action    DialogAction
	pane_id   int
	panes     []int
	clipboard ?apprt.ClipboardRequest
}

fn (mut app App) screen(bounds ui.Rect) ui.Element {
	mut children := []ui.Element{}
	mut top := 0.0
	if app.tabs.len > 0 {
		if app.show_tabs() {
			children << app.tab_bar(bounds.width)
			top = bar_height
		}
		mut tab := &app.tabs[app.active_tab]
		root := tab.tree.zoomed or { datastruct.handle_root }
		layout_panes(&tab.tree, root, ui.rect(0, top, bounds.width,
			math.max(1, bounds.height - top)), app.runtime.config.scrollbar != .never, mut children)
		if current := app.active_pane() {
			if current.hover_url != '' {
				preview_w := math.max(1, math.min(bounds.width - 24, 520))
				children << ui.view('link-preview', ui.rect(12, bounds.height - 30, preview_w, 22),
					panel, [ui.label('', current.hover_url, ui.rect(8, 0, preview_w - 16, 22), foreground)])
			}
			if current.search { children << current.find_panel() }
		}
	}
	if app.toast != '' {
		width := math.min(360, bounds.width - 24)
		children << ui.view('toast', ui.rect(bounds.width - width - 12, top + 12, width, 44),
			panel, [ui.label('', app.toast, ui.rect(12, 0, width - 24, 44), foreground)])
	}
	if app.palette { children << app.palette_view(bounds) }
	if menu := app.context_menu { children << context_view(menu, bounds) }
	if dialog := app.dialog { children << dialog_view(dialog, bounds) }
	return ui.screen(0x202124, children)
}

fn (app &App) show_tabs() bool {
	if app.screenshot != '' { return false }
	return match app.runtime.config.window_show_tab_bar {
		.always { true }
		.auto { app.tabs.len > 1 }
		.never { false }
	}
}

fn (app &App) tab_bar(width f64) ui.Element {
	mut items := []ui.Element{}
	tab_width := math.min(200, math.max(1, (width - 32) / f64(app.tabs.len)))
	item_width := math.max(1, tab_width - 2)
	height := bar_height - 4
	close_width := math.min(26, item_width / 2)
	title_width := item_width - close_width
	transparent := ui.BoxStyle{ transparent: true }
	close_style := ui.BoxStyle{ bg: 0x52565e, radius: 4, transparent: true }
	close_tooltip := internal_os.translate('Close Tab')
	for i, tab in app.tabs {
		node := tab.tree.nodes[tab.active.idx()]
		if node is datastruct.Leaf[Pane] {
			style := if i == app.active_tab { control } else { panel }
			close_frame := ui.rect(title_width, 0, close_width, height)
			close_button := ui.with_native_style(ui.button('close-tab-${tab.id}', '×', close_frame,
				close_style, ui.TextStyle{ ...foreground, size: 16 }))
			items << ui.view('tab-${tab.id}', ui.rect(f64(i) * tab_width, 2, item_width, height),
				style, [
					ui.button('select-tab-${tab.id}', node.view.title,
						ui.rect(0, 0, title_width, height), transparent, foreground),
					ui.with_tooltip(close_button, close_tooltip),
				])
		}
	}
	items << ui.button('new-tab', '+', ui.rect(width - 30, 2, 28, bar_height - 4), control, foreground)
	return ui.view('tabs', ui.rect(0, 0, width, bar_height), panel, items)
}

fn layout_panes(tree &datastruct.SplitTree[Pane], handle datastruct.Handle, frame ui.Rect, show_scrollbar bool, mut elements []ui.Element) {
	node := tree.nodes[handle.idx()]
	match node {
		datastruct.Leaf[Pane] {
			mut pane := unsafe { node.view }
			mut terminal_frame := frame
			mut inspector := ?ui.Element(none)
			if pane.inspector {
				// Ghostty shows the inspector beneath its terminal, splitting the
				// surface's height evenly.
				height := math.floor(frame.height * 0.5)
				terminal_frame = ui.rect(frame.x, frame.y, frame.width, math.max(1, height - 1))
				inspector = pane.surface.inspector_view(inspector_prefix(pane.id), ui.rect(frame.x,
					frame.y + height, frame.width, math.max(1, frame.height - height)))
			}
			pane.frame = terminal_frame
			elements << pane_element(mut pane, terminal_frame)
			if element := inspector {
				elements << ui.view('', ui.rect(frame.x, terminal_frame.y + terminal_frame.height,
					frame.width, 1), split_divider, [])
				elements << element
			}
			if show_scrollbar {
				if rect := pane.scrollbar_frame() {
					elements << ui.view('', rect, scrollbar_box, [])
				}
			}
			if pane.readonly {
				elements << ui.view('', ui.rect(frame.x + 8, frame.y + 8, 82, 24), panel,
					[ui.label('', internal_os.translate('Read only'), ui.rect(8, 0, 66, 24), foreground)])
			}
			if progress := pane.progress {
				elements << ui.view('', ui.rect(frame.x, frame.y + frame.height - 3,
					frame.width * f64(progress) / 100, 3), ui.BoxStyle{ bg: 0x6eaeff }, [])
			}
		}
		datastruct.Split {
			ratio := f64(node.ratio.f32())
			if node.layout == .horizontal {
				first := math.floor(frame.width * ratio)
				layout_panes(tree, node.left, ui.rect(frame.x, frame.y, math.max(1, first - 1),
					frame.height), show_scrollbar, mut elements)
				layout_panes(tree, node.right, ui.rect(frame.x + first + 1, frame.y,
					math.max(1, frame.width - first - 1), frame.height), show_scrollbar, mut elements)
			} else {
				first := math.floor(frame.height * ratio)
				layout_panes(tree, node.left, ui.rect(frame.x, frame.y, frame.width,
					math.max(1, first - 1)), show_scrollbar, mut elements)
				layout_panes(tree, node.right, ui.rect(frame.x, frame.y + first + 1, frame.width,
					math.max(1, frame.height - first - 1)), show_scrollbar, mut elements)
			}
		}
	}
}

// inspector_prefix starts the id of every inspector control in a pane, so
// handle_control can route the control back to its pane.
fn inspector_prefix(pane_id int) string {
	return 'insp-${pane_id}-'
}

fn (pane &Pane) scrollbar_frame() ?ui.Rect {
	scroll := pane.scrollbar
	if scroll.total <= scroll.len || scroll.len == 0 { return none }
	frame := pane.frame
	height := math.max(12, frame.height * f64(scroll.len) / f64(scroll.total))
	offset := (frame.height - height) * f64(scroll.offset) / f64(scroll.total - scroll.len)
	return ui.rect(frame.x + frame.width - 6, frame.y + offset, 5, height)
}

fn (pane &Pane) scrollbar_track() ?ui.Rect {
	if pane.scrollbar_frame() == none { return none }
	frame := pane.frame
	width := math.min(12, frame.width)
	return ui.rect(frame.x + frame.width - width, frame.y, width, frame.height)
}

pub fn scrollbar_row_for_y(pane &Pane, thumb_y f64) int {
	scroll := pane.scrollbar
	if scroll.total <= scroll.len || scroll.len == 0 { return 0 }
	frame := pane.frame
	thumb_height := math.max(12, frame.height * f64(scroll.len) / f64(scroll.total))
	track_span := frame.height - thumb_height
	if track_span <= 0 { return 0 }
	ratio := math.max(0.0, math.min(1.0, (thumb_y - frame.y) / track_span))
	max_offset := scroll.total - scroll.len
	return int(math.round(ratio * f64(max_offset)))
}

fn rect_contains(rect ui.Rect, x f64, y f64) bool {
	return x >= rect.x && y >= rect.y && x < rect.x + rect.width && y < rect.y + rect.height
}

fn (pane &Pane) find_rect() ui.Rect {
	width := math.max(1, math.min(340, pane.frame.width - 16))
	return ui.rect(pane.frame.x + pane.frame.width - width - 8, pane.frame.y + 8, width, 40)
}

fn (pane &Pane) find_panel() ui.Element {
	frame := pane.find_rect()
	mut status := ''
	if total := pane.matches {
		selected := pane.selected or { uint(0) }
		status = '${selected} / ${total}'
	}
	return ui.view('find', frame, panel, [
		ui.text_field_with_change_and_submit('find-query', 'find-next', internal_os.translate('Find in terminal'), pane.query,
			ui.rect(6, 6, math.max(1, frame.width - 148), 28), control, foreground, 0),
		ui.label('', status, ui.rect(frame.width - 136, 6, 46, 28), foreground),
		ui.button('find-previous', '↑', ui.rect(frame.width - 90, 6, 26, 28), control, foreground),
		ui.button('find-next-button', '↓', ui.rect(frame.width - 62, 6, 26, 28), control, foreground),
		ui.button('find-close', '×', ui.rect(frame.width - 34, 6, 26, 28), control, foreground),
	])
}

fn (app &App) over_find(x f64, y f64) bool {
	pane := app.active_pane() or { return false }
	if !pane.search { return false }
	frame := pane.find_rect()
	return x >= frame.x && y >= frame.y && x < frame.x + frame.width && y < frame.y + frame.height
}

fn (mut pane Pane) end_find() {
	pane.surface.perform_binding_action(input.ActionEndSearch{}) or { log.warn(err.msg()) }
}

fn dialog_view(dialog Dialog, bounds ui.Rect) ui.Element {
	width := math.max(1, math.min(460, bounds.width - 24))
	height := math.max(1, math.min(220, bounds.height - 24))
	mut items := [
		ui.label('', dialog.title, ui.rect(16, 8, width - 32, 30),
			ui.TextStyle{ ...foreground, bold: true, size: 16 }),
		ui.label('', dialog.message, ui.rect(16, 44, width - 32, height - 100),
			ui.TextStyle{ ...foreground, lines: 0, valign: .top }),
		ui.button('dialog-cancel', if dialog.action == .none { internal_os.translate('OK') } else { internal_os.translate('Cancel') },
			ui.rect(width - 200, height - 46, 78, 32), control, foreground),
	]
	if dialog.action != .none {
		items << ui.button('dialog-confirm', dialog.button, ui.rect(width - 110, height - 46, 94, 32),
			control, foreground)
	}
	return ui.view('modal', bounds, ui.BoxStyle{ bg: 0x141518 }, [
		ui.view('dialog', ui.rect((bounds.width - width) / 2, (bounds.height - height) / 2,
			width, height), panel, items),
	])
}

fn handle_control(id string) {
	mut app := g_app
	if dialog := app.dialog {
		match id {
			'dialog-cancel' { app.dialog = none }
			'dialog-confirm' {
				app.dialog = none
				match dialog.action {
					.none {}
					.quit { quit_window() }
					.close { app.close_pane(dialog.pane_id) }
					.close_tabs {
						for pane in dialog.panes { app.close_pane(pane) }
					}
					.clipboard {
						if request := dialog.clipboard {
							mut pane := app.pane_by_id(dialog.pane_id) or { return }
							pane.surface.complete_clipboard_request(request, dialog.message, true) or { log.warn(err.msg()) }
						}
					}
				}
			}
			else {}
		}
		return
	}
	if app.palette {
		app.select_command(id)
		return
	}
	if app.context_menu != none {
		app.select_context_item(id)
		return
	}
	if id.starts_with('insp-') {
		mut pane := app.pane_by_id(id.all_after('insp-').all_before('-').int()) or { return }
		if pane.surface.inspector_control(id) {
			// The inspector applies a control on its next frame, and a changed
			// label shows on the frame after that.
			ui.request_refresh()
			ui.after(0.05, fn () { ui.request_refresh() })
		}
		return
	}
	close_tab := id.starts_with('close-tab-')
	if close_tab || id.starts_with('select-tab-') {
		tab_id := id.all_after('tab-').int()
		for index, tab in app.tabs {
			if tab.id != tab_id { continue }
			if close_tab {
				app.close_tab(index, .this)
			} else if index != app.active_tab {
				app.select_pane(index, tab.active)
			}
			break
		}
		return
	}
	if id == 'new-tab' {
		app.new_tab(app.active_pane()) or { log.warn(err.msg()) }
		return
	}
	mut pane := app.active_pane() or { return }
	match id {
		'find-query' {
			pane.query = ui.text(id).clone()
			pane.surface.perform_binding_action(input.ActionSearch{ value: pane.query }) or { log.warn(err.msg()) }
		}
		'find-next', 'find-next-button', 'find-previous' {
			pane.surface.perform_binding_action(input.ActionNavigateSearch{
				value: if id == 'find-previous' { .previous } else { .next }
			}) or { log.warn(err.msg()) }
		}
		'find-close' { pane.end_find() }
		else {}
	}
}
