module ui_runtime

import gg
import log
import renderer
import sokol.sapp
import terminal
import ui

fn run_window(mut app App) {
	config := app.runtime.config
	path := app.screenshot
	mut width, mut height := 800, 600
	$if windows {
		if path == '' && !config.fullscreen && config.window_width > 0 && config.window_height > 0 {
			if size := app.core.initial_window_size(&config) {
				width, height = int(size.width), int(size.height)
			} else {
				log.warn('Unable to calculate initial window size: ${err}')
			}
		}
	}
	ui.on_window_ready(window_ready)
	ui.on_window_cleanup(window_cleanup)
	ui.set_window_event_filter(window_event)
	ui.set_gl_surface_renderer(render_pane)
	$if macos {
		ui.set_window_surface_renderer(render_window_pane)
	}
	ui.run_window_with_options(ui.WindowOptions{
		title:                'Witty'
		width:                width
		height:               height
		sample_count:         1
		background:           true
		gl:                   $if macos { sapp.GlDesc{} } $else {
			sapp.GlDesc{
				major_version: renderer.opengl_min_version_major
				minor_version: renderer.opengl_min_version_minor
			}
		}
		fullscreen:           path == '' && config.fullscreen
		borderless:           path != '' || config.window_decoration == .none_
		macos_hidden_window:  $if macos { path != '' } $else { false }
		defer_font_init:      $if macos { true } $else { false }
		render_root_surfaces: $if macos { true } $else { false }
	}, build_screen, handle_control)
}

fn set_window_title(title string) { gg.set_window_title(title) }

fn toggle_fullscreen() bool {
	sapp.toggle_fullscreen()
	return true
}

fn (mut pane Pane) set_mouse_shape(shape terminal.MouseShape) {
	pane.cursor.shape = match shape {
		.text, .vertical_text { .ibeam }
		.pointer { .pointing_hand }
		.crosshair, .cell { .crosshair }
		.ew_resize, .col_resize, .e_resize, .w_resize { .resize_ew }
		.ns_resize, .row_resize, .n_resize, .s_resize { .resize_ns }
		.ne_resize, .sw_resize, .nesw_resize { .resize_nesw }
		.nw_resize, .se_resize, .nwse_resize { .resize_nwse }
		.no_drop, .not_allowed { .not_allowed }
		else { .arrow }
	}
}

fn set_mouse_visible(visible bool) { sapp.show_mouse(visible) }

fn render_pane(id string, _ ui.Rect, scale f64, _ f64) {
	mut app := g_app
	if app.tabs.len == 0 { return }
	// Backends using the previous layout may still report the old tab's panes.
	mut pane := app.tabs[app.active_tab].pane_by_id(id.all_after('terminal-').int()) or { return }
	effective_scale := sanitize_render_scale(scale)
	app.draw(mut pane, effective_scale) or {
		app.failure = err
		quit_window()
	}
}

pub fn sanitize_render_scale(scale f64) f64 {
	if scale != scale || scale <= 0 {
		fallback := initial_window_scale()
		return if fallback > 0 && fallback == fallback { fallback } else { 1.0 }
	}
	if scale < 0.5 { return 0.5 }
	if scale > 8.0 { return 8.0 }
	return scale
}

fn (mut app App) draw(mut pane Pane, scale f64) ! {
	defer { restore_ui_state() }
	// Use the pane layout's current dimensions even if the callback reports
	// last frame's rectangle.
	size := if app.capture_size.width > 0 {
		app.capture_size
	} else {
		size_in_pixels(pane.frame, scale)
	}
	prepare_pane_size(mut pane, size, scale)!
	prepare_draw(size)!
	if app.screenshot != '' {
		pane.surface.draw()!
	} else {
		pane.surface.draw_coalesced()!
	}
	if pane.present()! {
		if app.screenshot != '' && !app.capture_started {
			app.capture_started = true
			ui.after(app.screenshot_delay, mark_capture_due)
		}
		if app.capture_due {
			pane.capture(app.screenshot)!
			app.capture_complete = true
			quit_window()
		}
	}
}

struct PaneCursor {
mut:
	shape sapp.MouseCursor = .ibeam
}

fn pane_element(mut pane Pane, frame ui.Rect) ui.Element {
	return ui.opengl(pane.element_id(), frame)
}

fn default_arrow_cursor() PaneCursor { return PaneCursor{ shape: .arrow } }

fn update_mouse_cursor(cursor PaneCursor) { sapp.set_mouse_cursor(cursor.shape) }
