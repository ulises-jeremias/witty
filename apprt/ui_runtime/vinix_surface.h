#ifndef WITTY_VINIX_SURFACE_H
#define WITTY_VINIX_SURFACE_H

#include <stddef.h>
#include <stdint.h>

// VSF1 is the shared image format read by the Vinix desktop compositor.
typedef struct {
    uint32_t magic, version, header_size, width, height, stride, format;
    uint32_t active, reader, sequence, buffer_size, reserved;
} witty_vinix_surface;

_Static_assert(sizeof(witty_vinix_surface) == 48, "Vinix surface header size");

static inline void witty_vinix_surface_init(witty_vinix_surface *surface,
                                            uint32_t width, uint32_t height) {
    *surface = (witty_vinix_surface){
        .magic = 0x31534656, .version = 1, .header_size = sizeof(*surface),
        .width = width, .height = height, .stride = width * 4, .format = 1,
        .reader = UINT32_MAX, .buffer_size = width * height * 4,
    };
}

static inline uint32_t *witty_vinix_surface_pixels(witty_vinix_surface *surface, uint32_t index) {
    return (uint32_t *)((uint8_t *)(surface + 1) + index * surface->buffer_size);
}

static inline uint32_t witty_vinix_surface_next(witty_vinix_surface *surface) {
    uint32_t next = __atomic_load_n(&surface->active, __ATOMIC_ACQUIRE) ^ 1;
    return __atomic_load_n(&surface->reader, __ATOMIC_ACQUIRE) == next ? UINT32_MAX : next;
}

static inline void witty_vinix_surface_present(witty_vinix_surface *surface, uint32_t next) {
    __atomic_store_n(&surface->active, next, __ATOMIC_RELEASE);
    __atomic_add_fetch(&surface->sequence, 1, __ATOMIC_RELEASE);
}

static inline void witty_vinix_surface_rgba(witty_vinix_surface *surface, uint8_t *output) {
    uint32_t *pixels = witty_vinix_surface_pixels(surface, surface->active);
    for (size_t i = 0; i < (size_t)surface->width * surface->height; ++i) {
        uint32_t pixel = pixels[i];
        output[4*i] = pixel >> 16;
        output[4*i+1] = pixel >> 8;
        output[4*i+2] = pixel;
        output[4*i+3] = 255;
    }
}

#endif
