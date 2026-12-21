#include "wuffs_bridge.h"

// This unit compiles Wuffs' base module; each decoder compiles in its own unit,
// wuffs_bridge_png.c and wuffs_bridge_jpeg.c, from wuffs_bridge_decoder.inc.
#define WUFFS_CONFIG__MODULES
#define WUFFS_CONFIG__MODULE__BASE
#define WUFFS_IMPLEMENTATION
#include "wuffs-v0.4.c"

static int witty_wuffs_check_status(wuffs_base__status status,
                                    const char **error_message) {
  if (wuffs_base__status__is_ok(&status)) {
    return 1;
  }
  if (error_message) {
    *error_message = wuffs_base__status__message(&status);
  }
  return 0;
}
#define WITTY_WUFFS_DECLARE(format)                                            \
  size_t witty_wuffs_##format##_decoder_size(void);                            \
  int witty_wuffs_##format##_decode_image_config(                              \
      void *decoder, size_t decoder_size, const uint8_t *source,               \
      size_t source_len, uint32_t *width, uint32_t *height,                    \
      size_t *source_read_index, uint64_t *work_buffer_len,                    \
      const char **error_message);                                             \
  int witty_wuffs_##format##_decode_frame(                                     \
      void *decoder, const uint8_t *source, size_t source_len,                 \
      size_t source_read_index, uint32_t width, uint32_t height,               \
      uint8_t *destination, size_t destination_len, uint8_t *work_buffer,      \
      size_t work_buffer_len, const char **error_message);
WITTY_WUFFS_DECLARE(png)
WITTY_WUFFS_DECLARE(jpeg)

size_t witty_wuffs_decoder_size(int kind) {
  switch (kind) {
    case WITTY_WUFFS_DECODER_PNG:
      return witty_wuffs_png_decoder_size();
    case WITTY_WUFFS_DECODER_JPEG:
      return witty_wuffs_jpeg_decoder_size();
    default:
      return 0;
  }
}

int witty_wuffs_decode_image_config(
    int kind, void *decoder, size_t decoder_size, const uint8_t *source,
    size_t source_len, uint32_t *width, uint32_t *height,
    size_t *source_read_index, uint64_t *work_buffer_len,
    const char **error_message) {
  switch (kind) {
    case WITTY_WUFFS_DECODER_PNG:
      return witty_wuffs_png_decode_image_config(
          decoder, decoder_size, source, source_len, width, height,
          source_read_index, work_buffer_len, error_message);
    case WITTY_WUFFS_DECODER_JPEG:
      return witty_wuffs_jpeg_decode_image_config(
          decoder, decoder_size, source, source_len, width, height,
          source_read_index, work_buffer_len, error_message);
    default:
      return 0;
  }
}

int witty_wuffs_decode_frame(
    int kind, void *decoder, const uint8_t *source, size_t source_len,
    size_t source_read_index, uint32_t width, uint32_t height,
    uint8_t *destination, size_t destination_len, uint8_t *work_buffer,
    size_t work_buffer_len, const char **error_message) {
  switch (kind) {
    case WITTY_WUFFS_DECODER_PNG:
      return witty_wuffs_png_decode_frame(
          decoder, source, source_len, source_read_index, width, height,
          destination, destination_len, work_buffer, work_buffer_len,
          error_message);
    case WITTY_WUFFS_DECODER_JPEG:
      return witty_wuffs_jpeg_decode_frame(
          decoder, source, source_len, source_read_index, width, height,
          destination, destination_len, work_buffer, work_buffer_len,
          error_message);
    default:
      return 0;
  }
}

int witty_wuffs_swizzle(int kind, const uint8_t *source, size_t source_len,
                        uint8_t *destination, size_t destination_len,
                        const char **error_message) {
  uint32_t source_format;
  switch (kind) {
    case WITTY_WUFFS_SWIZZLE_G_TO_RGBA:
      source_format = WUFFS_BASE__PIXEL_FORMAT__Y;
      break;
    case WITTY_WUFFS_SWIZZLE_GA_TO_RGBA:
      source_format = WUFFS_BASE__PIXEL_FORMAT__YA_PREMUL;
      break;
    case WITTY_WUFFS_SWIZZLE_RGB_TO_RGBA:
      source_format = WUFFS_BASE__PIXEL_FORMAT__RGB;
      break;
    case WITTY_WUFFS_SWIZZLE_BGR_TO_RGBA:
      source_format = WUFFS_BASE__PIXEL_FORMAT__BGR;
      break;
    case WITTY_WUFFS_SWIZZLE_BGRA_TO_RGBA:
      source_format = WUFFS_BASE__PIXEL_FORMAT__BGRA_PREMUL;
      break;
    default:
      return 0;
  }

  wuffs_base__pixel_swizzler swizzler;
  wuffs_base__status status = wuffs_base__pixel_swizzler__prepare(
      &swizzler,
      wuffs_base__make_pixel_format(WUFFS_BASE__PIXEL_FORMAT__RGBA_PREMUL),
      wuffs_base__empty_slice_u8(),
      wuffs_base__make_pixel_format(source_format),
      wuffs_base__empty_slice_u8(), WUFFS_BASE__PIXEL_BLEND__SRC);
  if (!witty_wuffs_check_status(status, error_message)) {
    return 0;
  }

  wuffs_base__pixel_swizzler__swizzle_interleaved_from_slice(
      &swizzler, wuffs_base__make_slice_u8(destination, destination_len),
      wuffs_base__empty_slice_u8(),
      wuffs_base__make_slice_u8((uint8_t *)source, source_len));
  return 1;
}

void witty_wuffs_rgba_src_over(uint8_t *destination, const uint8_t *source,
                             size_t len) {
  wuffs_base__pixel_swizzler swizzler;
  const wuffs_base__pixel_format rgba =
      wuffs_base__make_pixel_format(WUFFS_BASE__PIXEL_FORMAT__RGBA_NONPREMUL);
  wuffs_base__status status = wuffs_base__pixel_swizzler__prepare(
      &swizzler, rgba, wuffs_base__empty_slice_u8(), rgba,
      wuffs_base__empty_slice_u8(), WUFFS_BASE__PIXEL_BLEND__SRC_OVER);
  if (wuffs_base__status__is_ok(&status)) {
    wuffs_base__pixel_swizzler__swizzle_interleaved_from_slice(
        &swizzler, wuffs_base__make_slice_u8(destination, len),
        wuffs_base__empty_slice_u8(),
        wuffs_base__make_slice_u8((uint8_t *)source, len));
  }
}
