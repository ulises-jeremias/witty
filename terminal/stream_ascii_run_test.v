module terminal

fn run_stream_slice_vs_byte(rows u16, cols u16, payload []u8) ! {
	mut slice_term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	defer { slice_term.deinit() }

	mut byte_term := Terminal.init(Options{
		rows: rows
		cols: cols
	})!
	defer { byte_term.deinit() }

	mut slice_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut slice_term))
	defer { slice_stream.deinit() }
	mut byte_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut byte_term))
	defer { byte_stream.deinit() }

	slice_stream.next_slice(payload)!
	for b in payload {
		byte_stream.next(b)!
	}

	assert slice_term.plain_string()! == byte_term.plain_string()!
	assert slice_term.screens.active.dump_string_alloc(.screen)! == byte_term.screens.active.dump_string_alloc(.screen)!
	assert slice_term.screens.active.cursor.x == byte_term.screens.active.cursor.x
	assert slice_term.screens.active.cursor.y == byte_term.screens.active.cursor.y
	assert slice_term.screens.active.cursor.pending_wrap == byte_term.screens.active.cursor.pending_wrap
	assert slice_term.previous_char == byte_term.previous_char

	for y in u32(0) .. u32(rows) {
		slice_pin := slice_term.screens.active.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		byte_pin := byte_term.screens.active.pages.pin(Point.new(.active, Coordinate{
			x: 0
			y: y
		})) or { continue }
		slice_row := slice_pin.row_and_cell().row
		byte_row := byte_pin.row_and_cell().row
		assert slice_row.header.wrap == byte_row.header.wrap
		assert slice_row.header.styled == byte_row.header.styled
		assert slice_row.header.grapheme == byte_row.header.grapheme
		assert slice_row.header.hyperlink == byte_row.header.hyperlink
		for x in u16(0) .. cols {
			sc_pin := slice_term.screens.active.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			bc_pin := byte_term.screens.active.pages.pin(Point.new(.active, Coordinate{
				x: x
				y: y
			})) or { continue }
			sc := sc_pin.row_and_cell().cell
			bc := bc_pin.row_and_cell().cell
			assert sc.content_tag == bc.content_tag
			assert sc.codepoint == bc.codepoint
			assert sc.wide == bc.wide
			assert sc.has_hyperlink == bc.has_hyperlink
			assert sc_pin.style(sc) == bc_pin.style(bc)
		}
	}
}

fn test_print_ascii_run_parity_wrap_sgr_margins_wide_grapheme_hyperlink_charset() ! {
	// 1. Wraparound, pending_wrap, and long multi-line ASCII runs.
	run_stream_slice_vs_byte(6, 12,
		'0123456789abcdef0123456789abcdef\r\nABCDEFGHIJKLmnop'.bytes())!

	// 2. SGR style transitions and overwriting styled/unstyled cells.
	run_stream_slice_vs_byte(5, 20,
		'\x1b[38;2;200;100;50mStyledRun12345\x1b[0m\x1b[1;1HOverwrittenRun\x1b[1;5H\x1b[48;5;42mColored'.bytes())!

	// 3. Left/right scrolling margins (DECSLRM).
	run_stream_slice_vs_byte(5, 16,
		'\x1b[?69h\x1b[3;10s\x1b[1;3Hmargin-wrap-test-run'.bytes())!

	// 4. Overwriting wide CJK chars and combining grapheme clusters.
	run_stream_slice_vs_byte(4, 16,
		'中文字体e\u0301rest\x1b[1;2HAsciiOverWideAndCluster'.bytes())!

	// 5. Active OSC 8 hyperlink and overwriting existing hyperlink row.
	run_stream_slice_vs_byte(4, 24,
		'\x1b]8;;https://example.com\x07LinkTextRun\x1b]8;;\x07\x1b[1;1HPlainOverwrite'.bytes())!

	// 6. DEC Special Graphics charset fallback.
	run_stream_slice_vs_byte(4, 16,
		'\x1b(0lqqqqqqqqk\x1b(Babcdef'.bytes())!
}
