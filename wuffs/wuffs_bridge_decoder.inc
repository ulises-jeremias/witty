// The bridge functions of one Wuffs decoder, WITTY_WUFFS_FORMAT (png or jpeg). Each
// format's file compiles them with only its own Wuffs modules, so the formats compile
// concurrently; wuffs_bridge.c compiles Wuffs' base module and dispatches between them.

#define WITTY_WUFFS_CAT3(a, b, c) a##b##c
#define WITTY_WUFFS_NAME(a, b, c) WITTY_WUFFS_CAT3(a, b, c)
#define WITTY_WUFFS_DECODER WITTY_WUFFS_NAME(wuffs_, WITTY_WUFFS_FORMAT, __decoder)
#define WITTY_WUFFS_DECODER_FN(name) \
  WITTY_WUFFS_NAME(wuffs_, WITTY_WUFFS_FORMAT, __decoder__##name)
#define WITTY_WUFFS_BRIDGE_FN(name) \
  WITTY_WUFFS_NAME(witty_wuffs_, WITTY_WUFFS_FORMAT, _##name)

static int WITTY_WUFFS_BRIDGE_FN(check_status)(wuffs_base__status status,
                                    const char **error_message) {
  if (wuffs_base__status__is_ok(&status)) {
    return 1;
  }
  if (error_message) {
    *error_message = wuffs_base__status__message(&status);
  }
  return 0;
}

size_t WITTY_WUFFS_BRIDGE_FN(decoder_size)(void) {
  return WITTY_WUFFS_NAME(sizeof__wuffs_, WITTY_WUFFS_FORMAT, __decoder)();
}

int WITTY_WUFFS_BRIDGE_FN(decode_image_config)(
    void *decoder, size_t decoder_size, const uint8_t *source,
    size_t source_len, uint32_t *width, uint32_t *height,
    size_t *source_read_index, uint64_t *work_buffer_len,
    const char **error_message) {
  wuffs_base__image_config config;
  wuffs_base__io_buffer source_buffer =
      wuffs_base__ptr_u8__reader((uint8_t *)source, source_len, true);
  WITTY_WUFFS_DECODER *typed = (WITTY_WUFFS_DECODER *)decoder;
  wuffs_base__status status = WITTY_WUFFS_DECODER_FN(initialize)(
      typed, decoder_size, WUFFS_VERSION, 0);
  if (!WITTY_WUFFS_BRIDGE_FN(check_status)(status, error_message)) {
    return 0;
  }
  status = WITTY_WUFFS_DECODER_FN(decode_image_config)(typed, &config,
                                                       &source_buffer);
  if (!WITTY_WUFFS_BRIDGE_FN(check_status)(status, error_message)) {
    return 0;
  }
  *work_buffer_len = WITTY_WUFFS_DECODER_FN(workbuf_len)(typed).max_incl;
  *width = wuffs_base__pixel_config__width(&config.pixcfg);
  *height = wuffs_base__pixel_config__height(&config.pixcfg);
  *source_read_index = source_buffer.meta.ri;
  return 1;
}

int WITTY_WUFFS_BRIDGE_FN(decode_frame)(
    void *decoder, const uint8_t *source, size_t source_len,
    size_t source_read_index, uint32_t width, uint32_t height,
    uint8_t *destination, size_t destination_len, uint8_t *work_buffer,
    size_t work_buffer_len, const char **error_message) {
  wuffs_base__io_buffer source_buffer =
      wuffs_base__ptr_u8__reader((uint8_t *)source, source_len, true);
  source_buffer.meta.ri = source_read_index;

  wuffs_base__pixel_config pixel_config = wuffs_base__null_pixel_config();
  wuffs_base__pixel_config__set(
      &pixel_config, WUFFS_BASE__PIXEL_FORMAT__RGBA_NONPREMUL,
      WUFFS_BASE__PIXEL_SUBSAMPLING__NONE, width, height);

  wuffs_base__pixel_buffer pixel_buffer;
  wuffs_base__status status = wuffs_base__pixel_buffer__set_from_slice(
      &pixel_buffer, &pixel_config,
      wuffs_base__make_slice_u8(destination, destination_len));
  if (!WITTY_WUFFS_BRIDGE_FN(check_status)(status, error_message)) {
    return 0;
  }

  status = WITTY_WUFFS_DECODER_FN(decode_frame)(
      (WITTY_WUFFS_DECODER *)decoder, &pixel_buffer, &source_buffer,
      WUFFS_BASE__PIXEL_BLEND__SRC,
      wuffs_base__make_slice_u8(work_buffer, work_buffer_len), NULL);
  return WITTY_WUFFS_BRIDGE_FN(check_status)(status, error_message);
}
