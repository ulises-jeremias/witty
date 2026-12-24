module ui_runtime

import apprt
import os
import time
import ui

fn has_executable(name string) bool {
	return (os.find_abs_path_of_executable(name) or { '' }).len > 0
}

pub fn wayland_clipboard_available() bool {
	return os.getenv('WAYLAND_DISPLAY').len > 0 && has_executable('wl-copy')
		&& has_executable('wl-paste')
}

fn wayland_clipboard_read(clipboard apprt.Clipboard) ?string {
	if os.getenv('WAYLAND_DISPLAY').len == 0 || !has_executable('wl-paste') {
		return none
	}
	mut args := ['wl-paste', '--no-newline']
	if clipboard == .selection {
		args << '--primary'
	}
	res := os.exec(args)
	if res.exit_code != 0 {
		return none
	}
	return res.output
}

fn wayland_clipboard_write(clipboard apprt.Clipboard, text string) bool {
	if os.getenv('WAYLAND_DISPLAY').len == 0 || !has_executable('wl-copy') {
		return false
	}
	path := os.join_path(os.temp_dir(), 'witty-wl-clipboard-${os.getpid()}-${time.sys_mono_now()}.txt')
	mut f := os.open_file(path, 'wx', 0o600) or { return false }
	defer {
		os.rm(path) or {}
	}
	f.write_string(text) or {
		f.close()
		return false
	}
	f.close()
	mut args := ['/bin/sh', '-c', 'input=$1; shift; exec "$@" < "$input" > /dev/null 2>&1',
		'witty-wl-clipboard', path, 'wl-copy']
	if clipboard == .selection {
		args << '--primary'
	}
	res := os.exec(args)
	return res.exit_code == 0
}

fn supports_clipboard(_ voidptr, clipboard apprt.Clipboard) bool {
	$if !linux {
		if clipboard != .standard { return false }
	}
	$if linux {
		if wayland_clipboard_available() {
			return true
		}
	}
	return ui.clipboard_supported()
}

fn clipboard_request(data voidptr, clipboard apprt.Clipboard, request apprt.ClipboardRequest) !bool {
	mut pane := unsafe { &Pane(data) }
	mut text := if clipboard == .standard {
		ui.clipboard_text() or { '' }
	} else {
		ui.primary_selection_text() or { '' }
	}
	$if linux {
		if text == '' && os.getenv('WAYLAND_DISPLAY').len > 0 {
			text = wayland_clipboard_read(clipboard) or { '' }
		}
	}
	pane.surface.complete_clipboard_request(request, text, false) or {
		if err.msg() !in ['UnauthorizedPaste', 'UnsafePaste', 'BracketedPaste'] { return err }
		mut app := g_app
		app.dialog = Dialog{
			title:     if request.tag() == .paste {
				'Paste into terminal?'
			} else {
				'Allow reading the clipboard?'
			}
			message:   text
			button:    if request.tag() == .paste { 'Paste' } else { 'Allow' }
			action:    .clipboard
			pane_id:   pane.id
			clipboard: request
		}
		ui.request_refresh()
	}
	return true
}

fn set_clipboard(data voidptr, clipboard apprt.Clipboard, contents []apprt.ClipboardContent, confirm bool) ! {
	pane := unsafe { &Pane(data) }
	for content in contents {
		if !content.mime.starts_with('text/plain') { continue }
		if confirm {
			mut app := g_app
			app.dialog = Dialog{
				title:     'Allow writing to the clipboard?'
				message:   content.data
				button:    'Allow'
				action:    .clipboard
				pane_id:   pane.id
				clipboard: apprt.ClipboardRequestOsc52Write{ clipboard: clipboard }
			}
			ui.request_refresh()
		} else {
			mut ok := if clipboard == .standard {
				ui.set_clipboard_text(content.data)
			} else {
				ui.set_primary_selection(content.data)
			}
			$if linux {
				if !ok && os.getenv('WAYLAND_DISPLAY').len > 0 {
					ok = wayland_clipboard_write(clipboard, content.data)
				}
			}
			if !ok { return error('could not update the system clipboard') }
		}
		return
	}
}
