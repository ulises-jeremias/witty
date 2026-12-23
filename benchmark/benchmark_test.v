module benchmark

import os
import terminal

struct BenchmarkTestState {
mut:
	setup_count    uint
	step_count     uint
	teardown_count uint
	fail_setup     bool
	fail_step      bool
}

fn benchmark_test_setup(ptr voidptr) ! {
	mut state := unsafe { &BenchmarkTestState(ptr) }
	state.setup_count++
	if state.fail_setup {
		return error('setup failure')
	}
}

fn benchmark_test_step(ptr voidptr) ! {
	mut state := unsafe { &BenchmarkTestState(ptr) }
	state.step_count++
	if state.fail_step {
		return error('step failure')
	}
}

fn benchmark_test_teardown(ptr voidptr) {
	mut state := unsafe { &BenchmarkTestState(ptr) }
	state.teardown_count++
}

fn test_benchmark_once_runs_lifecycle_and_reports_result() {
	mut state := BenchmarkTestState{}
	bench := Benchmark.init(voidptr(&state), VTable{
		step_fn:     benchmark_test_step
		setup_fn:    benchmark_test_setup
		teardown_fn: benchmark_test_teardown
	})
	result := bench.run(RunModeOnce{})!
	assert state.setup_count == 1
	assert state.step_count == 1
	assert state.teardown_count == 1
	assert result.iterations == 1
	assert result.duration >= 0
}

fn test_benchmark_duration_repeats_until_deadline() {
	mut state := BenchmarkTestState{}
	bench := Benchmark.init(voidptr(&state), VTable{
		step_fn: benchmark_test_step
	})
	result := bench.run(RunModeDuration{ nanoseconds: 1_000_000 })!
	assert result.iterations > 1
	assert result.duration >= 1_000_000
	assert state.step_count == result.iterations
}

fn test_benchmark_setup_failure_skips_step_and_teardown() {
	mut state := BenchmarkTestState{
		fail_setup: true
	}
	bench := Benchmark.init(voidptr(&state), VTable{
		step_fn:     benchmark_test_step
		setup_fn:    benchmark_test_setup
		teardown_fn: benchmark_test_teardown
	})
	bench.run(RunModeOnce{}) or {
		assert err.msg() == 'benchmark failed'
		assert state.setup_count == 1
		assert state.step_count == 0
		assert state.teardown_count == 0
		return
	}
	assert false
}

fn test_benchmark_step_failure_still_tears_down() {
	mut state := BenchmarkTestState{
		fail_step: true
	}
	bench := Benchmark.init(voidptr(&state), VTable{
		step_fn:     benchmark_test_step
		setup_fn:    benchmark_test_setup
		teardown_fn: benchmark_test_teardown
	})
	bench.run(RunModeOnce{}) or {
		assert err.msg() == 'benchmark failed'
		assert state.setup_count == 1
		assert state.step_count == 1
		assert state.teardown_count == 1
		return
	}
	assert false
}

fn test_benchmark_enum_layouts_and_source_order() {
	assert sizeof(Action) == 1
	mut action_index := 0
	$for value in Action.values {
		assert u8(value.value) == u8(action_index)
		action_index++
	}
	assert action_index == 7

	assert sizeof(CodepointWidthMode) == 1
	mut codepoint_width_index := 0
	$for value in CodepointWidthMode.values {
		assert u8(value.value) == u8(codepoint_width_index)
		codepoint_width_index++
	}
	assert codepoint_width_index == 4

	assert sizeof(GraphemeBreakMode) == 1
	mut grapheme_break_index := 0
	$for value in GraphemeBreakMode.values {
		assert u8(value.value) == u8(grapheme_break_index)
		grapheme_break_index++
	}
	assert grapheme_break_index == 2

	assert sizeof(IsSymbolMode) == 1
	mut is_symbol_index := 0
	$for value in IsSymbolMode.values {
		assert u8(value.value) == u8(is_symbol_index)
		is_symbol_index++
	}
	assert is_symbol_index == 2

	assert sizeof(ScreenCloneMode) == 1
	mut screen_clone_index := 0
	$for value in ScreenCloneMode.values {
		assert u8(value.value) == u8(screen_clone_index)
		screen_clone_index++
	}
	assert screen_clone_index == 3
}

