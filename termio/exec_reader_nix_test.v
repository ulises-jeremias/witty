module termio

import configpkg
import renderer
import sync
import terminal
import time
import xev

struct BatchWakeupProbe {
mut:
	count int
}

fn batch_wakeup_probe(ud voidptr, _ &xev.Loop, _ &xev.Completion, r ?xev.ErrorKind) xev.CallbackAction {
	if _ := r {
		panic('unreachable')
	}
	mut probe := unsafe { &BatchWakeupProbe(ud) }
	probe.count++
	return .rearm
}

fn make_batch_nix_termio_opts(wakeup xev.Async) TermioOpts {
	return TermioOpts{
		size:             renderer.Size{
			screen: renderer.ScreenSize{ width: 640, height: 384 }
			cell:   renderer.CellSize{ width: 8, height: 16 }
		}
		full_config:      &configpkg.Config{}
		backend:          Backend{ exec: Exec.init(ExecConfig{}) or { panic(err) } }
		mailbox:          Mailbox.init_spsc() or { panic(err) }
		renderer_state:   &renderer.State{
			mutex: sync.new_mutex()
		}
		renderer_wakeup:  wakeup
		renderer_mailbox: renderer.Mailbox.create() or { panic(err) }
	}
}

fn read_cell_fg_rgb(t &terminal.Terminal, x u16, y u32) ?terminal.RGB {
	pin := t.screens.active.pages.pin(terminal.Point.new(.active, terminal.Coordinate{
		x: x
		y: y
	})) or { return none }
	cell := pin.row_and_cell().cell
	style := pin.style(cell)
	if style.fg_color is terminal.StyleColorRgb {
		return style.fg_color.rgb
	}
	return none
}

fn test_process_output_batch_coalesces_wakeup_and_handles_empty() ! {
	mut probe := BatchWakeupProbe{}
	mut loop := xev.Loop.init(xev.Options{})!
	defer {
		loop.deinit()
	}
	mut wakeup := xev.Async.init()!
	defer {
		wakeup.deinit()
	}
	c := &xev.Completion{}
	wakeup.wait(mut loop, c, &probe, batch_wakeup_probe)

	mut tio := Termio{}
	tio.init(make_batch_nix_termio_opts(wakeup))!
	defer {
		tio.deinit()
	}

	// Empty batch must be a no-op with zero renderer wakeups.
	tio.process_output_batch([]u8{})
	loop.run(.no_wait)!
	assert probe.count == 0

	// A >64 KiB batch must wake the renderer exactly once.
	mut payload := []u8{cap: 82 * 1024}
	line := 'batch-row-0123456789abcdef0123456789abcdef0123456789abcdef0123456\r\n'
	for payload.len < 80 * 1024 {
		payload << line.bytes()
	}
	payload << '\x1b[2J\x1b[1;1H\x1b[38;2;42;142;242mOK-é中🚀'.bytes()

	tio.process_output_batch(payload)
	loop.run(.no_wait)!
	assert probe.count == 1
	assert tio.terminal.plain_string()! == 'OK-é中🚀'
	rgb := read_cell_fg_rgb(&tio.terminal, 0, 0) or {
		assert false, 'expected 24-bit RGB foreground style'
		return
	}
	assert rgb == terminal.RGB{
		r: 42
		g: 142
		b: 242
	}
}

fn test_process_output_batch_preserves_split_utf8_and_csi_across_batches() ! {
	wakeup := xev.Async.init()!
	mut tio := Termio{}
	tio.init(make_batch_nix_termio_opts(wakeup))!
	defer {
		tio.deinit()
	}

	// Pad past 64 KiB, then split 2-byte, 3-byte, and 4-byte UTF-8 and a CSI
	// sequence across multiple process_output_batch boundaries.
	mut pad := []u8{cap: 66 * 1024}
	for pad.len < 65 * 1024 {
		pad << '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\r\n'.bytes()
	}
	pad << '\x1b[2J\x1b[1;1H'.bytes()
	// Start 2-byte 'é' (0xc3, 0xa9) at the end of batch 1.
	pad << u8(0xc3)

	tio.process_output_batch(pad)

	// Finish 'é', start 3-byte '中' (0xe4, 0xb8, 0xad), and start CSI SGR.
	tio.process_output_batch([u8(0xa9), 0xe4, 0xb8])
	tio.process_output_batch([u8(0xad), 0xf0, 0x9f])
	tio.process_output_batch([u8(0x9a), 0x80, 0x1b, `[`, `3`, `8`, `;`])
	tio.process_output_batch('2;12;34;56mX\x1b[2'.bytes())
	tio.process_output_batch(';5HY'.bytes())

	assert tio.terminal.plain_string()! == 'é中🚀X\n    Y'
	rgb := read_cell_fg_rgb(&tio.terminal, 5, 0) or {
		assert false, 'expected RGB style on X'
		return
	}
	assert rgb == terminal.RGB{
		r: 12
		g: 34
		b: 56
	}
}

