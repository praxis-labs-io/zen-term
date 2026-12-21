#ifndef ZT_FRAME_H
#define ZT_FRAME_H

#include <glib.h>
#include <stdint.h>

enum {
    ZT_FRAME_HEADER = 9,
    ZT_FRAME_MAX_PAYLOAD = 16 << 20,
    ZT_HELLO_MAX_LINE = 64 << 10,
};

typedef enum {
    ZT_WIRE_DATA = 0,
    ZT_WIRE_CREDIT = 1,
    ZT_WIRE_CLOSE = 2,
    ZT_WIRE_RESIZE = 3,
    ZT_WIRE_FOCUS = 4,
    ZT_WIRE_FACTS = 5,
    ZT_WIRE_AUTOMATIC_INPUT = 6,
    ZT_WIRE_SHOWN = 7,
    ZT_WIRE_SIZED_BY = 8,
} ZtWireKind;

typedef struct {
    uint32_t channel;
    uint8_t kind;
    uint32_t length;
    const uint8_t *payload;
} ZtFrame;

typedef enum { ZT_WIRE_MORE, ZT_WIRE_READY, ZT_WIRE_TOO_LARGE } ZtWireRead;

void zt_wire_append_read(GByteArray *input, size_t *consumed, const uint8_t *bytes, guint length);
ZtWireRead zt_wire_line(const uint8_t *bytes, size_t length, size_t *line_length);
ZtWireRead zt_wire_frame(const uint8_t *bytes, size_t length, ZtFrame *frame);
GBytes *zt_wire_encode(uint32_t channel, ZtWireKind kind, const void *payload, size_t length);
uint16_t zt_wire_u16(const uint8_t *bytes);
void zt_wire_put_u16(uint8_t *bytes, uint16_t value);
void zt_wire_put_u32(uint8_t *bytes, uint32_t value);

#endif
