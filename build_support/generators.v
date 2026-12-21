module build_support

import os

pub fn (d Driver) install_help_generator() ! {
	d.generate_help_strings()!
	d.install_file(d.cache_path('host', host_executable('helpgen')), 'bin/' + host_executable('helpgen'))!
}

pub fn (d Driver) generate_help_strings() !string {
	tool := d.host_tool('helpgen', 'tools/helpgen')!
	output := d.cache_path('generated', 'helpgen.zig')
	os.mkdir_all(os.dir(output))!
	// The generated help changes only with the generator.
	if is_current(output, tool) { return output }
	forget_record(output)
	write_if_changed(output, checked_process_env(d.cfg.root, [tool], {
		'WITTY_HELP_RECORDS': os.dir(output)
	}, false)!)!
	save_record(output, tool, [tool])!
	return output
}

pub fn (d Driver) generate_unicode_tables() ![]string {
	mut outputs := []string{}
	for name, folder in {'props-unigen': 'tools/props_unigen', 'symbols-unigen': 'tools/symbols_unigen'} {
		tool := d.host_tool(name, folder)!
		output := d.cache_path('generated', if name == 'props-unigen' { 'props.zig' } else { 'symbols.zig' })
		os.mkdir_all(os.dir(output))!
		outputs << output
		// A generator's output changes only with the generator.
		binary := output.all_before_last('.zig') + '.bin'
		if is_current(output, tool) && os.is_file(binary) { continue }
		forget_record(output)
		previous := os.read_bytes(binary) or { []u8{} }
		text := checked_process_env(d.cfg.root, [tool], {
			'WITTY_UNICODE_BINARY': binary + '.new'
		}, false)!
		write_if_changed(output, text)!
		data := os.read_bytes(binary + '.new')!
		os.rm(binary + '.new')!
		if data != previous { os.write_file_array(binary, data)! }
		save_record(output, tool, [tool])!
	}
	mut binary := os.read_bytes(d.cache_path('generated', 'props.bin'))!
	binary << os.read_bytes(d.cache_path('generated', 'symbols.bin'))!
	// The separate grapheme state-transition table is pinned generated data;
	// UnicodeTables.zig only regenerates properties and symbol lookups.
	grapheme := os.read_bytes(os.join_path(d.cfg.root, 'unicode', 'tables.bin'))!
	binary << grapheme[98846..]
	write_bytes_if_changed(d.cache_path('generated', 'unicode-tables.bin'), binary)!
	return outputs
}

pub fn (d Driver) install_unicode_generators() ! {
	d.generate_unicode_tables()!
	for name in ['props-unigen', 'symbols-unigen'] { d.install_file(d.cache_path('host', host_executable(name)), 'bin/' + host_executable(name))! }
}

// generated_files_are_pinned reports whether the generated files that the app and
// libwitty-vt embed, the Unicode tables and the help texts, are the pinned ones.
fn (d Driver) generated_files_are_pinned() bool {
	for generated, pinned in {
		'unicode-tables.bin':      'unicode/tables.bin'
		'keybind_action_help.txt': 'input/keybind_action_help.txt'
		'cli_action_help.txt':     'cli/cli_action_help.txt'
		'config_help.txt':         'configpkg/config_help.txt'
	} {
		a := os.read_bytes(d.cache_path('generated', generated)) or { return false }
		b := os.read_bytes(os.join_path(d.cfg.root, pinned)) or { return false }
		if a != b {
			if os.getenv('WITTY_BUILD_VERBOSE') != '' { eprintln('generated ${generated} differs from ${pinned}') }
			return false
		}
	}
	return true
}
