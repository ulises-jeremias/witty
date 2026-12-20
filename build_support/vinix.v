module build_support

import os

// Stage the compositor's hosted UI backend alongside the same pinned UI
// sources used by the desktop builds. The other UI cache remains untouched.
fn (d Driver) prepare_vinix_ui() ! {
	root := os.getenv_opt('WITTY_VINIX_SOURCE') or { os.join_path(d.cfg.root, '..', 'vinix') }
	tools := os.join_path(os.real_path(root), 'desktop', 'tools')
	stage := os.join_path(tools, 'stage_ui')
	if !os.is_file(stage) {
		return error('set WITTY_VINIX_SOURCE to a Vinix checkout with desktop/tools/stage_ui')
	}
	checked_process(d.cfg.root, ['bash', '.github/scripts/install-ui.sh'])!
	upstream := d.cache_path('ui-modules', 'ui')
	modules := d.vinix_module_dir()
	destination := os.join_path(modules, 'ui')
	os.mkdir_all(os.dir(destination))!
	checked_process_env(d.cfg.root, [stage, destination, upstream,
		os.join_path(tools, 'ui_vinix_backend.v')], {
		'V': d.cfg.compiler
	}, false)!

	assets := os.join_path(d.cfg.root, 'build_assets', 'vinix')
	checked_process(destination, ['patch', '-f', '-p1', '-i', os.join_path(assets, 'ui-hosted.patch')])!
	os.cp(os.join_path(assets, 'ui_callbacks.v.in'),
		os.join_path(destination, 'core', 'witty_vinix_callbacks.v'))!
	// The upstream Linux clipboard launches Wayland/X11 clients. Hosted UI
	// keeps local clipboard text until the compositor exposes a UI service.
	clipboard := os.join_path(destination, 'core', 'clipboard_nix.v')
	os.rm(clipboard)!
	os.cp(os.join_path(assets, 'ui_clipboard.v.in'), clipboard)!
	d.stage_vinix_graphics(modules)!
	os.cp(os.join_path(upstream, '.witty-ui'), os.join_path(destination, '.witty-ui'))!
}

pub fn (d Driver) check_vinix() ! {
	if d.cfg.target.os != 'vinix' || d.cfg.app_runtime != 'ui' {
		return error('check-vinix requires a Vinix UI target')
	}
	defer { os.rmdir_all(d.vinix_module_dir()) or {} }
	d.prepare_vinix_ui()!
	checked_process(d.cfg.root, [d.cfg.compiler, '-b', 'c', '-path', d.compiler_module_path()!, '-os', 'linux',
		'-arch', if d.cfg.target.arch == 'aarch64' { 'arm64' } else { 'amd64' }, '-d', 'managed_native',
		'-d', 'app_runtime_ui', '-d', 'vinix', '-d', 'musl', '-d', 'renderer_software', '-d',
		'ui_headless', '-d', 'no_sokol_app', '-check', d.cfg.root])!
}

// gg.canvas contains CPU drawing and platform GPU code in the same module.
fn (d Driver) stage_vinix_graphics(modules string) ! {
	vlib := os.join_path(os.dir(os.real_path(d.cfg.compiler)), 'vlib')
	canvas := os.join_path(modules, 'gg', 'canvas')
	os.mkdir_all(os.dir(canvas))!
	os.cp_all(os.join_path(vlib, 'gg', 'canvas'), canvas, true)!
	os.cp(os.join_path(d.cfg.root, 'build_assets', 'vinix', 'canvas_gpu.v.in'),
		os.join_path(canvas, 'gpu_linux.c.v'))!
	typeface := os.join_path(canvas, 'typeface_linux.c.v')
	os.write_file(typeface, os.read_file(typeface)!.replace('#pkgconfig freetype2', ''))!

	// Canvas still declares GPU types. Compile Sokol's dummy API for these
	// declarations so the same module can supply its CPU raster surfaces.
	sokol := os.join_path(modules, 'sokol')
	os.cp_all(os.join_path(vlib, 'sokol'), sokol, true)!
	flags := os.join_path(sokol, 'c', 'declaration.c.v')
	source := os.read_file(flags)!
	start := source.index('#flag linux -D') or { return error('missing Sokol Linux flags') }
	end := source.index('#flag freebsd -DSOKOL_GLCORE') or { return error('missing Sokol platform flags') }
	if end <= start { return error('unsupported Sokol platform flags') }
	os.write_file(flags, source[..start] + '#flag linux -DSOKOL_DUMMY_BACKEND\n\n' + source[end..])!
}

fn (d Driver) vinix_module_dir() string {
	return d.cache_path('vinix-modules-${os.getpid()}')
}

fn (d Driver) verify_vinix_executable(path string) ! {
	readelf := os.getenv_opt('READELF') or {
		os.find_abs_path_of_executable('${d.cfg.target.arch}-linux-musl-readelf') or { 'readelf' }
	}
	// llvm-readelf is often a symlink to llvm-readobj, which selects its
	// output format from argv[0]. Preserve the invocation name.
	inspection := os.exec([readelf, '-W', '-h', '-l', '-d', path])
	if inspection.exit_code != 0 {
		return error('${readelf} failed to inspect ${path}: ${inspection.output}')
	}
	headers := inspection.output
	machine := if d.cfg.target.arch == 'aarch64' {
		'AArch64'
	} else {
		'Advanced Micro Devices X86-64'
	}
	if !headers.contains('ELF64') || !headers.contains(machine) || headers.contains('NEEDED')
		|| headers.contains('INTERP') {
		return error('Vinix Witty must be a statically linked 64-bit ELF executable')
	}
}
