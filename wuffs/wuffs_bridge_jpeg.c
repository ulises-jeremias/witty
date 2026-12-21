#include "wuffs_bridge.h"

#define WUFFS_CONFIG__MODULES
#define WUFFS_CONFIG__MODULE__JPEG
#define WUFFS_IMPLEMENTATION
#include "wuffs-v0.4.c"

#define WITTY_WUFFS_FORMAT jpeg
#include "wuffs_bridge_decoder.inc"
