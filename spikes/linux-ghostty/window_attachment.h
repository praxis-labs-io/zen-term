#ifndef LINUX_GHOSTTY_WINDOW_ATTACHMENT_H
#define LINUX_GHOSTTY_WINDOW_ATTACHMENT_H

#include "external_io.h"

typedef struct WindowAttachment WindowAttachment;

typedef struct {
    const char *executable, *address;
    const char *replay_marker, *live_marker;
    void *userdata;
    void (*stopped)(void *userdata, bool success);
    void (*smoke_progress)(void *userdata, bool complete);
} WindowAttachmentOptions;

WindowAttachment *window_attachment_new(WindowAttachmentOptions options);
ghostty_external_io_s window_attachment_external_io(WindowAttachment *link);
void window_attachment_set_surface(WindowAttachment *link, ghostty_surface_t surface);
void window_attachment_layout(WindowAttachment *link, int width, int height, int scale);
void window_attachment_cells_changed(WindowAttachment *link);
void window_attachment_show(WindowAttachment *link, bool shown);
void window_attachment_close(WindowAttachment *link);
void window_attachment_free(WindowAttachment *link);

#endif
