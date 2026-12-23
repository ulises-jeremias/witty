module ui_runtime

$if (linux || windows) && !vinix ? {
	import apprt
	import opengl
	import stbi
	import ui

	$if linux {
		import renderer
	} $else {
		import sokol.gfx
	}

	struct PanePresentation {}

	fn (mut pane Pane) destroy_presentation() {}

	fn initial_window_scale() f64 {
		raw := ui.scale()
		$if linux {
			x11_scale := linux_x11_scale()
			if raw <= 0 || raw != raw {
				return x11_scale
			}
			if raw == 1.0 && x11_scale > 1.0 {
				return x11_scale
			}
		}
		return if raw > 0 && raw == raw { raw } else { 1.0 }
	}

	fn quit_window() { ui.quit() }

	fn (mut pane Pane) enable_presentation() {
		pane.surface.renderer.api.texture_output = true
	}

	fn prepare_draw(size apprt.SurfaceSize) ! {
		opengl.viewport(0, 0, int(size.width), int(size.height))!
	}

	fn restore_ui_state() {
		$if linux {
			renderer.restore_ui_opengl_state()
		} $else {
			gfx.reset_state_cache()
		}
	}

	fn (mut pane Pane) present() !bool {
		target := pane.surface.renderer.api.texture_target or { return false }
		ui.set_gl_surface_texture(pane.element_id(), target.texture, int(target.width), int(target.height))
		return true
	}

	fn (mut pane Pane) capture(path string) ! {
		image := pane.surface.renderer.screenshot_frame()!
		stbi.stbi_write_png(path, image.width, image.height, 4, image.rgba.data, image.width * 4)!
	}
}
