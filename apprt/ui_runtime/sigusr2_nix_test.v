@[has_globals]
module ui_runtime

import os
import time

$if !windows && !vinix ? {
	fn C.raise(sig int) int
	fn C.kill(pid int, sig int) int
}

__global g_sigusr2_test_wakes = chan bool{cap: 16}

fn sigusr2_test_wake_cb() {
	g_sigusr2_test_wakes <- true
}

fn drain_sigusr2_test_wakes() {
	for {
		select {
			_ := <-g_sigusr2_test_wakes {}
			else { break }
		}
	}
}

fn wait_for_sigusr2_wake(timeout time.Duration) bool {
	mut woke := false
	select {
		_ := <-g_sigusr2_test_wakes {
			woke = true
		}
		timeout {
			woke = false
		}
	}
	return woke
}

fn test_sigusr2_reload_signal_lifecycle() {
	$if !windows && !vinix ? {
		drain_sigusr2_test_wakes()
		assert start_reload_signal(sigusr2_test_wake_cb)
		defer {
			stop_reload_signal()
			drain_sigusr2_test_wakes()
		}

		// No pending reload before any SIGUSR2 arrives.
		assert !consume_reload_signal()

		// Raising SIGUSR2 wakes the watcher callback promptly and marks one pending reload.
		assert C.raise(C.SIGUSR2) == 0
		assert wait_for_sigusr2_wake(3 * time.second)
		assert consume_reload_signal()
		assert !consume_reload_signal()

		// A second SIGUSR2 via kill(getpid(), SIGUSR2) also wakes and resets cleanly.
		assert C.kill(os.getpid(), C.SIGUSR2) == 0
		assert wait_for_sigusr2_wake(3 * time.second)
		assert consume_reload_signal()
		assert !consume_reload_signal()

		// Stopping cleans up pipes/watcher and is safe to call more than once.
		stop_reload_signal()
		assert !consume_reload_signal()
		stop_reload_signal()
	}
}