fn pipe_write_all(fd int, data []u8) {
	mut sent := 0
	for sent < data.len {
		written := C.write(fd, unsafe { &u8(data.data) + sent }, uint(data.len - sent))
		if written > 0 {
			sent += int(written)
			continue
		}
		if written < 0 && C.errno == C.EINTR {
			continue
		}
		break
	}
}

fn build_multi_batch_stream_chunks() ([]u8, []string) {
	mut expected := []string{}
	mut raw := []u8{cap: 320 * 1024}
	// Exceed pty_batch_max_bytes (262,144 bytes) across numbered lines containing
	// multi-byte UTF-8 and SGR escapes so thread_main_posix drains multiple batches.
	for i in 0 .. 4600 {
		plain := 'L${i:04d}-é中🚀-0123456789abcdef0123456789abcdef0123456789abcdef'
		expected << plain
		raw << '\x1b[38;2;10;20;30m${plain}\x1b[0m\r\n'.bytes()
	}
	sentinel := 'END_OF_BATCH_STREAM'
	expected << sentinel
	raw << sentinel.bytes()
	return raw, expected
}

fn test_thread_main_posix_multi_batch_pipe_integrity() ! {
	$if !windows ? {
		wakeup := xev.Async.init()!
		mut tio := Termio{}
		tio.init(make_batch_nix_termio_opts(wakeup))!
		defer {
			tio.deinit()
		}

		mut data_pipe := [2]i32{}
		mut quit_pipe := [2]i32{}
		assert C.pipe(&data_pipe[0]) == 0
		assert C.pipe(&quit_pipe[0]) == 0

		raw, expected := build_multi_batch_stream_chunks()
		assert raw.len > pty_batch_max_bytes

		reader := spawn thread_main_posix(data_pipe[0], quit_pipe[0], &tio)
		writer := spawn fn (wfd int, payload []u8) {
			// Split writes at prime offsets so 64 KiB read boundaries, UTF-8
			// sequences, and CSI escapes all span write/read boundaries.
			mut offset := 0
			step := 1777
			for offset < payload.len {
				end := if offset + step < payload.len { offset + step } else { payload.len }
				pipe_write_all(wfd, payload[offset..end])
				offset = end
			}
			C.close(wfd)
		}(data_pipe[1], raw)

		writer.wait()

		// Wait until the final sentinel appears in the terminal, then always shut
		// down the reader thread cleanly before asserting or deiniting Termio.
		mut saw_sentinel := false
		deadline := time.now().add(30 * time.second)
		for time.now() < deadline {
			tio.renderer_state.mutex.lock()
			screen_text := tio.terminal.plain_string() or { '' }
			tio.renderer_state.mutex.unlock()
			if screen_text.contains('END_OF_BATCH_STREAM') {
				saw_sentinel = true
				break
			}
			time.sleep(25 * time.millisecond)
		}

		quit_byte := u8(1)
		_ = C.write(quit_pipe[1], &quit_byte, 1)
		reader.wait()
		C.close(data_pipe[0])
		C.close(quit_pipe[1])
		assert saw_sentinel

		tio.renderer_state.mutex.lock()
		full_dump := tio.terminal.screens.active.dump_string_alloc(.screen)!
		tio.renderer_state.mutex.unlock()
		lines := full_dump.split_into_lines()
		assert lines.len == expected.len
		for idx, want in expected {
			assert lines[idx] == want
		}
	}
}
