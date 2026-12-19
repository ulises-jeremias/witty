module build_support

import crypto.sha256
import os

// Incremental builds skip a step when its output exists and a record written after the
// step's last run still matches: the same command, and every input with the same
// modification time and size. Unlike comparing the times of inputs and outputs, records
// do not depend on timestamp resolution: steps that finish within the same second as
// their inputs were written remain current. Generated files are rewritten only when their
// content changes, so unchanged outputs keep their records valid downstream.

fn record_path(output string) string {
	return output + '.record'
}

fn input_signature(path string) string {
	if !os.exists(path) { return '- - ${path}' }
	return '${os.file_last_mod_unix(path)} ${os.file_size(path)} ${path}'
}

// is_current reports whether output exists and its record matches command and the
// recorded inputs as they are now.
fn is_current(output string, command string) bool {
	if !os.exists(output) { return false }
	text := os.read_file(record_path(output)) or { return false }
	lines := text.split_into_lines()
	if lines.len == 0 || lines[0] != sha256.hexhash(command) { return false }
	for line in lines[1..] {
		fields := line.split_nth(' ', 3)
		if fields.len != 3 || input_signature(fields[2]) != line { return false }
	}
	return true
}

// save_record records that output was produced by command from inputs.
fn save_record(output string, command string, inputs []string) ! {
	mut lines := [sha256.hexhash(command)]
	mut seen := map[string]bool{}
	for input in inputs {
		if input.len == 0 || input in seen { continue }
		seen[input] = true
		lines << input_signature(input)
	}
	os.write_file(record_path(output), lines.join('\n') + '\n')!
}

// record_inputs lists the inputs that the record of output names.
fn record_inputs(output string) []string {
	text := os.read_file(record_path(output)) or { return [] }
	mut inputs := []string{}
	for line in text.split_into_lines()[1..] {
		fields := line.split_nth(' ', 3)
		if fields.len == 3 { inputs << fields[2] }
	}
	return inputs
}

// forget_record makes output stale until a successful run records it again.
fn forget_record(output string) {
	os.rm(record_path(output)) or {}
}

// write_if_changed writes text to path unless the file already holds it.
pub fn write_if_changed(path string, text string) ! {
	if os.is_file(path) {
		if current := os.read_file(path) {
			if current == text { return }
		}
	}
	os.write_file(path, text)!
}

// write_bytes_if_changed writes data to path unless the file already holds it.
pub fn write_bytes_if_changed(path string, data []u8) ! {
	if os.is_file(path) {
		if current := os.read_bytes(path) {
			if current == data { return }
		}
	}
	os.write_file_array(path, data)!
}

// copy_if_changed copies source to destination unless both already hold the same bytes.
pub fn copy_if_changed(source string, destination string) ! {
	if os.is_file(destination) && os.file_size(source) == os.file_size(destination) {
		if os.read_bytes(source)! == os.read_bytes(destination)! { return }
	}
	os.cp(source, destination)!
}

// depfile_inputs parses the Make rule that a compiler writes with -MMD:
// `target: input input \`.
fn depfile_inputs(text string) []string {
	colon := text.index(': ') or { return [] }
	body := text[colon + 2..].replace('\\\r\n', ' ').replace('\\\n', ' ').replace('\\ ', '\x01')
	return body.fields().map(it.replace('\x01', ' ').replace('$$', '$'))
}

// cached_v_compile runs a V compile of output unless nothing it read has changed since
// its last run. V's -dump-files lists the V sources and C headers of a compile; the other
// files in the directories of the project's own sources (C bridges, embedded data) count
// as inputs too, as does the compiler. It reports whether it compiled.
fn (d Driver) cached_v_compile(args []string, output string, environment map[string]string) !bool {
	// V also reads VFLAGS from the environment.
	vflags := environment['VFLAGS'] or { os.getenv('VFLAGS') }
	command := args.join('\n') + '\nVFLAGS=${vflags}\n' + environment.keys().map('${it}=${environment[it]}').join('\n')
	if is_current(output, command) { return false }
	forget_record(output)
	files := output + '.files'
	mut dumped := args.clone()
	dumped.insert(1, ['-dump-files', files])
	checked_process_env(d.cfg.root, dumped, environment, false)!
	mut inputs := [resolve_executable(args[0])!]
	mut directories := map[string]bool{}
	root := d.cfg.root + os.path_separator
	cache := d.cache_path() + os.path_separator
	for file in (os.read_file(files) or { '' }).split_into_lines() {
		if file.len == 0 { continue }
		inputs << file
		directory := os.dir(file)
		if file.starts_with(root) && !file.starts_with(cache) && directory !in directories {
			directories[directory] = true
			// The directory's own time changes when files are added or removed.
			inputs << directory
			for entry in os.ls(directory) or { [] } {
				path := os.join_path(directory, entry)
				if os.is_file(path) && !entry.ends_with('_test.v') { inputs << path }
			}
		}
	}
	os.rm(files) or {}
	save_record(output, command, inputs)!
	return true
}
