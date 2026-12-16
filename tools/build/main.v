module main

import build_support
import json2
import os

fn main() {
	// Build diagnostics stay local; some V versions auto-submit C failures.
	os.setenv('V_C_ERROR_BUG_REPORT_DISABLED', '1', true)
	if '--help' in os.args {
		println('V translation of Ghostty build.zig\n\nUsage: v run tools/build [step] [-Dname=value] [--prefix path] [-- args]\n\nSteps: install, fastc, run, lib-vt, test, test-lib-vt, run-valgrind, test-valgrind,\n       check-vinix, dist, distcheck, update-translations, resources, docs, locales, webdata, config\n\nOptions match src/build/Config.zig; --system and -fsys=NAME control system libraries.')
		return
	}
	root := os.real_path(os.join_path(os.dir(@FILE), '..', '..'))
	cfg := build_support.init_config(root, os.args[1..]) or { eprintln(err); exit(1) }
	driver := build_support.Driver{cfg: cfg}
	for step in cfg.steps {
		match step {
			'fastc' {
				if os.args.len != 2 || cfg.steps.len != 1 || cfg.target.os != 'macos' || cfg.target.arch != build_support.host_target().arch
					|| cfg.mode != .debug || os.user_os() != 'macos' {
					eprintln('fastc requires a native macOS debug build with default options')
					exit(1)
				}
				cache := driver.cache_path('fastc-native-${cfg.target.arch}.json')
				deps := fastc_dependencies(driver, cache) or { eprintln(err); exit(1) }
				println(driver.build_executable(deps) or { eprintln(err); exit(1) })
			}
			'install' { driver.install() or { eprintln(err); exit(1) } }
			'check-vinix' { driver.check_vinix() or { eprintln(err); exit(1) } }
			'run' { driver.run_executable(false) or { eprintln(err); exit(1) } }
			'run-valgrind' { driver.run_executable(true) or { eprintln(err); exit(1) } }
			'lib-vt' { driver.build_vt() or { eprintln(err); exit(1) } }
			'test-lib-vt' { driver.run_tests(true, false, false) or { eprintln(err); exit(1) } }
			'test' { driver.run_tests(false, false, false) or { eprintln(err); exit(1) } }
			'test-valgrind' { driver.run_tests(false, true, false) or { eprintln(err); exit(1) } }
			'dist' { driver.build_distribution(false) or { eprintln(err); exit(1) } }
			'distcheck' { driver.build_distribution(true) or { eprintln(err); exit(1) } }
			'framegen' { driver.generate_frame_data() or { eprintln(err); exit(1) } }
			'unicode-tables' { driver.generate_unicode_tables() or { eprintln(err); exit(1) } }
			'helpgen' { driver.install_help_generator() or { eprintln(err); exit(1) } }
			'xcframework' { driver.build_xcframework(false) or { eprintln(err); exit(1) } }
			'config' { println(json2.encode(cfg, escape_unicode: true, time_as_unix: true)) }
			'resources' { driver.install_resources() or { eprintln(err); exit(1) } }
			'docs' { driver.install_docs() or { eprintln(err); exit(1) } }
			'locales' { driver.install_locales() or { eprintln(err); exit(1) } }
			'webdata' { driver.install_webdata() or { eprintln(err); exit(1) } }
			'update-translations' { driver.update_translations() or { eprintln(err); exit(1) } }
			else { eprintln('unknown build step: ${step}'); exit(1) }
		}
	}
}

fn fastc_dependencies(driver build_support.Driver, cache string) !build_support.NativeDeps {
	if os.getenv('WITTY_REFRESH_NATIVE') != '1' && os.is_file(driver.cache_path('native', 'witty.metallib')) {
		if data := os.read_file(cache) {
			if deps := json2.decode[build_support.NativeDeps](data) {
				if deps.archives.len > 0 && deps.archives.all(it.starts_with(driver.cfg.root + os.path_separator) && os.is_file(it)) {
					eprintln('Reusing native libraries. Set WITTY_REFRESH_NATIVE=1 to rebuild them.')
					return deps
				}
			}
		}
	}
	native := driver.build_native_dependencies(false)!
	os.write_file(cache, json2.encode(native))!
	return native
}
