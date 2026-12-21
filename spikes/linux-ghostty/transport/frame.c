#include "frame.h"

#include <string.h>

uint16_t zt_wire_u16(const uint8_t *bytes) {
    return (uint16_t)(bytes[0] | (uint16_t)bytes[1] << 8);
}

static uint32_t wire_u32(const uint8_t *bytes) {
    return zt_wire_u16(bytes) | (uint32_t)zt_wire_u16(bytes + 2) << 16;
}

void zt_wire_put_u16(uint8_t *bytes, uint16_t value) {
    bytes[0] = (uint8_t)value;
    bytes[1] = (uint8_t)(value >> 8);
}

void zt_wire_put_u32(uint8_t *bytes, uint32_t value) {
    zt_wire_put_u16(bytes, (uint16_t)value);
    zt_wire_put_u16(bytes + 2, (uint16_t)(value >> 16));
}

void zt_wire_append_read(GByteArray *input, size_t *consumed, const uint8_t *bytes, guint length) {
    if (*consumed) {
        g_byte_array_remove_range(input, 0, (guint)*consumed);
        *consumed = 0;
    }
    g_byte_array_append(input, bytes, length);
}

ZtWireRead zt_wire_line(const uint8_t *bytes, size_t length, size_t *line_length) {
    size_t scan = MIN(length, ZT_HELLO_MAX_LINE);
    const uint8_t *newline = scan ? memchr(bytes, '\n', scan) : NULL;
    if (newline) {
        *line_length = (size_t)(newline - bytes);
        return ZT_WIRE_READY;
    }
    return length < ZT_HELLO_MAX_LINE ? ZT_WIRE_MORE : ZT_WIRE_TOO_LARGE;
}

ZtWireRead zt_wire_frame(const uint8_t *bytes, size_t length, ZtFrame *frame) {
    if (length < ZT_FRAME_HEADER) return ZT_WIRE_MORE;
    uint32_t payload = wire_u32(bytes + 5);
    if (payload > ZT_FRAME_MAX_PAYLOAD) return ZT_WIRE_TOO_LARGE;
    if (length - ZT_FRAME_HEADER < payload) return ZT_WIRE_MORE;
    *frame = (ZtFrame){wire_u32(bytes), bytes[4], payload, bytes + ZT_FRAME_HEADER};
    return ZT_WIRE_READY;
}

GBytes *zt_wire_encode(uint32_t channel, ZtWireKind kind, const void *payload, size_t length) {
    if (length > ZT_FRAME_MAX_PAYLOAD || (length && !payload)) return NULL;
    uint8_t *bytes = g_malloc(ZT_FRAME_HEADER + length);
    zt_wire_put_u32(bytes, channel);
    bytes[4] = (uint8_t)kind;
    zt_wire_put_u32(bytes + 5, (uint32_t)length);
    if (length) memcpy(bytes + ZT_FRAME_HEADER, payload, length);
    return g_bytes_new_take(bytes, ZT_FRAME_HEADER + length);
}
