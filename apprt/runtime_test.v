module apprt

// Test Runtime enum values.
fn test_runtime_enum() {
	assert Runtime.none_ == .none_
	assert Runtime.ui == .ui
	assert sizeof(Runtime) == 1
	$if linux || macos || windows {
		assert Runtime.default() == .ui
	} $else {
		assert Runtime.default() == .none_
	}
}
