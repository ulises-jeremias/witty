@[has_globals]
module ui_runtime

import apprt
import buildcfg
import configpkg
import core
import input
import internal_os
import log
import os
import ui

struct App {
mut:
	core             &core.App
	runtime          &apprt.RuntimeApp
	tabs             []Tab
	active_tab       int
	next_id          int
	focused          bool = true
	ready            bool
	started          bool
	initializing     &Pane = unsafe { nil }
	screenshot       string
	screenshot_delay f64
	capture_size     apprt.SurfaceSize
	capture_started  bool
	capture_due      bool
	capture_complete bool
	failure          ?IError
	dialog           ?Dialog
	palette          bool
	palette_query    string
	context_menu     ?ui.Rect
	toast                 string
	toast_timer           ui.TimerId
	pending_key           ?input.KeyEvent
	mouse_pane            int
	mouse_buttons         u32
	scrollbar_dragging    bool
	scrollbar_drag_pane   int
	scrollbar_drag_offset f64
}

__global g_app = &App(unsafe { nil })

pub fn run(mut terminal core.App, path string, delay f64) ! {
	internal_os.init_global_domain() or { log.warn('i18n initialization failed: ${err}') }
	mut config := configpkg.Config.load_argv(internal_os.process_args()) or { config_load_failure(err) }
	if path != '' {
		config.wait_after_command = true
		config.window_show_tab_bar = .never
	}
	mut app := &App{
		core:             terminal
		runtime:          &apprt.RuntimeApp{ config: config, action_fn: dispatch_action, wakeup_fn: wakeup }
		screenshot:       path
		screenshot_delay: delay
	}
	app.runtime.user_data = app
	g_app = app
	defer {
		stop_reload_signal()
		g_app = unsafe { nil }
	}
	_ = start_reload_signal(ui.request_refresh)
	run_window(mut app)
	if err := app.failure { return err }
	if !app.started { return error('UI could not open a terminal window') }
	if path != '' && !app.capture_complete {
		return error('terminal closed before screenshot')
	}
}

pub fn default_window_class() string {
	debug := buildcfg.mode_string in ['Debug', 'ReleaseSafe']
	$if linux {
		return if debug { 'com.witty_terminal.witty-debug' } else { 'com.witty_terminal.witty' }
	} $else {
		return if debug { 'com.alexander.witty-debug' } else { 'com.alexander.witty' }
	}
}

fn config_load_failure(err IError) configpkg.Config {
	mut fallback := configpkg.Config.default()
	fallback.add_diagnostic_fmt(err.msg())
	return fallback
}

fn window_ready(_ voidptr) {
	mut app := g_app
	$if macos {
		configure_window_colorspace()
		configure_window_background(&app.runtime.config)
		configure_window_render_targets()
		start_window_presentation(app.screenshot == '')
	}
	app.ready = true
	app.started = true
	app.core.focus_event(true)
	identify_window(app.runtime.config.class or { default_window_class() })
	app.new_tab(none) or {
		app.failure = err
		quit_window()
		return
	}
	if app.screenshot != '' {
		ui.after(10, capture_timeout)
	}
	if text := config_diagnostics(&app.runtime.config) {
		app.dialog = Dialog{ title: 'Configuration', message: text }
	}
	ui.request_refresh()
}

fn config_diagnostics(config &configpkg.Config) ?string {
	mut messages := []string{}
	for diagnostic in config.diagnostics {
		messages << diagnostic.format()
	}
	return if messages.len == 0 { none } else { messages.join('\n') }
}

fn window_cleanup() {
	stop_reload_signal()
	mut app := g_app
	app.ready = false
	$if macos {
		stop_window_presentation()
	}
	for mut tab in app.tabs {
		mut iterator := tab.tree.iterator()
		for {
			entry := iterator.next() or { break }
			mut pane := unsafe { entry.view }
			app.destroy_pane(mut pane)
		}
		tab.tree.free()
	}
	app.tabs.clear()
}

fn capture_timeout() {
	mut app := g_app
	if app.capture_started { return }
	app.failure = error('terminal did not render a frame for the screenshot')
	quit_window()
}

fn wakeup(_ voidptr) {
	ui.request_refresh()
}

fn (mut app App) reload_config_from_signal() {
	_ = app.app_action(apprt.RuntimeAction{
		action: .reload_config
		target: apprt.Target(apprt.AppTarget{})
		data:   apprt.ActionValue(apprt.ReloadConfig{ soft: false })
	}) or {
		log.warn('config reload on SIGUSR2 failed: ${err}')
		false
	}
}

fn build_screen() ui.Element {
	mut app := g_app
	if app.ready {
		if consume_reload_signal() {
			app.reload_config_from_signal()
		}
		app.flush_pending_key('')
		app.core.tick(mut app.runtime) or { log.error('terminal update failed: ${err}') }
	}
	return app.screen(ui.bounds())
}

fn (mut app App) confirm_close() {
	if app.core.needs_confirm_quit() {
		app.dialog = Dialog{
			title:   'Close window?'
			message: 'A terminal process is still running.'
			button:  'Close window'
			action:  .quit
		}
		ui.request_refresh()
		return
	}
	quit_window()
}

fn (mut app App) new_window(parent ?&Pane) ! {
	$if vinix ? {
		return error('Open another Witty window from the Vinix launcher')
	}
	mut args := []string{}
	if pane := parent {
		if app.runtime.config.window_inherit_working_directory {
			if pwd := pane.surface.pwd() {
				args << '--working-directory=${pwd}'
			}
		}
	}
	executable := os.executable()
	mut child := os.new_process(executable)
	child.set_args(args)
	child.run()
	if child.pid <= 0 {
		return error('could not open a new Witty window')
	}
	spawn wait_for_window(mut child)
}

fn wait_for_window(mut child os.Process) {
	child.wait()
	child.close()
}