fn test_parse_argument_string_matches_zig_general_iterator() {
	assert parse_argument_string('".\\..\\zig-cache\\build" "bin\\zig.exe" ".\\.." ".\\..\\zig-cache" "--help"') == [
		'.\\..\\zig-cache\\build',
		'bin\\zig.exe',
		'.\\..',
		'.\\..\\zig-cache',
		'--help',
	]
	assert parse_argument_string(' \'foo\' "bar"') == ["'foo'", 'bar']
	assert parse_argument_string('"" q ""') == ['', 'q', '']
	assert parse_argument_string('"u\\" v"') == ['u" v']
}

fn test_parse_action_covers_every_pinned_action() {
	assert (parse_action('codepoint-width') or { panic('missing action') }) == .codepoint_width
	assert (parse_action('grapheme-break') or { panic('missing action') }) == .grapheme_break
	assert (parse_action('screen-clone') or { panic('missing action') }) == .screen_clone
	assert (parse_action('terminal-parser') or { panic('missing action') }) == .terminal_parser
	assert (parse_action('terminal-stream') or { panic('missing action') }) == .terminal_stream
	assert (parse_action('is-symbol') or { panic('missing action') }) == .is_symbol
	assert (parse_action('osc-parser') or { panic('missing action') }) == .osc_parser
	assert parse_action('unknown') == none
}

fn test_data_file_preserves_optional_stdin_and_owned_file() {
	mut absent := data_file(none)!
	assert !absent.present
	mut empty := []u8{len: 1}
	assert absent.read(mut empty)! == 0

	mut stdin := data_file('-')!
	assert stdin.present
	// The source returns the actual stdin handle. Benchmark teardown owns the
	// returned handle and closes it; leave it open here for the test process.

	path := os.join_path(os.temp_dir(), 'witty-benchmark-data-file-${os.getpid()}')
	os.write_file(path, 'abc')!
	defer {
		os.rm(path) or {}
	}
	mut opened := data_file(path)!
	assert opened.present
	mut buf := []u8{len: 3}
	assert opened.read(mut buf)! == 3
	assert buf.bytestr() == 'abc'
	opened.close()
	assert !opened.present
}

fn test_no_data_benchmarks_run_once() {
	run_cli('codepoint-width', '')!
	run_cli('grapheme-break', '')!
	run_cli('terminal-parser', '')!
	run_cli('terminal-stream', '')!
	run_cli('is-symbol', '')!
	run_cli('osc-parser', '')!
}

fn test_main_action_retains_source_argument_variants() {
	assert Args(CliArgs{}) is CliArgs
	assert Args(StringArgs{}) is StringArgs
	main_action(.codepoint_width, StringArgs{
		value: '--mode=noop'
	})!
}

fn test_data_benchmarks_process_input() {
	path := os.join_path(os.temp_dir(), 'witty-benchmark-${os.getpid()}')
	os.write_file(path, 'hello 👩‍👩')!
	defer {
		os.rm(path) or {}
	}
	quoted := '"${path}"'
	$if windows {
		// wcwidth(3) is POSIX; the Windows step fails the benchmark.
		mut failed := false
		run_cli('codepoint-width', '--mode=wcwidth --data=${quoted}') or { failed = true }
		assert failed
	} $else {
		run_cli('codepoint-width', '--mode=wcwidth --data=${quoted}')!
	}
	run_cli('codepoint-width', '--mode=table --data=${quoted}')!
	run_cli('codepoint-width', '--mode=simd --data=${quoted}')!
	run_cli('grapheme-break', '--mode=noop --data=${quoted}')!
	run_cli('grapheme-break', '--data=${quoted}')!
	run_cli('terminal-parser', '--data=${quoted}')!
	run_cli('terminal-stream', '--terminal-rows=5 --terminal-cols=10 --data=${quoted}')!
	run_cli('is-symbol', '--mode=uucode --data=${quoted}')!
	run_cli('is-symbol', '--mode=table --data=${quoted}')!
	run_cli('screen-clone', '--mode=noop --terminal-rows=2 --terminal-cols=3 --data=${quoted}')!
	run_cli('screen-clone', '--mode=clone --terminal-rows=2 --terminal-cols=3')!
	run_cli('screen-clone', '--mode=render --terminal-rows=2 --terminal-cols=3')!
}

fn test_osc_parser_benchmark_processes_length_prefixed_input() {
	path := os.join_path(os.temp_dir(), 'witty-benchmark-osc-${os.getpid()}')
	mut data := []u8{len: int(sizeof(uint)) + 3}
	data[0] = 3
	data[int(sizeof(uint))] = `0`
	data[int(sizeof(uint)) + 1] = `;`
	data[int(sizeof(uint)) + 2] = `x`
	os.write_bytes(path, data)!
	defer {
		os.rm(path) or {}
	}
	run_cli('osc-parser', '--data="${path}"')!
}

