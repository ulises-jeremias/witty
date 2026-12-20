module ui_runtime

import apprt
import os
import stbi
import ui

#include <sys/mman.h>
#include <unistd.h>
#include "@VMODROOT/apprt/ui_runtime/vinix_surface.h"

@[typedef]
struct C.witty_vinix_surface {}

fn C.witty_vinix_surface_init(surface &C.witty_vinix_surface, width u32, height u32)
fn C.witty_vinix_surface_next(surface &C.witty_vinix_surface) u32
fn C.witty_vinix_surface_pixels(surface &C.witty_vinix_surface, index u32) voidptr
fn C.witty_vinix_surface_present(surface &C.witty_vinix_surface, index u32)
fn C.witty_vinix_surface_rgba(surface &C.witty_vinix_surface, output &u8)
fn C.mkstemp(&u8) i32
fn C.ftruncate(i32, u64) i32
fn C.mmap(voidptr, uint, int, int, int, i64) voidptr
fn C.munmap(voidptr, uint) int

struct PanePresentation {
mut:
	buffer &C.witty_vinix_surface = unsafe { nil }
	size   apprt.SurfaceSize
	bytes  uint
	path   string
}

fn (mut presentation PanePresentation) close() {
	if presentation.path == '' { return }
	C.munmap(presentation.buffer, presentation.bytes)
	os.rm(presentation.path) or {}
	presentation = PanePresentation{}
}

fn (mut pane Pane) destroy_presentation() { pane.presentation.close() }

fn (mut pane Pane) enable_presentation() {}

fn restore_ui_state() {}

fn new_presentation(size apprt.SurfaceSize) !PanePresentation {
	width, height := size.width, size.height
	bytes := uint(48) + uint(width) * uint(height) * 8
	if width > 8192 || height > 8192 || bytes > 128 * 1024 * 1024 {
		return error('terminal exceeds the Vinix shared surface size limit')
	}
	// Each resize gets a new file so the compositor's current mapping remains valid.
	mut name := os.join_path(os.temp_dir(), 'witty-XXXXXX').bytes()
	name << u8(0)
	fd := C.mkstemp(&u8(name.data))
	if fd < 0 { return error('could not create Vinix shared surface') }
	defer { os.fd_close(fd) }
	path := name[..name.len - 1].bytestr()
	mut keep := false
	defer {
		if !keep { os.rm(path) or {} }
	}
	if C.ftruncate(fd, u64(bytes)) != 0 { return error('could not size Vinix shared surface') }
	buffer := &C.witty_vinix_surface(C.mmap(unsafe { nil }, bytes, C.PROT_READ | C.PROT_WRITE,
		C.MAP_SHARED, fd, 0))
	if voidptr(buffer) == voidptr(C.MAP_FAILED) {
		return error('could not map Vinix shared surface')
	}
	C.witty_vinix_surface_init(buffer, width, height)
	keep = true
	return PanePresentation{ buffer: buffer, size: size, bytes: bytes, path: path }
}

fn pane_element(mut pane Pane, frame ui.Rect) ui.Element {
	mut app := g_app
	app.draw_software_pane(mut pane) or {
		app.failure = err
		quit_window()
	}
	if pane.presentation.path == '' {
		return ui.view('', frame, panel, [])
	}
	return ui.image(pane.element_id(), 'vinix-surface:${pane.presentation.path}', frame)
}

fn (mut app App) draw_software_pane(mut pane Pane) ! {
	size := if app.capture_size.width > 0 {
		app.capture_size
	} else {
		size_in_pixels(pane.frame, 1)
	}
	prepare_pane_size(mut pane, size, 1)!
	resized := size != pane.presentation.size
	mut presentation := pane.presentation
	if resized {
		presentation = new_presentation(size)!
	}
	defer {
		if resized && presentation.path != pane.presentation.path { presentation.close() }
	}
	pane.surface.draw()! // Deliver pending scrollbar events.
	buffer := presentation.buffer
	index := C.witty_vinix_surface_next(buffer)
	if index > 1 {
		ui.request_refresh()
		return
	}
	pixels := C.witty_vinix_surface_pixels(buffer, index)
	drawn := pane.surface.renderer.draw_software_frame(pixels, size.width, size.height, resized)
	if resized && !drawn { return }
	if drawn {
		C.witty_vinix_surface_present(buffer, index)
		if resized {
			pane.presentation.close()
			pane.presentation = presentation
		}
		if app.screenshot != '' && !app.capture_started {
			app.capture_started = true
			ui.after(app.screenshot_delay, mark_capture_due)
		}
	}
	if app.capture_due {
		rgba := []u8{len: int(size.width) * int(size.height) * 4}
		C.witty_vinix_surface_rgba(buffer, rgba.data)
		stbi.stbi_write_png(app.screenshot, int(size.width), int(size.height), 4, rgba.data,
			int(size.width) * 4)!
		app.capture_complete = true
		quit_window()
	}
}
