module native_shaders

import os
import runtime

pub struct Options {
pub:
	compiler      string = 'c++'
	compiler_args []string
	os_tag        string = os.user_os()
	musl          bool
	glslang       bool = true
	spirv_cross   bool = true
	// Archive directory; defaults to the host's .witty-build/native.
	native_dir string
}

fn output_dir(repo_root string, options Options) string {
	return if options.native_dir.len > 0 { options.native_dir } else { os.join_path(repo_root, '.witty-build', 'native') }
}

pub fn archive_path(repo_root string, library string) string {
	return os.join_path(repo_root, '.witty-build', 'native', 'lib${library}.a')
}

struct Compile {
	compiler string
	args     []string
}

// Library is one static library: its sources, relative to root, and their compiler flags
// other than Options.compiler_args.
pub struct Library {
pub:
	name    string
	root    string
	sources []string
	flags   []string
}

// Translates pkg/glslang/build.zig and pkg/spirv-cross/build.zig for the bundled sources.
pub fn libraries(repo_root string, options Options) []Library {
	mut result := []Library{}
	for library in ['glslang', 'spirv_cross'] {
		if library == 'glslang' && !options.glslang { continue
		 }
		if library == 'spirv_cross' && !options.spirv_cross { continue
		 }
		root := os.join_path(repo_root, 'thirdparty', library.replace('_', '-'))
		mut sources := if library == 'glslang' {
			glslang_sources[..].clone()
		} else {
			spirv_cross_sources[..].clone()
		}
		if library == 'glslang' {
			sources << if options.os_tag == 'windows' {
				'glslang/OSDependent/Windows/ossource.cpp'
			} else {
				'glslang/OSDependent/Unix/ossource.cpp'
			}
		}
		mut flags := ['-std=c++17', '-fno-sanitize=undefined', '-fno-sanitize-trap=undefined',
			'-I' + root]
		if library == 'glslang' { flags << '-I' + os.join_path(root, 'override') }
		if library == 'spirv_cross' { flags << ['-DSPIRV_CROSS_C_API_GLSL=1',
				'-DSPIRV_CROSS_C_API_MSL=1'] }
		if options.os_tag == 'freebsd' || options.musl { flags << '-fPIC' }
		result << Library{library, root, sources, flags}
	}
	return result
}

// build compiles the libraries' sources concurrently, up to WITTY_BUILD_JOBS (or VJOBS, or
// the CPU count) at a time.
pub fn build(repo_root string, options Options) ![]string {
	mut archives := map[string][]string{}
	mut compiles := []Compile{}
	selected := libraries(repo_root, options)
	for library in selected {
		out := os.join_path(output_dir(repo_root, options), library.name + '-objects')
		os.mkdir_all(out)!
		mut flags := options.compiler_args.clone()
		flags << library.flags
		mut objects := []string{cap: library.sources.len}
		for source in library.sources {
			object := os.join_path(out, source.replace('/', '_') + '.o')
			mut args := flags.clone()
			args << ['-c', os.join_path(library.root, source), '-o', object]
			compiles << Compile{options.compiler, args}
			objects << object
		}
		archives[library.name] = objects
	}
	run_all(compiles)!
	mut result := []string{}
	for library in selected {
		archive := os.join_path(output_dir(repo_root, options), 'lib${library.name}.a')
		if os.exists(archive) { os.rm(archive)! }
		mut args := ['rcs', archive]
		args << archives[library.name]
		run('ar', args)!
		result << archive
	}
	return result
}

fn job_count(count int) int {
	mut jobs := (os.getenv_opt('WITTY_BUILD_JOBS') or { os.getenv('VJOBS') }).int()
	if jobs <= 0 { jobs = runtime.nr_cpus() }
	return if jobs > count { if count > 0 { count } else { 1 } } else { jobs }
}

fn compile_worker(compiles []Compile, work chan int, failures chan string) {
	for {
		index := <-work or { break }
		compile := compiles[index]
		run(compile.compiler, compile.args) or {
			failures <- err.msg()
			continue
		}
		failures <- ''
	}
}

// run_all runs the compiles concurrently and reports the first failure it receives.
fn run_all(compiles []Compile) ! {
	work := chan int{cap: compiles.len}
	for index in 0 .. compiles.len { work <- index }
	work.close()
	failures := chan string{cap: compiles.len}
	mut workers := []thread{}
	for _ in 0 .. job_count(compiles.len) {
		workers << spawn compile_worker(compiles, work, failures)
	}
	workers.wait()
	for _ in 0 .. compiles.len {
		failure := <-failures
		if failure != '' { return error(failure) }
	}
}

pub fn run(executable string, args []string) ! {
	mut process := os.new_process(executable)
	process.set_args(args)
	process.set_redirect_stdio()
	process.run()
	// Drain stderr alongside stdout; a full pipe would block the compiler.
	error_reader := spawn process.stderr_slurp()
	output := process.stdout_slurp()
	errors := error_reader.wait()
	process.wait()
	code := process.code
	process.close()
	if code != 0 { return error('${executable} failed (${code}): ${output}${errors}') }
}
