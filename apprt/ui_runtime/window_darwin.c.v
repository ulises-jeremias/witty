module ui_runtime

import configpkg
import renderer
import sokol.sapp
import witty_macos as macos

#flag darwin -DWITTY_UI_USES_VLIB_OBJC_BRIDGE
#include "@VMODROOT/apprt/ui_runtime/window_darwin.h"

fn C.witty_ui_macos_resize(window voidptr, width f64, height f64) bool
fn C.witty_ui_macos_scale(window voidptr) f64
fn C.witty_ui_macos_quit()
fn C.witty_ui_macos_set_display_p3(window voidptr)
fn C.witty_ui_macos_set_background(window voidptr, color u32, translucent bool, shadow bool)
fn C.witty_ui_macos_configure_render_targets(window voidptr)

fn identify_window(_ string) {}

fn quit_window() { C.witty_ui_macos_quit() }

fn configure_window_colorspace() {
	if !sapp.isvalid() { return }
	C.witty_ui_macos_set_display_p3(sapp.macos_get_window())
}

fn configure_window_background(config &configpkg.Config) {
	if !sapp.isvalid() { return }
	window := sapp.macos_get_window()
	color := config.background
	rgb := u32(color.r) << 16 | u32(color.g) << 8 | u32(color.b)
	macos.sync_native_window_appearance(window, int(config.window_theme), rgb)
	translucent := config.background_opacity < 1
	C.witty_ui_macos_set_background(window, rgb, translucent, config.macos_window_shadow)
	blur := config.background_blur.cval()
	// Glass materials have their own backdrop. Only pass numeric radii to WindowServer.
	macos.set_window_background_blur(window, if translucent && blur > 0 { blur } else { i16(0) })
}

fn configure_window_render_targets() {
	if !sapp.isvalid() { return }
	C.witty_ui_macos_configure_render_targets(sapp.macos_get_window())
}

fn initial_window_scale() f64 {
	if !sapp.isvalid() { return 1.0 }
	// Sokol can publish the first DPI change after the ready callback.
	return C.witty_ui_macos_scale(sapp.macos_get_window())
}

fn set_initial_window_size(width u32, height u32) bool {
	if !sapp.isvalid() { return false }
	scale := initial_window_scale()
	return C.witty_ui_macos_resize(sapp.macos_get_window(), f64(width) / scale, f64(height) / scale)
}

fn start_window_presentation(compute bool) {
	if !sapp.isvalid() { return }
	if compute { renderer.configure_ui_window_compute(sapp.macos_get_window()) }
	renderer.start_ui_metal_frame_tracking()
}

fn stop_window_presentation() { renderer.stop_ui_metal_frame_tracking() }
