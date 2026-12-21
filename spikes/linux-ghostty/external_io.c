#include "external_io.h"

static void typed(void *userdata, const uint8_t *data, size_t length) {
    const external_io_sink_s *sink = userdata;
    sink->bytes(sink->userdata, EXTERNAL_IO_TYPED, g_bytes_new(data, length));
}

static void automatic(void *userdata, const uint8_t *data, size_t length) {
    const external_io_sink_s *sink = userdata;
    sink->bytes(sink->userdata, EXTERNAL_IO_AUTOMATIC, g_bytes_new(data, length));
}

static void focus(void *userdata, bool focused) {
    const external_io_sink_s *sink = userdata;
    sink->focus(sink->userdata, focused);
}

static void resize(void *userdata, uint16_t columns, uint16_t rows, uint32_t cell_width, uint32_t cell_height) {
    const external_io_sink_s *sink = userdata;
    sink->resize(sink->userdata, columns, rows, cell_width, cell_height);
}

ghostty_external_io_s external_io_for_sink(external_io_sink_s *sink) {
    return (ghostty_external_io_s){
        .userdata = sink,
        .write = sink->bytes ? typed : NULL,
        .automatic = sink->bytes ? automatic : NULL,
        .resize = sink->resize ? resize : NULL,
        .focus = sink->focus ? focus : NULL,
    };
}
