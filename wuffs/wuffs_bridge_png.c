#include "wuffs_bridge.h"

#define WUFFS_CONFIG__MODULES
#define WUFFS_CONFIG__MODULE__ADLER32
#define WUFFS_CONFIG__MODULE__CRC32
#define WUFFS_CONFIG__MODULE__DEFLATE
#define WUFFS_CONFIG__MODULE__PNG
#define WUFFS_CONFIG__MODULE__ZLIB
#define WUFFS_IMPLEMENTATION
#include "wuffs-v0.4.c"

#define WITTY_WUFFS_FORMAT png
#include "wuffs_bridge_decoder.inc"