fn test_osc_parser_benchmark_treats_truncated_input_as_eof() {
	path := os.join_path(os.temp_dir(), 'witty-benchmark-osc-truncated-${os.getpid()}')
	defer {
		os.rm(path) or {}
	}

	// Ghostty's buffered reader maps both a partial length prefix and a partial
	// payload to EndOfStream, which ends the benchmark step without failure.
	os.write_bytes(path, [u8(3)])!
	run_cli('osc-parser', '--data="${path}"')!

	mut data := []u8{len: int(sizeof(uint)) + 2}
	data[0] = 3
	data[int(sizeof(uint))] = `0`
	data[int(sizeof(uint)) + 1] = `;`
	os.write_bytes(path, data)!
	run_cli('osc-parser', '--data="${path}"')!
}

fn test_invalid_benchmark_input_fails() {
	mut failed := false
	run_cli('unknown', '') or {
		assert err.msg() == 'unknown action=unknown'
		failed = true
	}
	assert failed

	failed = false
	run_cli('codepoint-width', '--mode=unknown') or {
		// Option parsing happens before Benchmark.run, so it retains the CLI
		// parser's error instead of being normalized to BenchmarkFailed.
		assert err.msg() == 'invalid value'
		failed = true
	}
	assert failed
}

fn benchmark_cell_fg_rgb(t &terminal.Terminal, x u16, y u32) ?terminal.RGB {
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

fn test_terminal_stream_handler_processes_full_vt_workload() ! {
	mut ts := TerminalStream.create(TerminalStreamOptions{
		terminal_rows: 6
		terminal_cols: 32
	})!
	defer {
		ts.destroy()
	}

	// Exercise print, CR/LF, absolute cursor positioning, SGR 24-bit color,
	// line erase, and scroll up without dropping mutations.
	workload := concat_vt_workload()
	ts.stream.next_slice(workload)!

	assert ts.terminal.screens.active.cursor.x == 10
	assert ts.terminal.screens.active.cursor.y == 2
	assert ts.terminal.plain_string()! == '\nline2\nline3line4\n  OK!'
	assert ts.terminal.screens.active.dump_string_alloc(.screen)! == 'line0\n\nline2\nline3line4\n  OK!'
	rgb := benchmark_cell_fg_rgb(&ts.terminal, 2, 3) or {
		assert false, 'expected SGR RGB foreground color'
		return
	}
	assert rgb == terminal.RGB{
		r: 200
		g: 100
		b: 50
	}
}

fn concat_vt_workload() []u8 {
	return ('line0\r\nline1\r\nline2\r\nline3\r\n' +
		'\x1b[2;1H\x1b[K' +
		'\x1b[1S' +
		'\x1b[4;3H\x1b[38;2;200;100;50mOK!\x1b[0m\r' +
		'\x1b[3;6Hline4').bytes()
}

fn test_terminal_stream_parity_with_readonly_handler() ! {
	payload := ('alpha-beta-gamma\r\n' +
		'\x1b[38;2;12;34;56mcolored\x1b[0m\tcol\r\n' +
		'\x1b[1;7H\x1b[K\x1b[2;1Hrewritten\r\n' +
		'row3\r\nrow4\r\nrow5\r\nrow6\r\n' +
		'\x1b[2A\x1b[4Cjump').bytes()

	mut bench_stream := TerminalStream.create(TerminalStreamOptions{
		terminal_rows: 4
		terminal_cols: 24
	})!
	defer {
		bench_stream.destroy()
	}
	bench_stream.stream.next_slice(payload)!

	mut ref_term := terminal.Terminal.init(terminal.Options{
		rows: 4
		cols: 24
	})!
	defer {
		ref_term.deinit()
	}
	mut ref_stream := terminal.Stream.init_alloc[terminal.ReadonlyHandler](voidptr(1),
		terminal.ReadonlyHandler.init(mut ref_term))
	defer {
		ref_stream.deinit()
	}
	ref_stream.next_slice(payload)!

	assert bench_stream.terminal.screens.active.cursor.x == ref_term.screens.active.cursor.x
	assert bench_stream.terminal.screens.active.cursor.y == ref_term.screens.active.cursor.y
	assert bench_stream.terminal.plain_string()! == ref_term.plain_string()!
	assert bench_stream.terminal.screens.active.dump_string_alloc(.screen)! == ref_term.screens.active.dump_string_alloc(.screen)!
}
