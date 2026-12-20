module ui_runtime

fn identify_window(_ string) {}

// UI received the configured dimensions when the window was created.
fn set_initial_window_size(_ u32, _ u32) bool { return false }
