module main

import build_data
import help_strings
import os
import unicode

// The four host generators as one executable, selected by the name it runs under:
// one V compile instead of four. tools/props_unigen, tools/symbols_unigen,
// tools/helpgen and tools/build_data remain the standalone generators.
fn main() {
	name := os.file_name(os.args[0]).all_before_last('.exe')
	match name {
		'props-unigen' {
			gen := unicode.LutGenerator[unicode.Properties, unicode.PropsGeneratorContext]{}
			write_unicode_tables(gen.generate() or { fail(err) })
		}
		'symbols-unigen' {
			gen := unicode.LutGenerator[bool, unicode.SymbolsGeneratorContext]{}
			write_unicode_tables(gen.generate() or { fail(err) })
		}
		'helpgen' {
			mut stdout := os.stdout()
			help_strings.write_zig(mut stdout) or { fail(err) }
			if directory := os.getenv_opt('WITTY_HELP_RECORDS') {
				help_strings.write_records(directory) or { fail(err) }
			}
		}
		'witty-build-data' {
			action := build_data.detect_action(os.args) or { fail(err) }
			text := build_data.generate_build_data(action)
			mut stdout := os.stdout()
			stdout.write_full_buffer(text.str, uint(text.len)) or { fail(err) }
		}
		else {
			fail(error('unknown host tool ${name}'))
		}
	}
}

fn write_unicode_tables[T](tables T) {
	mut stdout := os.stdout()
	tables.write_zig(mut stdout) or { fail(err) }
	if path := os.getenv_opt('WITTY_UNICODE_BINARY') {
		unicode.write_table_binary(tables, path) or { fail(err) }
	}
}

@[noreturn]
fn fail(err IError) {
	eprintln(err)
	exit(1)
}
