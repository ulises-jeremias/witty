module main

$if (linux || macos || windows) && app_runtime_ui2 ? && !app_runtime_none ? {
	import apprt.ui2_runtime
	import core
	import global_state
	import internal_os
	import os
	import source_startup

	@[noreturn]
	fn desktop_startup_error(message string) {
		eprintln(message)
		$if windows {
			if os.args.len == 1 {
				source_startup.report_launch_error(message)
			}
		}
		exit(1)
	}

	// V gives GUI programs (they link gdi32) a wWinMain that sends stdout and
	// stderr to NUL unless a parent console exists, which drops redirected CLI
	// output. Keep the console entry; the PE still uses the GUI subsystem, and
	// prepare_app attaches to a parent console when needed.
	@[console]
	fn main() {
		source_startup.prepare_app()
		mut screenshot := ScreenshotLaunch{}
		mut args := if os.args.len > 1 { os.args[1..] } else { []string{} }
		// xdg-terminal-exec supplies a command in argv, including its own flags.
		if internal_os.parse_terminal_exec(os.args) == none {
			screenshot, args = parse_screenshot_launch(args) or {
				eprintln('Witty: ${err.msg()}')
				exit(1)
			}
			if screenshot.path != '' {
				mut argv := [os.args[0]]
				argv << args
				internal_os.set_process_args(argv)
			}
		}
		mut state := global_state.get_state_mut()
		state.init_args(args) or {
			desktop_startup_error(startup_error_message(err))
		}
		defer { state.deinit() }
		ghostty_cli_try_action()

		// Create our app state.
		mut app := core.App.create() or {
			desktop_startup_error('failed to create app: ${err}')
		}
		defer {
			app.destroy()
		}

		ui2_runtime.run(mut app, screenshot.path, screenshot.delay) or {
			desktop_startup_error('Witty: ${err}')
		}
	}
} $else $if (linux || macos || windows) && !app_runtime_none ? && !test {
	$compile_error('Build Witty with make (Windows: Git Bash and MinGW). See README.md for the patched V compiler and native dependencies.')
}
