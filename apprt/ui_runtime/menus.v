module ui_runtime

import input
import log
import math
import ui

fn (app &App) palette_view(bounds ui.Rect) ui.Element {
	width := math.max(1, math.min(bounds.width - 24, 460))
	height := math.max(1, math.min(bounds.height - 24, 340))
	mut rows := []ui.Element{}
	query := app.palette_query.to_lower()
	for i, command in app.runtime.config.command_palette_entry.items {
		if !command.title.to_lower().contains(query) && !command.description.to_lower().contains(query) {
			continue
		}
		rows << ui.button('palette-command-${i}', command.title,
			ui.rect(0, f64(rows.len) * 32, width - 24, 30), control, foreground)
	}
	return ui.view('palette-overlay', bounds, ui.BoxStyle{ bg: 0x141518 }, [
		ui.view('palette', ui.rect((bounds.width - width) / 2, 12, width, height), panel, [
			ui.text_field_with_change('palette-query', 'Find a command', app.palette_query,
				ui.rect(12, 12, width - 24, 32), control, foreground, 0),
			ui.scroll('palette-items', ui.rect(12, 52, width - 24, height - 64), 0x25272b, rows),
		]),
	])
}

fn (mut app App) select_command(id string) {
	if id == 'palette-query' {
		app.palette_query = ui.text(id).clone()
		return
	}
	if !id.starts_with('palette-command-') { return }
	index := id.all_after('palette-command-').int()
	commands := app.runtime.config.command_palette_entry.items
	if index >= commands.len { return }
	action := commands[index].action
	app.palette = false
	ui.focus('')
	if action.scope() == .app {
		app.core.perform_action(mut app.runtime, action) or { log.warn(err.msg()) }
	} else if current := app.active_pane() {
		mut pane := unsafe { current }
		pane.surface.perform_binding_action(action) or { log.warn(err.msg()) }
	}
}

fn context_view(frame ui.Rect, bounds ui.Rect) ui.Element {
	labels := ['Copy', 'Paste', 'Find…', 'New Tab', 'Split Right']
	mut rows := []ui.Element{}
	for i, label in labels {
		rows << ui.button('context-${i}', label,
			ui.rect(4, f64(i) * 31 + 4, frame.width - 8, 29), control, foreground)
	}
	return ui.view('', bounds, ui.BoxStyle{ transparent: true }, [
		ui.button('context-dismiss', '', bounds, ui.BoxStyle{ transparent: true }, foreground),
		ui.view('context-menu', frame, panel, rows),
	])
}

fn (mut app App) select_context_item(id string) {
	app.context_menu = none
	mut pane := app.active_pane() or { return }
	action := match id {
		'context-0' { input.Action(input.ActionCopyToClipboard{}) }
		'context-1' { input.Action(input.ActionPasteFromClipboard{}) }
		'context-2' { input.Action(input.ActionStartSearch{}) }
		'context-3' {
			app.new_tab(pane) or { log.warn(err.msg()) }
			return
		}
		'context-4' {
			app.new_split(.right) or { log.warn(err.msg()) }
			return
		}
		else { return }
	}
	pane.surface.perform_binding_action(action) or { log.warn(err.msg()) }
}
