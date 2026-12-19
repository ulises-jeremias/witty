module native_libintl

import os

pub const gettext_version = '0.24'
pub const gettext_source_hash = 'N-V-__8AADcZkgn4cMhTUpIz6mShCKyqqB-NBtf_S2bHaTC-'

// This is the exact pkg/libintl/build.zig source list. The package supplies
// Darwin's libintl; other Ghostty targets use their selected system gettext.
pub const sources = [
	'bindtextdom.c', 'dcgettext.c', 'dcigettext.c', 'dcngettext.c', 'dgettext.c',
	'dngettext.c', 'explodename.c', 'finddomain.c', 'gettext.c', 'hash-string.c',
	'intl-compat.c', 'l10nflist.c', 'langprefs.c', 'loadmsgcat.c', 'localealias.c',
	'log.c', 'ngettext.c', 'plural-exp.c', 'plural.c', 'setlocale.c', 'textdomain.c',
	'version.c', 'compat.c', 'gnulib-lib/getlocalename_l-unsafe.c',
	'gnulib-lib/localename.c', 'gnulib-lib/localename-environ.c',
	'gnulib-lib/localename-unsafe.c', 'gnulib-lib/setlocale-lock.c',
	'gnulib-lib/setlocale_null.c', 'gnulib-lib/setlocale_null-unlocked.c',
]!

pub fn archive_path(repo_root string) string {
	return os.join_path(repo_root, '.witty-build', 'native', 'libintl.a')
}

// flags are the compiler flags of the sources, which are relative to source_root.
pub fn flags(repo_root string) []string {
	root := os.join_path(repo_root, 'thirdparty', 'libintl')
	return ['-DHAVE_CONFIG_H', '-DLOCALEDIR=""', '-I' + root, '-I' + os.join_path(root, 'src'),
		'-I' + os.join_path(root, 'src', 'gnulib-lib')]
}

pub fn source_root(repo_root string) string {
	return os.join_path(repo_root, 'thirdparty', 'libintl', 'src')
}

// native_dir is the archive directory; empty selects the host's .witty-build/native.
pub fn build(repo_root string, compiler string, compiler_args []string, native_dir string) !string {
	directory := if native_dir.len > 0 { native_dir } else { os.join_path(repo_root, '.witty-build', 'native') }
	output := os.join_path(directory, 'intl-objects')
	os.mkdir_all(output)!
	mut objects := []string{cap: sources.len}
	for source in sources {
		object := os.join_path(output, source.replace('/', '_') + '.o')
		mut args := compiler_args.clone()
		args << flags(repo_root)
		args << ['-c', os.join_path(source_root(repo_root), source), '-o', object]
		run(compiler, args)!
		objects << object
	}
	archive := os.join_path(directory, 'libintl.a')
	if os.exists(archive) { os.rm(archive)! }
	mut archive_args := ['rcs', archive]
	archive_args << objects
	run('ar', archive_args)!
	return archive
}

fn run(executable string, args []string) ! {
	mut process := os.new_process(executable)
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	output := process.stdout_slurp()
	errors := process.stderr_slurp()
	process.wait()
	code := process.code
	process.close()
	if code != 0 { return error('${executable} failed (${code}): ${output}${errors}') }
}
