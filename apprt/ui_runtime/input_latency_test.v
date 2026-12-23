module ui_runtime

import apprt
import buildcfg
import configpkg
import core
import datastruct
import gg
import input
import math
import renderer
import sync
import terminal
import ui
import xev

struct InputLatencyHarness {
mut:
	core_app         &core.App
	rt_app           &apprt.RuntimeApp
	term             terminal.Terminal
	renderer_mailbox &datastruct.BlockingQueue[renderer.RendererMessage]
	renderer_wakeup  xev.Async
	derived          core.DerivedConfig
	surf             core.Surface
	pane             &Pane
	app              &App
	prev_app         &App
	msg_cursor       int
}

struct NonTextKeyCase {
	code gg.KeyCode
	mods input.Mods
	want bool
}

struct ImmediateKeyDispatchCase {
	code      gg.KeyCode
	modifiers u32
	want      string
}

fn new_input_latency_harness() !&InputLatencyHarness {
	core_app := &core.App{
		mailbox: core.MailboxQueue.create()!
	}
	rt_app := &apprt.RuntimeApp{
		config: configpkg.Config.default_config()
	}
	mut term := terminal.Terminal.init(terminal.Options{
		cols: 80
		rows: 24
	})!
	renderer_mailbox := renderer.Mailbox.create()!
	renderer_wakeup := xev.Async.init()!
	mut derived := core.DerivedConfig.from_config(&rt_app.config)!
	derived.macos_option_as_alt = .true_

	mut h := &InputLatencyHarness{
		core_app:         core_app
		rt_app:           rt_app
		term:             term
		renderer_mailbox: renderer_mailbox
		renderer_wakeup:  renderer_wakeup
		derived:          derived
		pane:             unsafe { nil }
		app:              unsafe { nil }
		prev_app:         g_app
	}
	h.surf = core.Surface{
		app:             h.core_app
		rt_app:          h.rt_app
		rt_surface:      &apprt.RuntimeSurface{}
		config:          h.derived
		size:            renderer.Size{
			screen: renderer.ScreenSize{ width: 800, height: 480 }
			cell:   renderer.CellSize{ width: 10, height: 20 }
		}
		renderer_state:  core.RendererState{
			mutex:     sync.new_mutex()
			terminal_: &h.term
		}
		renderer_thread: renderer.RendererThread{
			mailbox: h.renderer_mailbox
			wakeup:  h.renderer_wakeup
		}
	}
	h.pane = &Pane{
		id:      1
		surface: &h.surf
		host:    &apprt.RuntimeSurface{
			content_scale: apprt.ContentScale{ x: 1.0, y: 1.0 }
		}
		frame:   ui.rect(0, 0, 800, 480)
	}
	tree := datastruct.SplitTree.new[Pane](h.pane)
	h.app = &App{
		core:       h.core_app
		runtime:    h.rt_app
		tabs:       [
			Tab{
				id:     1
				tree:   tree
				active: datastruct.handle_root
			},
		]
		active_tab: 0
		ready:      true
	}
	g_app = h.app
	return h
}

fn (mut h InputLatencyHarness) close() {
	g_app = h.prev_app
	for mut tab in h.app.tabs {
		tab.tree.free()
	}
	h.derived.deinit()
	h.renderer_wakeup.deinit()
	h.renderer_mailbox.destroy()
	h.term.deinit()
	h.core_app.mailbox.destroy()
}

fn (mut h InputLatencyHarness) pop_written_bytes() ?string {
	if h.msg_cursor >= h.surf.io.messages.len {
		return none
	}
	msg := h.surf.io.messages[h.msg_cursor]
	h.msg_cursor++
	return msg.write_slice().bytestr()
}

