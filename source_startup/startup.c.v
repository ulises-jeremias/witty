// The pinned Zig executable startup installs a caught SIGPIPE disposition.
// V's startup leaves the default terminating disposition; reproduce the
// source runtime boundary before invoking translated executable entrypoints.
module source_startup

$if gcboehm ? {
	import os
}

#include "@VMODROOT/source_startup/sigpipe.h"
#include "@VMODROOT/source_startup/windows_console.h"
fn C.witty_source_startup_sigpipe() int
fn C.witty_windows_attach_parent_console()

$if windows && app_runtime_ui2 ? {
	#flag windows -luser32
	fn C.witty_windows_report_launch_error(message &u16)

	pub fn report_launch_error(message string) {
		wide := message.to_wide()
		C.witty_windows_report_launch_error(wide)
		unsafe { free(wide) }
	}
}

$if gcboehm ? {
	fn C.GC_set_free_space_divisor(divisor uint)
}

pub fn prepare() {
	status := C.witty_source_startup_sigpipe()
	if status != 0 { panic('unreachable sigaction failure') }
}

pub fn prepare_app() {
	prepare()
	$if windows {
		C.witty_windows_attach_parent_console()
	}
	$if gcboehm ? {
		// Collect earlier during terminal output bursts so the app carries
		// less spare heap into idle time. Honor the collector's environment override.
		if os.getenv_opt('GC_FREE_SPACE_DIVISOR') == none {
			divisor := $if macos && app_runtime_ui2 ? { u32(24) } $else { u32(8) }
			C.GC_set_free_space_divisor(divisor)
		}
	}
}
