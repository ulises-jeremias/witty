module termio

import crash
import internal_os
import log
import os
import pty

pub const pty_read_buf_size = 65536
pub const pty_batch_max_bytes = 262144

fn spawn_reader(fd pty.Fd, quit internal_os.PipeFd, io &Termio) thread {
	return spawn thread_main_posix(fd, quit, io)
}

pub fn thread_main_posix(fd int, quit int, io &Termio) {
	// Always close our end of the pipe when we exit.
	defer {
		C.close(quit)
	}

	$if macos || ios {
		internal_os.set_thread_name('io-reader')
	}

	has_crash_state := io != unsafe { nil }
	if has_crash_state {
		crash.set_thread_state(crash.ThreadState{
			kind:    .io
			surface: io.surface_mailbox.surface
		})
	}
	defer {
		if has_crash_state {
			crash.clear_thread_state()
		}
	}

	// Take a mutable alias to the Termio so we can call process_output_batch.
	mut tio := unsafe { io }

	// Set the fd to non-blocking so we can try to read in a tight loop
	// and only fall back to poll when there's no data.
	flags := C.fcntl(fd, f_getfl, 0)
	if flags >= 0 {
		if C.fcntl(fd, f_setfl, flags | o_nonblock) < 0 {
			log.warn('read thread failed to set flags err=${os.posix_get_error_msg(C.errno)}')
			log.warn("this isn't a fatal error, but may cause performance issues")
		}
	} else {
		log.warn('read thread failed to get flags err=${os.posix_get_error_msg(C.errno)}')
		log.warn("this isn't a fatal error, but may cause performance issues")
	}

	// Build up the list of fds we're going to poll. We watch for data
	// on the pty fd and our quit notification pipe.
	mut pollfds := [2]PollFd{}
	pollfds[0] = PollFd{
		fd:      i32(fd)
		events:  pollin
		revents: 0
	}
	pollfds[1] = PollFd{
		fd:      i32(quit)
		events:  pollin
		revents: 0
	}

	mut buf := [pty_read_buf_size]u8{}
	mut batch := []u8{cap: pty_batch_max_bytes}
	mut saw_eof := false
	for {
		// Inner loop: drain all non-blocking bytes up to pty_batch_max_bytes
		// before acquiring renderer_state.mutex and waking the renderer once.
		for {
			batch.clear()
			mut eof := false
			for batch.len < pty_batch_max_bytes {
				remaining := pty_batch_max_bytes - batch.len
				chunk_limit := if remaining < pty_read_buf_size {
					remaining
				} else {
					pty_read_buf_size
				}
				n := C.witty_read_retry(fd, &buf[0], uint(chunk_limit))
				if n < 0 {
					match C.witty_read_error_kind() {
						// No more data, flush any buffered bytes and fall back to poll.
						1 {
							break
						}
						// The pty is closed. Flush buffered bytes and shut down cleanly.
						2 {
							if tio != unsafe { nil } && batch.len > 0 {
								tio.process_output_batch(batch)
							}
							log.info('io reader exiting')
							return
						}
						// The pinned implementation treats all other read errors as
						// unreachable because continuing would hide an IO failure.
						else {
							log.error('io reader error err=${os.posix_get_error_msg(C.errno)}')
							panic('unexpected pty read error')
						}
					}
				}
				if n == 0 {
					// EOF - this happens on macOS when the child process dies.
					eof = true
					saw_eof = true
					break
				}
				saw_eof = false
				if tio != unsafe { nil } {
					unsafe {
						batch.push_many(&buf[0], int(n))
					}
				}
			}

			if tio != unsafe { nil } && batch.len > 0 {
				tio.process_output_batch(batch)
			}

			if eof {
				break
			}
			if batch.len >= pty_batch_max_bytes {
				// Check quit pipe between full batches so continuous output floods
				// still exit promptly when the surface closes.
				pollfds[1].revents = 0
				if C.witty_posix_poll(&pollfds[1], u32(1), 0) > 0
					&& (pollfds[1].revents & pollin) != 0 {
					log.info('read thread got quit signal')
					return
				}
				continue
			}
			break
		}

		// Wait for data using poll with infinite timeout (-1).
		pollfds[0].revents = 0
		pollfds[1].revents = 0
		poll_result := C.witty_posix_poll(&pollfds[0], u32(2), -1)
		if poll_result < 0 {
			errno := C.errno
			if errno == C.EINTR {
				continue
			}
			log.warn('poll failed on read thread, exiting early err=${os.posix_get_error_msg(errno)}')
			return
		}

		// If our quit fd is readable, we're done.
		if pollfds[1].revents & pollin != 0 {
			log.info('read thread got quit signal')
			return
		}

		// If the pty fd has HUP, exit only after confirming no readable/unread
		// bytes remain in the kernel buffer (macOS sets POLLHUP alongside unread data).
		if pollfds[0].revents & pollhup != 0 {
			if saw_eof {
				log.info('pty fd closed, read thread exiting')
				return
			}
			if (pollfds[0].revents & pollin) == 0 {
				for {
					batch.clear()
					mut drained := false
					for batch.len < pty_batch_max_bytes {
						remaining := pty_batch_max_bytes - batch.len
						chunk_limit := if remaining < pty_read_buf_size {
							remaining
						} else {
							pty_read_buf_size
						}
						n := C.witty_read_retry(fd, &buf[0], uint(chunk_limit))
						if n <= 0 {
							drained = true
							break
						}
						if tio != unsafe { nil } {
							unsafe {
								batch.push_many(&buf[0], int(n))
							}
						}
					}
					if tio != unsafe { nil } && batch.len > 0 {
						tio.process_output_batch(batch)
					}
					if drained {
						break
					}
				}
				log.info('pty fd closed, read thread exiting')
				return
			}
		}
	}
}
