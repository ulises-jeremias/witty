module build_support

import buildcfg
import os

pub struct Driver {
pub:
	cfg Config
}

// native_dir holds compiled native archives. Host-target builds use the
// shared `native` directory that host tools link; other targets (the second
// architecture of a universal build, iOS slices, cross builds) get their own
// so their archives never overwrite the host's.
pub fn (d Driver) native_dir() string {
	host := host_target()
	if d.cfg.target.arch == host.arch && d.cfg.target.os == host.os && d.cfg.target.abi == host.abi {
		return d.cache_path('native')
	}
	mut name := 'native-${d.cfg.target.arch}-${d.cfg.target.os}'
	if d.cfg.target.abi.len > 0 { name += '-${d.cfg.target.abi}' }
	return d.cache_path(name)
}

pub fn (d Driver) cache_path(parts ...string) string {
	mut path := os.join_path(d.cfg.root, '.witty-build')
	for part in parts { path = os.join_path(path, part) }
	return path
}

pub fn (d Driver) install_text(relative string, text string) ! {
	path := os.join_path(d.cfg.prefix, relative)
	os.mkdir_all(os.dir(path))!
	write_if_changed(path, text)!
}

// tool_output returns what a host generator prints for `action`. The output depends only
// on the generator, so it is kept until the generator is rebuilt.
fn (d Driver) tool_output(tool string, action string) !string {
	output := d.cache_path('resources', os.file_name(tool) + action.replace('+', '.') + '.out')
	if is_current(output, action) {
		return os.read_file(output)!
	}
	forget_record(output)
	text := checked_process(d.cfg.root, [tool, action])!
	os.mkdir_all(os.dir(output))!
	write_if_changed(output, text)!
	save_record(output, action, [tool])!
	return text
}

pub fn (d Driver) install_file(source string, relative string) ! {
	path := os.join_path(d.cfg.prefix, relative)
	os.mkdir_all(os.dir(path))!
	os.cp(source, path)!
}

// Compilers append .exe to Windows executables; host tools must be invoked
// by that name because absolute paths are not resolved further.
pub fn host_executable(name string) string {
	return $if windows { name + '.exe' } $else { name }
}

pub fn (d Driver) host_tool(name string, folder string) !string {
	if name in host_generators {
		return d.host_generator(name)
	}
	output, args := d.host_tool_command(name, folder)!
	d.cached_v_compile(args, output, map[string]string{}) or { return error('building ${name}: ${err}') }
	return output
}

// host_generators are the host tools that every install of the app runs. They compile
// as one executable, tools/host_tools, which each of their names links to.
const host_generators = ['props-unigen', 'symbols-unigen', 'helpgen', 'witty-build-data']

// prebuild_host_generators compiles the host generators, before their outputs are needed.
fn (d Driver) prebuild_host_generators() ! {
	d.host_generator(host_generators[0])!
}

// host_generator returns the path of a host generator: the compiled tools/host_tools,
// linked under the name of the generator it runs as.
fn (d Driver) host_generator(name string) !string {
	tools, args := d.host_tool_command('witty-host-tools', 'tools/host_tools')!
	d.cached_v_compile(args, tools, map[string]string{}) or { return error('building ${name}: ${err}') }
	output := d.cache_path('host', host_executable(name))
	$if windows {
		// Windows reports no inode numbers to tell a stale link from a current one.
		copy_if_changed(tools, output)!
	} $else {
		// A hard link: the executable reads its name from /proc/self/exe on Linux, which
		// resolves symbolic links. A rebuilt executable is a new file, linked again.
		tools_inode := (os.stat(tools)!).inode
		if !os.exists(output) || (os.stat(output) or { os.Stat{} }).inode != tools_inode {
			if os.exists(output) || os.is_link(output) { os.rm(output)! }
			os.link(tools, output)!
		}
	}
	return output
}

fn (d Driver) host_tool_command(name string, folder string) !(string, []string) {
	output := d.cache_path('host', host_executable(name))
	os.mkdir_all(os.dir(output))!
	// The source host generators do not initialize crash, SIMD, or gettext.
	mut args := [d.cfg.compiler, '-b', 'c', '-path', d.compiler_module_path()!, '-d', 'no_i18n']
	$if macos {
		// Some generators still link Breakpad through their imports.
		args << macos_bundled_gc_options
	}
	$if linux {
		// The generators are short-lived: V's bundled TinyCC compiles them faster than
		// Clang, without the garbage collector, which TinyCC does not compile.
		if os.is_executable(os.join_path(os.dir(os.real_path(d.cfg.compiler)), 'thirdparty', 'tcc',
			'tcc.exe')) {
			args << ['-cc', 'tcc', '-gc', 'none']
		}
	}
	args << compile_options(d.cfg.root, .debug, .exe, d.cfg.version)!
	args << ['-cflags', '-fno-omit-frame-pointer', '-cflags', '-funwind-tables',
		'-o', output, os.join_path(d.cfg.root, folder)]
	return output, args
}

pub fn (d Driver) install_tree(source string, relative string, excluded_extensions []string) ! {
	for entry in os.ls(source)! {
		path := os.join_path(source, entry)
		destination := os.join_path(relative, entry)
		if os.is_dir(path) { d.install_tree(path, destination, excluded_extensions)!; continue }
		if excluded_extensions.any(entry.ends_with(it)) { continue }
		d.install_file(path, destination)!
	}
}

