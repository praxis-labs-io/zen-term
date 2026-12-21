#ifndef ZT_ATTACHMENT_H
#define ZT_ATTACHMENT_H

#include <glib.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct ZtAttachment ZtAttachment;

typedef struct {
    const char *background;
    const char *foreground;
    const char *cursor;
    uint32_t cell_width, cell_height;
    const char *const *palette;
    size_t palette_length;
} ZtViewerDisplay;

typedef struct {
    const char *executable;
    const char *address;
    uint16_t columns, rows;
    bool shown;
    const ZtViewerDisplay *display;
} ZtAttachmentOptions;

typedef enum {
    ZT_ATTACHMENT_BOUND,
    ZT_ATTACHMENT_OUTPUT,
    ZT_ATTACHMENT_SIZE,
    ZT_ATTACHMENT_SIZE_OWNER,
    ZT_ATTACHMENT_STOPPED,
} ZtAttachmentEventKind;

typedef enum {
    ZT_OWNER_THIS_VIEWER,
    ZT_OWNER_MACHINE,
    ZT_OWNER_UNKNOWN_MACHINE,
    ZT_OWNER_NOBODY,
} ZtSizeOwner;

typedef enum {
    ZT_STOP_DETACHED,
    ZT_STOP_DISCONNECTED,
    ZT_STOP_ENDED,
    ZT_STOP_REFUSED,
    ZT_STOP_UNSUPPORTED_GENERATION,
    ZT_STOP_PROTOCOL_ERROR,
    ZT_STOP_LINK_ERROR,
    ZT_STOP_TIMEOUT,
} ZtAttachmentStop;

typedef struct {
    ZtAttachmentEventKind kind;
    union {
        struct { const uint8_t *bytes; size_t length; } output;
        struct { uint16_t columns, rows; } size;
        struct { ZtSizeOwner kind; const char *machine; } owner;
        struct {
            ZtAttachmentStop kind;
            const char *reason, *message;
            bool removed;
            bool has_exit_code, has_signal;
            int32_t exit_code, signal;
        } stop;
    };
} ZtAttachmentEvent;

typedef void (*ZtAttachmentHandler)(ZtAttachment *, const ZtAttachmentEvent *, void *);

// Iterate delivery_context on a dedicated non-GTK thread after publishing the returned handle.
// Credit follows the output handler's return. The handle expires when the STOPPED handler returns.
ZtAttachment *zt_attachment_start(const ZtAttachmentOptions *options, GMainContext *delivery_context,
                                 ZtAttachmentHandler handler, void *userdata, GError **error);
bool zt_attachment_write(ZtAttachment *attachment, const void *bytes, size_t length);
bool zt_attachment_answer(ZtAttachment *attachment, const void *bytes, size_t length);
bool zt_attachment_resize(ZtAttachment *attachment, uint16_t columns, uint16_t rows);
bool zt_attachment_focus(ZtAttachment *attachment, bool focused);
bool zt_attachment_show(ZtAttachment *attachment, bool shown);
bool zt_attachment_report(ZtAttachment *attachment, const ZtViewerDisplay *display);
void zt_attachment_detach(ZtAttachment *attachment);

#endif
