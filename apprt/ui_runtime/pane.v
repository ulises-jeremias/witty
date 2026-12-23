module ui_runtime

import apprt
import core
import datastruct
import math
import terminal
import ui

@[heap]
struct Pane {
	id int
mut:
	surface      &core.Surface
	host         &apprt.RuntimeSurface
	surface_ref  &core.SurfaceRef = unsafe { nil }
	frame        ui.Rect
	title        string = 'Terminal'
	search       bool
	query        string
	matches      ?uint
	selected     ?uint
	readonly     bool
	inspector    bool
	progress     ?u8
	scrollbar    terminal.Scrollbar
	hover_url    string
	has_preedit  bool
	cursor       PaneCursor
	presentation PanePresentation
}

struct Tab {
	id int
mut:
	tree   datastruct.SplitTree[Pane]
	active datastruct.Handle
}

fn (mut pane Pane) ref() &Pane { return pane }

fn (mut pane Pane) unref() {}

fn (pane &Pane) eql(other &Pane) bool { return pane.id == other.id }

fn (mut app App) create_pane(parent ?&Pane) !&Pane {
	defer { restore_ui_state() }
	app.next_id++
	scale := f32(initial_window_scale())
	frame := ui.bounds()
	mut pane := &Pane{
		id:      app.next_id
		surface: &core.Surface{}
		host:    &apprt.RuntimeSurface{
			content_scale:         apprt.ContentScale{ x: scale, y: scale }
			renderer_shares_gg:    $if macos { true } $else { false }
			close_fn:              close_surface
			set_clipboard_fn:      set_clipboard
			clipboard_request_fn:  clipboard_request
			supports_clipboard_fn: supports_clipboard
			startup_size_fn:       startup_size
		}
	}
	pane.host.user_data = pane
	pane.surface_ref = &core.SurfaceRef{ id: pane.id, core_surface: pane.surface, rt_app: app.runtime }
	// Actions during initialization can set the title before the pane is mounted.
	app.initializing = pane
	defer { app.initializing = unsafe { nil } }
	mut config := app.runtime.config
	// A configured initial grid on macOS is sized from the runtime's
	// bootstrap viewport, like the embedded terminal.
	use_layout_size := $if macos {
		app.tabs.len > 0 || config.window_width == 0 || config.window_height == 0
	} $else {
		true
	}
	if use_layout_size {
		pane.host.size = size_in_pixels(frame, f64(scale))
	}
	if old := parent {
		if pwd := old.surface.pwd() {
			config.working_directory = pwd
		}
	}
	pane.surface.init(&config, mut app.core, app.runtime, pane.host)!
	pane.enable_presentation()
	app.core.add_surface(pane.surface_ref)
	return pane
}

fn startup_size(data voidptr, size apprt.InitialSize, minimum apprt.SizeLimit) ?apprt.SurfaceSize {
	mut app := g_app
	if app.tabs.len > 0 { return none }
	mut pane := unsafe { &Pane(data) }
	scale := pane.host.content_scale
	// The startup action supplies logical window dimensions and pixel minimums.
	requested := apprt.SurfaceSize{
		width:  u32(math.min(65535, math.max(math.round(f64(size.width) * scale.x), minimum.min_width)))
		height: u32(math.min(65535, math.max(math.round(f64(size.height) * scale.y), minimum.min_height)))
	}
	$if !macos {
		if app.screenshot != '' {
			app.capture_size = requested
			pane.host.size = requested
			return requested
		}
	}
	// On macOS the capture follows the live pane size, including later resizes.
	if !set_initial_window_size(requested.width, requested.height) { return none }
	pane.host.size = requested
	return requested
}

fn (mut app App) destroy_pane(mut pane Pane) {
	defer { restore_ui_state() }
	pane.destroy_presentation()
	app.core.delete_surface(pane.surface_ref)
	pane.surface.deinit()
}

fn (pane &Pane) element_id() string { return 'terminal-${pane.id}' }

fn size_in_pixels(frame ui.Rect, scale f64) apprt.SurfaceSize {
	return apprt.SurfaceSize{
		width:  u32(math.max(1, math.round(frame.width * scale)))
		height: u32(math.max(1, math.round(frame.height * scale)))
	}
}

fn prepare_pane_size(mut pane Pane, size apprt.SurfaceSize, scale f64) ! {
	if pane.host.content_scale.x != f32(scale) {
		pane.host.content_scale = apprt.ContentScale{ x: f32(scale), y: f32(scale) }
		pane.surface.content_scale_callback(pane.host.content_scale)!
	}
	if pane.host.size != size {
		pane.host.size = size
		pane.surface.size_callback(size)!
	}
}

fn mark_capture_due() {
	g_app.capture_due = true
}
