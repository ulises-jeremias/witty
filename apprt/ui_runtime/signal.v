@[has_globals]
module ui_runtime

pub type ReloadSignalWakeFn = fn ()

struct ReloadSignalState {
mut:
	watcher ?thread
}

__global g_reload_signal = ReloadSignalState{}

$if !windows && !vinix ? {
	#include "@VMODROOT/apprt/ui_runtime/signal_nix.h"

	fn C.witty_sigusr2_init() int
	fn C.witty_sigusr2_wait() int
	fn C.witty_sigusr2_stop()
	fn C.witty_sigusr2_cleanup()
	fn C.witty_sigusr2_take_pending() bool

	pub fn start_reload_signal(wake ReloadSignalWakeFn) bool {
		stop_reload_signal()
		if C.witty_sigusr2_init() != 0 {
			return false
		}
		g_reload_signal.watcher = spawn sigusr2_watcher(wake)
		return true
	}

	fn sigusr2_watcher(wake ReloadSignalWakeFn) {
		for {
			if C.witty_sigusr2_wait() != 1 {
				break
			}
			if wake != unsafe { nil } {
				wake()
			}
		}
	}

	pub fn stop_reload_signal() {
		C.witty_sigusr2_stop()
		if t := g_reload_signal.watcher {
			t.wait()
			g_reload_signal.watcher = none
		}
		C.witty_sigusr2_cleanup()
	}

	pub fn consume_reload_signal() bool {
		return C.witty_sigusr2_take_pending()
	}
} $else {
	pub fn start_reload_signal(_wake ReloadSignalWakeFn) bool {
		return false
	}

	pub fn stop_reload_signal() {}

	pub fn consume_reload_signal() bool {
		return false
	}
}
