module build_support

import os
import runtime
import time

// Paths are used as given; only bare names are searched in PATH. On Windows,
// os.find_abs_path_of_executable appends .exe to absolute paths without
// checking them (VEXE=v.exe became v.exe.exe), and os.Process does not search
// PATH itself.
pub fn resolve_executable(name string) !string {
	if os.is_abs_path(name) || name.contains('/') || name.contains(os.path_separator) {
		if os.is_file(name) { return os.real_path(name) }
		$if windows {
			if os.is_file(name + '.exe') { return os.real_path(name + '.exe') }
		}
		return error('executable not found: ${name}')
	}
	return os.find_abs_path_of_executable(name) or { error('executable not found in PATH: ${name}') }
}

// Structured argv is required: build options and paths can contain spaces,
// shell metacharacters, and newlines. No command passes through a shell.
pub fn run_process(root string, args []string) !os.Result {
	return run_process_env(root, args, map[string]string{}, false)
}

pub fn run_process_env(root string, args []string, environment map[string]string, clear bool) !os.Result {
	if args.len == 0 { return error('empty command') }
	exe := resolve_executable(args[0])!
	trace_command(args)
	started := time.now()
	defer {
		trace_duration(args, time.since(started))
	}
	mut process := os.new_process(exe)
	process.set_args(args[1..])
	process.set_work_folder(root)
	if clear {
		process.set_environment(environment)
	} else if environment.len > 0 {
		mut merged := os.environ()
		for name, value in environment {
			merged[name] = value
		}
		process.set_environment(merged)
	}
	process.set_redirect_stdio()
	process.run()
	// Drain stderr alongside stdout. Compiler diagnostics can fill the pipe
	// before the child exits, so serial slurping can deadlock the build.
	errors := spawn process.stderr_slurp()
	output := process.stdout_slurp()
	stderr := errors.wait()
	process.wait()
	code := process.code
	process.close()
	return os.Result{
		exit_code: code
		output:    if code == 0 { output } else { output + stderr }
	}
}

pub fn checked_process_env(root string, args []string, environment map[string]string, clear bool) !string {
	result := run_process_env(root, args, environment, clear)!
	if result.exit_code != 0 {
		return error('${args[0]} failed (${result.exit_code}): ${result.output}')
	}
	return result.output
}

pub fn checked_process(root string, args []string) !string {
	result := run_process(root, args)!
	if result.exit_code != 0 {
		return error('${args[0]} failed (${result.exit_code}): ${result.output}')
	}
	return result.output
}

struct CommandOutcome {
	index  int
	result os.Result
}

// WITTY_BUILD_JOBS (or VJOBS) bounds concurrent native compiles; the default is the CPU count.
fn build_jobs(commands int) int {
	mut jobs := (os.getenv_opt('WITTY_BUILD_JOBS') or { os.getenv('VJOBS') }).int()
	if jobs <= 0 {
		jobs = runtime.nr_cpus()
	}
	return if jobs > commands { if commands > 0 { commands } else { 1 } } else { jobs }
}

fn command_worker(root string, commands [][]string, work chan int, outcomes chan CommandOutcome) {
	for {
		index := <-work or { break }
		result := run_process(root, commands[index]) or { os.Result{
			exit_code: -1
			output:    err.msg()
		} }
		outcomes <- CommandOutcome{
			index:  index
			result: result
		}
	}
}

// checked_processes runs independent commands concurrently, such as the compiles of a
// native library's sources, and reports the failure of the earliest failing command.
pub fn checked_processes(root string, commands [][]string) ! {
	jobs := build_jobs(commands.len)
	if jobs <= 1 {
		for command in commands {
			checked_process(root, command)!
		}
		return
	}
	work := chan int{cap: commands.len}
	for index in 0 .. commands.len {
		work <- index
	}
	work.close()
	outcomes := chan CommandOutcome{cap: commands.len}
	mut workers := []thread{}
	for _ in 0 .. jobs {
		workers << spawn command_worker(root, commands, work, outcomes)
	}
	workers.wait()
	mut failed := CommandOutcome{
		index: commands.len
	}
	for _ in 0 .. commands.len {
		outcome := <-outcomes
		if outcome.result.exit_code != 0 && outcome.index < failed.index {
			failed = outcome
		}
	}
	if failed.index < commands.len {
		return error('${commands[failed.index][0]} failed (${failed.result.exit_code}): ${failed.result.output}')
	}
}

// Run artifacts inherit the terminal's standard streams. Captured compiler
// and generator subprocesses use run_process instead.
pub fn run_foreground(root string, args []string, environment map[string]string) ! {
	if args.len == 0 { return error('empty command') }
	trace_command(args)
	executable := resolve_executable(args[0])!
	mut process := os.new_process(executable)
	process.set_args(args[1..])
	process.set_work_folder(root)
	if environment.len > 0 {
		mut merged := os.environ()
		for name, value in environment { merged[name] = value }
		process.set_environment(merged)
	}
	process.run()
	process.wait()
	code := process.code
	process.close()
	if code != 0 { return error('${args[0]} failed (${code})') }
}

// WITTY_BUILD_VERBOSE=1 traces each subprocess with a timestamp, so a stalled
// CI step shows which command it is waiting on.
// trace_duration reports a traced command that took a second or more when it ends, with
// the file it wrote, so that concurrent commands can be told apart.
fn trace_duration(args []string, elapsed time.Duration) {
	if os.getenv('WITTY_BUILD_VERBOSE') == '' || elapsed < time.second { return }
	mut output := args.last()
	for index, arg in args {
		if arg in ['-o', '--output'] && index + 1 < args.len { output = args[index + 1] }
	}
	eprintln('[${time.now().hhmmss()}] = ${elapsed.seconds():.1f}s ${os.file_name(args[0])} ${output}')
}

fn trace_command(args []string) {
	if os.getenv('WITTY_BUILD_VERBOSE') == '' { return }
	line := args.join(' ')
	eprintln('[${time.now().hhmmss()}] + ${if line.len > 400 { line[..400] + ' ...' } else { line }}')
}

$if linux {
	#include <sys/resource.h>
	#include <sys/syscall.h>
	#include <unistd.h>

	fn C.setpriority(which int, who u32, prio int) int
	fn C.syscall(number int, ...) i64
}

// lower_thread_priority lowers the scheduling priority of the calling thread and of
// the processes it starts afterwards: on Linux each thread has its own nice value,
// which processes inherit from the thread that starts them.
fn lower_thread_priority(niceness int) {
	$if linux {
		C.setpriority(C.PRIO_PROCESS, u32(C.syscall(C.SYS_gettid)), niceness)
	}
}
