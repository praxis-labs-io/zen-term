#ifndef LINUX_GHOSTTY_EXTERNAL_IO_H
#define LINUX_GHOSTTY_EXTERNAL_IO_H

#include <glib.h>
#include <ghostty.h>

typedef enum {
    EXTERNAL_IO_TYPED,
    EXTERNAL_IO_AUTOMATIC,
} external_io_bytes_e;

// Keep the sink alive until the surface is freed. Callbacks run on Ghostty's I/O
// thread, must not block, and take ownership of the copied GBytes.
typedef struct {
    void *userdata;
    void (*bytes)(void *userdata, external_io_bytes_e kind, GBytes *bytes);
    void (*focus)(void *userdata, bool focused);
    ghostty_external_io_resize_cb resize;
} external_io_sink_s;

ghostty_external_io_s external_io_for_sink(external_io_sink_s *sink);

#endif
