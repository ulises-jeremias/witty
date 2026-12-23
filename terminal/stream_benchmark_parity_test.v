module terminal

fn test_stream_csi_fast_path_matches_byte_by_byte_parser() ! {
	payload := ('\x1b[38;2;10;20;30mcolor\x1b[mplain\r\n' +
		'second-line\x1b[;5Hjump\r\n' +
		'\x1b[38:2:44:55:66mcolon\x1b[0m\r\n' +
		'\x1b[?25lhidden\x1b[?25hshown\x1b[1K').bytes()

	mut slice_term := Terminal.init(Options{ cols: 40, rows: 8 })!
	defer {
		slice_term.deinit()
	}
	mut slice_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut slice_term))
	defer {
		slice_stream.deinit()
	}

	mut byte_term := Terminal.init(Options{ cols: 40, rows: 8 })!
	defer {
		byte_term.deinit()
	}
	mut byte_stream := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut byte_term))
	defer {
		byte_stream.deinit()
	}

	slice_stream.next_slice([]u8{})!
	slice_stream.next_slice(payload)!
	for b in payload {
		byte_stream.next(b)!
	}

	assert slice_term.screens.active.cursor.x == byte_term.screens.active.cursor.x
	assert slice_term.screens.active.cursor.y == byte_term.screens.active.cursor.y
	assert slice_term.modes.get(.cursor_visible) == byte_term.modes.get(.cursor_visible)
	assert slice_term.plain_string()! == byte_term.plain_string()!

	slice_pin := slice_term.screens.active.pages.pin(Point.new(.active, Coordinate{
		x: 0
		y: 1
	})) or {
		assert false, 'missing colon SGR cell'
		return
	}
	byte_pin := byte_term.screens.active.pages.pin(Point.new(.active, Coordinate{
		x: 0
		y: 1
	})) or {
		assert false, 'missing byte colon SGR cell'
		return
	}
	slice_style := slice_pin.style(slice_pin.row_and_cell().cell)
	byte_style := byte_pin.style(byte_pin.row_and_cell().cell)
	assert slice_style.fg_color == byte_style.fg_color
	assert slice_style.fg_color is StyleColorRgb
	if slice_style.fg_color is StyleColorRgb {
		assert slice_style.fg_color.rgb == RGB{
			r: 44
			g: 55
			b: 66
		}
	}
}

fn test_stream_trailing_escape_and_scratch_reuse_across_slices() ! {
	mut t := Terminal.init(Options{ cols: 40, rows: 8 })!
	defer {
		t.deinit()
	}
	mut s := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut t))
	defer {
		s.deinit()
	}

	// Trailing ESC at end of a >4096 byte slice must carry cleanly into the next slice.
	chunk1 := ('x'.repeat(5000) + '\x1b[2J\x1b[1;1Hstart\x1b').bytes()
	chunk2 := '[31mred\x1b[0m'.bytes()

	s.next_slice(chunk1)!
	s.next_slice([]u8{})!
	s.next_slice(chunk2)!

	assert t.plain_string()! == 'startred'
	assert t.screens.active.cursor.x == 8
	assert t.screens.active.cursor.y == 0
}
