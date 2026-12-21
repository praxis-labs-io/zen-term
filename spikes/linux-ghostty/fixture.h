#ifndef LINUX_GHOSTTY_FIXTURE_H
#define LINUX_GHOSTTY_FIXTURE_H

#include <ghostty.h>

#include <dlfcn.h>
#include <sys/stat.h>

static const uint8_t fixture[] = "\x1b[?25l\x1b[38;2;0;255;0mGhostty Linux frame fixture\x1b[0m\r\n";

static bool uses_built_ghostty(void) {
    Dl_info image;
    struct stat expected, loaded;
    return dladdr((const void *)ghostty_surface_external_output, &image) != 0
        && stat(GHOSTTY_LIBRARY_PATH, &expected) == 0
        && stat(image.dli_fname, &loaded) == 0
        && expected.st_dev == loaded.st_dev && expected.st_ino == loaded.st_ino;
}

static ghostty_clipboard_read_result_e read_clipboard(
    void *userdata, ghostty_clipboard_e clipboard, void *request,
    const char *const *mime_types, size_t count, bool list_types
) {
    (void)userdata;
    (void)clipboard;
    (void)request;
    (void)mime_types;
    (void)count;
    (void)list_types;
    return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED;
}

static void confirm_read_clipboard(
    void *userdata, const ghostty_clipboard_confirm_s *content,
    void *request, ghostty_clipboard_request_e type
) {
    (void)userdata;
    (void)content;
    (void)request;
    (void)type;
}

static void write_clipboard(
    void *userdata, ghostty_clipboard_e clipboard,
    const ghostty_clipboard_content_s *content, size_t count, bool confirm
) {
    (void)userdata;
    (void)clipboard;
    (void)content;
    (void)count;
    (void)confirm;
}

static inline bool valid_frame(const ghostty_linux_frame_info_s *info) {
    return info->pixels && info->width > 0 && info->height > 0
        && info->format == GHOSTTY_LINUX_FRAME_RGBA8_PREMULTIPLIED
        && info->stride == (size_t)info->width * 4
        && info->len == info->stride * info->height;
}

#endif