// GhosttyResources.init: terminfo is compiled for every non-Windows install,
// regardless of whether the optional source/termcap artifacts were selected.
pub fn (d Driver) install_resources() ! {
	tool := d.host_tool('witty-build-data', 'tools/build_data')!
	info := d.tool_output(tool, '+terminfo')!
	share_dir := if d.cfg.target.os == 'freebsd' { 'site-terminfo' } else { 'terminfo' }
	source := d.cache_path('resources', 'witty.terminfo')
	os.mkdir_all(os.dir(source))!
	write_if_changed(source, info)!
	if d.cfg.emit_terminfo { d.install_file(source, 'share/${share_dir}/witty.terminfo')! }
	if d.cfg.target.os != 'windows' {
		if d.cfg.emit_termcap {
			cap := checked_process(d.cfg.root, ['infotocap', source])!
			d.install_text('share/${share_dir}/witty.termcap', cap)!
		}
		db := d.cache_path('resources', 'witty-terminfo', share_dir)
		os.mkdir_all(db)!
		if !is_current(db, 'tic') {
			forget_record(db)
			checked_process(d.cfg.root, ['tic', '-x', '-o', db, source])!
			save_record(db, 'tic', [source])!
		}
		// InstallDir drops aliases which are symlinks. Preserve them exactly as
		// the source's cp -R step does, including the directory nesting.
		os.mkdir_all(os.join_path(d.cfg.prefix, 'share', share_dir))!
		checked_process(d.cfg.root, ['cp', '-R', db, os.join_path(d.cfg.prefix, 'share')])!
	}
	d.install_tree(os.join_path(d.cfg.root, 'shell-integration'), 'share/witty/shell-integration', ['.md'])!
	if d.cfg.emit_themes {
		d.install_tree(os.join_path(d.cfg.root, 'build_assets', 'themes'), 'share/witty/themes', ['.md'])!
	}
	linux := d.cfg.target.os == 'linux'
	command := buildcfg.cli_command
	for action, destination in {
		'fish': 'share/fish/vendor_completions.d/${command}.fish'
		'zsh': 'share/zsh/site-functions/_${command}'
		'bash': 'share/bash-completion/completions/${command}.bash'
	} {
		d.install_text(destination, d.tool_output(tool, '+${action}')!)!
	}
	d.install_text('share/bat/syntaxes/witty.sublime-syntax', d.tool_output(tool, '+sublime')!)!
	for action, relative in {
		'vim-syntax': 'syntax/witty.vim'
		'vim-ftdetect': 'ftdetect/witty.vim'
		'vim-ftplugin': 'ftplugin/witty.vim'
		'vim-compiler': 'compiler/witty.vim'
	} {
		text := d.tool_output(tool, '+${action}')!
		for editor in ['share/vim/vimfiles', 'share/nvim/site'] { d.install_text('${editor}/${relative}', text)! }
	}
	if linux { d.install_linux_resources()! }
}

fn (d Driver) install_linux_resources() ! {
	debug := d.cfg.mode in [.debug, .release_safe]
	name := 'Witty${if debug { ' (Debug)' } else { '' }}'
	app_id := 'com.witty_terminal.witty${if debug { '-debug' } else { '' }}'
	templates := {
		'app.desktop.in': 'share/applications/${app_id}.desktop'
		'com.witty_terminal.witty.metainfo.xml.in': 'share/metainfo/${app_id}.metainfo.xml'
	}
	for source, destination in templates {
		text := os.read_file(os.join_path(d.cfg.root, 'build_assets', 'dist', 'linux', source))!
		d.install_text(destination, text.replace('@NAME@', name).replace('@APPID@', app_id)
			.replace('@EXECUTABLE@', os.join_path(d.cfg.prefix, 'bin', buildcfg.cli_command)))!
	}
	for source, destination in {
		'witty_dolphin.desktop': 'share/kio/servicemenus/com.witty_terminal.witty.desktop'
		'witty_nautilus.py': 'share/nautilus-python/extensions/witty.py'
	} { d.install_file(os.join_path(d.cfg.root, 'build_assets', 'dist', 'linux', source), destination)! }
	mut icons := {'16': '16x16', '32': '32x32', '128': '128x128', '256': '256x256', '512': '512x512'}
	if !d.cfg.flatpak { icons['1024'] = '1024x1024' }
	for source, size in icons {
		d.install_file(os.join_path(d.cfg.root, 'images', 'gnome', '${source}.png'),
			'share/icons/hicolor/${size}/apps/com.witty_terminal.witty.png')!
	}
	for source, size in {'32': '16x16@2'} {
		d.install_file(os.join_path(d.cfg.root, 'images', 'gnome', '${source}.png'),
			'share/icons/hicolor/${size}/apps/com.witty_terminal.witty.png')!
	}
}

pub fn (d Driver) install_docs() ! {
	if !d.cfg.emit_docs {
		if d.cfg.target.darwin() { d.install_text('share/man/.placeholder', 'emit-docs not true so no man pages')! }
		return
	}
	tool := d.host_tool('witty-docgen', 'tools/docgen')!
	for section in ['1', '5'] {
		text := checked_process(d.cfg.root, [tool, 'mdgen_witty_${section}'])!
		markdown := d.cache_path('docs', 'witty.${section}.md')
		os.mkdir_all(os.dir(markdown))!
		os.write_file(markdown, text)!
		d.install_file(markdown, 'share/witty/doc/witty.${section}.md')!
		for format in ['html', 'man'] {
			out := checked_process(d.cfg.root, ['pandoc', '--standalone', '--from', 'markdown', '--to', format, markdown])!
			d.install_text(if format == 'man' { 'share/man/man${section}/witty.${section}' }
				else { 'share/witty/doc/witty.${section}.html' }, out)!
		}
	}
}

pub fn (d Driver) install_webdata() ! {
	tool := d.host_tool('witty-webgen', 'tools/docgen')!
	for action in ['config', 'actions', 'commands'] {
		d.install_text('share/witty/webdata/${action}.mdx', checked_process(d.cfg.root, [tool, 'webgen_${action}'])!)!
	}
}