fn test_is_non_text_key_table() {
	$if !vinix ? {
		no_mods := input.Mods{}
		ctrl_mods := input.Mods.from_int(2)
		shift_mods := input.Mods.from_int(1)
		alt_mods := input.Mods.from_int(4)
		super_mods := input.Mods.from_int(8)
		ctrl_alt_mods := input.Mods.from_int(6)

		cases := [
			// Non-text control, navigation, and function keys must dispatch immediately.
			NonTextKeyCase{ code: .enter, mods: no_mods, want: true },
			NonTextKeyCase{ code: .backspace, mods: no_mods, want: true },
			NonTextKeyCase{ code: .tab, mods: no_mods, want: true },
			NonTextKeyCase{ code: .escape, mods: no_mods, want: true },
			NonTextKeyCase{ code: .up, mods: no_mods, want: true },
			NonTextKeyCase{ code: .down, mods: no_mods, want: true },
			NonTextKeyCase{ code: .left, mods: no_mods, want: true },
			NonTextKeyCase{ code: .right, mods: no_mods, want: true },
			NonTextKeyCase{ code: .f1, mods: no_mods, want: true },
			NonTextKeyCase{ code: .f12, mods: no_mods, want: true },
			NonTextKeyCase{ code: .insert, mods: no_mods, want: true },
			NonTextKeyCase{ code: .delete, mods: no_mods, want: true },
			NonTextKeyCase{ code: .home, mods: no_mods, want: true },
			NonTextKeyCase{ code: .end, mods: no_mods, want: true },
			NonTextKeyCase{ code: .page_up, mods: no_mods, want: true },
			NonTextKeyCase{ code: .page_down, mods: no_mods, want: true },
			NonTextKeyCase{ code: .left_control, mods: no_mods, want: true },
			// Ctrl and Super chords must never wait for a .char event.
			NonTextKeyCase{ code: .c, mods: ctrl_mods, want: true },
			NonTextKeyCase{ code: .k, mods: super_mods, want: true },
			// Printable keys pair with .char unless Ctrl or Super is held.
			NonTextKeyCase{ code: .a, mods: no_mods, want: false },
			NonTextKeyCase{ code: .a, mods: shift_mods, want: false },
			NonTextKeyCase{ code: .a, mods: alt_mods, want: false },
			NonTextKeyCase{ code: .a, mods: ctrl_alt_mods, want: false },
			NonTextKeyCase{ code: ._0, mods: no_mods, want: false },
			NonTextKeyCase{ code: .space, mods: no_mods, want: false },
		]
		for case in cases {
			assert is_non_text_key(case.code, case.mods) == case.want
		}
	}
}

fn test_dispatch_window_event_dispatches_non_text_keys_immediately() ! {
	$if !vinix ? {
		mut h := new_input_latency_harness()!
		defer {
			h.close()
		}

		cases := [
			ImmediateKeyDispatchCase{ code: .enter, modifiers: 0, want: '\r' },
			ImmediateKeyDispatchCase{ code: .backspace, modifiers: 0, want: '\x7f' },
			ImmediateKeyDispatchCase{ code: .tab, modifiers: 0, want: '\t' },
			ImmediateKeyDispatchCase{ code: .escape, modifiers: 0, want: '\x1b' },
			ImmediateKeyDispatchCase{ code: .up, modifiers: 0, want: '\x1b[A' },
			ImmediateKeyDispatchCase{ code: .f1, modifiers: 0, want: '\x1bOP' },
			ImmediateKeyDispatchCase{ code: .c, modifiers: u32(gg.Modifier.ctrl), want: '\x03' },
		]
		for case in cases {
			ev := gg.Event{
				typ:       .key_down
				key_code:  case.code
				modifiers: case.modifiers
			}
			assert dispatch_window_event(&ev)
			assert h.app.pending_key == none
			written := h.pop_written_bytes() or {
				assert false, 'expected immediate PTY write for ${case.code}'
				return
			}
			assert written == case.want
		}
	}
}

fn test_dispatch_window_event_pairs_printable_key_and_flushes_pending_key() ! {
	$if !vinix ? {
		mut h := new_input_latency_harness()!
		defer {
			h.close()
		}

		// Printable key_down stages pending_key and awaits its paired .char event.
		down_a := gg.Event{
			typ:      .key_down
			key_code: .a
		}
		assert dispatch_window_event(&down_a)
		assert h.app.pending_key != none
		assert h.pop_written_bytes() == none

		char_a := gg.Event{
			typ:       .char
			char_code: u32(`a`)
		}
		assert dispatch_window_event(&char_a)
		assert h.app.pending_key == none
		assert (h.pop_written_bytes() or { '' }) == 'a'

		// Explicit flush_pending_key delivers composed UTF-8 text immediately.
		down_b := gg.Event{
			typ:      .key_down
			key_code: .b
		}
		assert dispatch_window_event(&down_b)
		assert h.app.pending_key != none
		h.app.flush_pending_key('é')
		assert h.app.pending_key == none
		assert (h.pop_written_bytes() or { '' }) == 'é'

		// Any subsequent non-.char window event flushes an unpaired pending_key.
		down_c := gg.Event{
			typ:       .key_down
			key_code:  .c
			modifiers: u32(gg.Modifier.alt)
		}
		assert dispatch_window_event(&down_c)
		assert h.app.pending_key != none
		assert h.pop_written_bytes() == none
		up_c := gg.Event{
			typ:       .key_up
			key_code:  .c
			modifiers: u32(gg.Modifier.alt)
		}
		assert dispatch_window_event(&up_c)
		assert h.app.pending_key == none
		assert (h.pop_written_bytes() or { '' }) == '\x1bc'
	}
}

