module inspector

// The ui module preincludes vlib's objc_bridge.h, which has no include guard;
// witty_macos/metal_bridge.h (reached through renderer) skips its own copy
// when this is defined. apprt/ui2_runtime sets the same flag.
#flag darwin -DWITTY_UI2_USES_VLIB_OBJC_BRIDGE