fn test_scroll_mods_and_scale_scroll_deltas() {
	coarse := scroll_mods_from_deltas(0.0, 3.0)
	assert !coarse.precision()
	dx_c, dy_c := scale_scroll_deltas(0.0, 3.0, coarse)
	assert dx_c == 0.0
	assert dy_c == 3.0

	precise := scroll_mods_from_deltas(0.25, -1.5)
	assert precise.precision()
	dx_p, dy_p := scale_scroll_deltas(0.25, -1.5, precise)
	assert math.abs(dx_p - 2.5) < 1e-9
	assert math.abs(dy_p - (-15.0)) < 1e-9
}

fn test_scrollbar_row_for_y_clamps_and_maps() {
	pane := Pane{
		id:        1
		surface:   unsafe { nil }
		host:      unsafe { nil }
		frame:     ui.rect(0, 10, 800, 200)
		scrollbar: terminal.Scrollbar{
			total:  200
			offset: 0
			len:    20
		}
	}
	// thumb_height = max(12, 200 * 20 / 200) = 20; track_span = 180; max_offset = 180.
	assert scrollbar_row_for_y(&pane, 0) == 0
	assert scrollbar_row_for_y(&pane, 10) == 0
	assert scrollbar_row_for_y(&pane, 100) == 90
	assert scrollbar_row_for_y(&pane, 190) == 180
	assert scrollbar_row_for_y(&pane, 500) == 180

	no_scroll := Pane{
		id:        2
		surface:   unsafe { nil }
		host:      unsafe { nil }
		frame:     ui.rect(0, 0, 800, 200)
		scrollbar: terminal.Scrollbar{
			total:  20
			offset: 0
			len:    20
		}
	}
	assert scrollbar_row_for_y(&no_scroll, 100) == 0
}

fn test_update_preedit_toggles_pane_and_surface_state() ! {
	mut h := new_input_latency_harness()!
	defer {
		h.close()
	}

	// Clearing preedit when none is active must be a no-op.
	h.app.update_preedit(none)
	assert !h.pane.has_preedit
	assert h.surf.renderer_state.preedit == none

	// Active preedit populates codepoints on Surface and marks pane.has_preedit.
	h.app.update_preedit('かな')
	assert h.pane.has_preedit
	preedit := h.surf.renderer_state.preedit or {
		assert false, 'expected active preedit on surface'
		return
	}
	assert preedit.codepoints.len == 2
	assert preedit.codepoints[0].codepoint == u32(`か`)
	assert preedit.codepoints[1].codepoint == u32(`な`)

	// Clearing preedit resets both pane and Surface state.
	h.app.update_preedit(none)
	assert !h.pane.has_preedit
	assert h.surf.renderer_state.preedit == none
}

fn test_sanitize_render_scale_bounds_and_invalid_inputs() {
	$if !vinix ? {
		assert sanitize_render_scale(0.1) == 0.5
		assert sanitize_render_scale(1.0) == 1.0
		assert sanitize_render_scale(1.75) == 1.75
		assert sanitize_render_scale(12.0) == 8.0

		zero_fallback := sanitize_render_scale(0.0)
		assert zero_fallback >= 0.5 && zero_fallback <= 8.0

		neg_fallback := sanitize_render_scale(-2.0)
		assert neg_fallback >= 0.5 && neg_fallback <= 8.0

		nan_fallback := sanitize_render_scale(math.nan())
		assert !math.is_nan(nan_fallback) && nan_fallback >= 0.5 && nan_fallback <= 8.0
	}
}

fn test_default_window_class_matches_platform() {
	debug := buildcfg.mode_string in ['Debug', 'ReleaseSafe']
	$if linux {
		expected := if debug { 'com.witty_terminal.witty-debug' } else { 'com.witty_terminal.witty' }
		assert default_window_class() == expected
	} $else {
		expected := if debug { 'com.alexander.witty-debug' } else { 'com.alexander.witty' }
		assert default_window_class() == expected
	}
}
