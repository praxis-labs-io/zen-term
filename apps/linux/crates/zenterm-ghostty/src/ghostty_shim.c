#include "gtk_keyboard.h"
#include "gtk_pointer.h"

#include <glib/gstdio.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern void zt_wakeup(void *);
extern void zt_render(void *);
extern void zt_write(void *, const uint8_t *, size_t);
extern void zt_automatic(void *, const uint8_t *, size_t);
extern void zt_resize(void *, uint16_t, uint16_t, uint32_t, uint32_t);
extern void zt_focus(void *, bool);
extern void zt_title(void *, const char *);
extern void zt_status(void *, int, int, const char *, const char *, const char *);
extern void zt_notification(void *, const char *, const char *);
extern void zt_command_finished(void *, int16_t, uint64_t);

typedef struct {
    ghostty_app_t app;
    ghostty_surface_t surface;
    gtk_keyboard_t *keyboard;
    gtk_pointer_t *pointer;
    GtkWidget *widget;
    GCancellable *reads;
    void *userdata;
} zt_ghostty_t;

typedef struct {
    zt_ghostty_t *g;
    void *request;
} clipboard_read_t;

typedef struct {
    int32_t kind;
    uint32_t width;
    uint32_t height;
    uint32_t fourcc;
    uint64_t modifier;
    bool premultiplied;
    uint8_t num_planes;
    int32_t fds[4];
    int32_t offsets[4];
    int32_t strides[4];
    const uint8_t *pixels;
    size_t len;
    size_t stride;
} zt_frame_info_t;

static const char text_mime[] = "text/plain";

static void shim_wakeup(void *userdata) {
    zt_ghostty_t *g = userdata;
    zt_wakeup(g->userdata);
}

static bool shim_action(ghostty_app_t app, ghostty_target_s target, ghostty_action_s value) {
    zt_ghostty_t *g = ghostty_app_userdata(app);
    if (target.tag != GHOSTTY_TARGET_SURFACE) return false;
    switch (value.tag) {
        case GHOSTTY_ACTION_RENDER:
            zt_render(g->userdata);
            return true;
        case GHOSTTY_ACTION_SET_TITLE:
            zt_title(g->userdata, value.action.set_title.title);
            return true;
        case GHOSTTY_ACTION_PROGRAM_STATUS: {
            const ghostty_action_program_status_s s = value.action.program_status;
            zt_status(g->userdata, s.state, s.kind, s.app, s.msg, s.title);
            return true;
        }
        case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
            zt_notification(
                g->userdata, value.action.desktop_notification.title, value.action.desktop_notification.body
            );
            return true;
        case GHOSTTY_ACTION_COMMAND_FINISHED:
            zt_command_finished(
                g->userdata, value.action.command_finished.exit_code, value.action.command_finished.duration
            );
            return true;
        default: return false;
    }
}

static GdkClipboard *clipboard_of(zt_ghostty_t *g, ghostty_clipboard_e kind) {
    GdkDisplay *display = gtk_widget_get_display(g->widget);
    return kind == GHOSTTY_CLIPBOARD_STANDARD ? gdk_display_get_clipboard(display)
                                              : gdk_display_get_primary_clipboard(display);
}

// A cancelled read outlived its surface, so it touches nothing but its own request record.
static void clipboard_text_read(GObject *source, GAsyncResult *result, void *data) {
    clipboard_read_t *read = data;
    g_autoptr(GError) error = NULL;
    g_autofree char *text = gdk_clipboard_read_text_finish(GDK_CLIPBOARD(source), result, &error);
    if (!g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
        const ghostty_clipboard_content_s content = {
            .mime = text_mime, .data = text ? text : "", .len = text ? strlen(text) : 0,
        };
        const ghostty_clipboard_complete_s complete = {.contents = &content, .contents_len = 1};
        ghostty_surface_complete_clipboard_request(read->g->surface, &complete, read->request);
    }
    g_free(read);
}

static ghostty_clipboard_read_result_e shim_read_cb(
    void *userdata, ghostty_clipboard_e kind, void *request, const char *const *mimes, size_t count, bool list
) {
    zt_ghostty_t *g = userdata;
    if (list || count != 1 || strcmp(mimes[0], text_mime) != 0) return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED;
    if (!g->widget) return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE;
    clipboard_read_t *read = g_new(clipboard_read_t, 1);
    *read = (clipboard_read_t){g, request};
    gdk_clipboard_read_text_async(clipboard_of(g, kind), g->reads, clipboard_text_read, read);
    return GHOSTTY_CLIPBOARD_READ_STARTED;
}

// A person's paste goes through. A program's read of the clipboard is denied, which answers it.
static void shim_confirm_cb(
    void *userdata, const ghostty_clipboard_confirm_s *confirm, void *request, ghostty_clipboard_request_e kind
) {
    zt_ghostty_t *g = userdata;
    if (kind == GHOSTTY_CLIPBOARD_REQUEST_OSC_52_READ || kind == GHOSTTY_CLIPBOARD_REQUEST_KITTY_READ
        || kind == GHOSTTY_CLIPBOARD_REQUEST_LIST) {
        ghostty_surface_deny_clipboard_request(g->surface, request);
        return;
    }
    const ghostty_clipboard_complete_s complete = {
        .contents = confirm->contents,
        .contents_len = confirm->contents_len,
        .available = confirm->available,
        .available_len = confirm->available_len,
        .confirmed = true,
    };
    ghostty_surface_complete_clipboard_request(g->surface, &complete, request);
}

static void shim_write_cb(
    void *userdata, ghostty_clipboard_e kind, const ghostty_clipboard_content_s *contents, size_t count, bool confirm
) {
    (void)confirm;
    zt_ghostty_t *g = userdata;
    if (!g->widget) return;
    for (size_t i = 0; i < count; ++i) {
        if (strcmp(contents[i].mime, text_mime) != 0) continue;
        g_autofree char *text = g_strndup(contents[i].data, contents[i].len);
        gdk_clipboard_set_text(clipboard_of(g, kind), text);
        return;
    }
}

// libghostty reads a config only from a file.
static ghostty_config_t config_from(const char *text) {
    ghostty_config_t config = ghostty_config_new();
    if (!config) return NULL;
    g_autofree char *path = NULL;
    const int fd = text ? g_file_open_tmp("zenterm-XXXXXX.ghostty", &path, NULL) : -1;
    if (fd >= 0) {
        g_close(fd, NULL);
        if (g_file_set_contents(path, text, -1, NULL)) ghostty_config_load_file(config, path);
        g_unlink(path);
    }
    ghostty_config_finalize(config);
    return config;
}

int zt_ghostty_init(void) {
    static char prog[] = "zenterm-linux";
    static char *argv[] = { prog, NULL };
    return ghostty_init(1, argv);
}

zt_ghostty_t *zt_ghostty_create(GtkWidget *widget, void *userdata, const char *config_text) {
    zt_ghostty_t *g = calloc(1, sizeof(*g));
    if (!g) return NULL;
    g->userdata = userdata;
    g->widget = widget;

    ghostty_config_t config = config_from(config_text);
    if (!config) {
        free(g);
        return NULL;
    }
    const ghostty_runtime_config_s runtime = {
        .userdata = g,
        .supports_selection_clipboard = true,
        .wakeup_cb = shim_wakeup,
        .action_cb = shim_action,
        .read_clipboard_cb = shim_read_cb,
        .confirm_read_clipboard_cb = shim_confirm_cb,
        .write_clipboard_cb = shim_write_cb,
    };
    g->app = ghostty_app_new(&runtime, config);
    ghostty_config_free(config);
    if (!g->app) {
        free(g);
        return NULL;
    }

    const ghostty_external_io_s external_io = {
        .userdata = userdata,
        .write = zt_write,
        .automatic = zt_automatic,
        .focus = zt_focus,
        .resize = zt_resize,
    };
    ghostty_surface_config_s surface_config = ghostty_surface_config_new();
    surface_config.platform_tag = GHOSTTY_PLATFORM_LINUX;
    surface_config.userdata = g;
    surface_config.external_io = &external_io;
    g->surface = ghostty_surface_new(g->app, &surface_config);
    if (!g->surface) {
        ghostty_app_free(g->app);
        free(g);
        return NULL;
    }
    g->reads = g_cancellable_new();
    g->keyboard = gtk_keyboard_attach(widget, g->surface);
    g->pointer = gtk_pointer_attach(widget, g->surface);
    return g;
}

void zt_ghostty_apply_config(zt_ghostty_t *g, const char *config_text) {
    ghostty_config_t config = config_from(config_text);
    if (!config) return;
    ghostty_app_update_config(g->app, config);
    ghostty_surface_update_config(g->surface, config);
    ghostty_config_free(config);
}

void zt_ghostty_set_scroll_multiplier(zt_ghostty_t *g, double multiplier) {
    if (g && g->widget) gtk_pointer_set_scroll_multiplier(g->pointer, multiplier);
}

void zt_ghostty_tick(zt_ghostty_t *g) {
    if (g && g->app) ghostty_app_tick(g->app);
}

void zt_ghostty_set_scale(zt_ghostty_t *g, double scale) {
    if (g) ghostty_surface_set_content_scale(g->surface, scale, scale);
}

void zt_ghostty_set_size(zt_ghostty_t *g, uint32_t width_px, uint32_t height_px) {
    if (g) ghostty_surface_set_size(g->surface, width_px, height_px);
}

ghostty_surface_size_s zt_ghostty_surface_size(zt_ghostty_t *g) {
    return ghostty_surface_size(g->surface);
}

char *zt_ghostty_read_screen(zt_ghostty_t *g) {
    const ghostty_selection_s screen = {
        .top_left = {.tag = GHOSTTY_POINT_SCREEN, .coord = GHOSTTY_POINT_COORD_TOP_LEFT},
        .bottom_right = {.tag = GHOSTTY_POINT_SCREEN, .coord = GHOSTTY_POINT_COORD_BOTTOM_RIGHT},
    };
    ghostty_text_s text;
    if (!g || !ghostty_surface_read_text(g->surface, screen, &text)) return NULL;
    char *result = text.text_len ? g_strndup(text.text, text.text_len) : g_strdup("");
    ghostty_surface_free_text(g->surface, &text);
    return result;
}

char *zt_ghostty_read_selection(zt_ghostty_t *g) {
    ghostty_text_s text;
    if (!ghostty_surface_has_selection(g->surface) || !ghostty_surface_read_selection(g->surface, &text)) return NULL;
    char *result = g_strndup(text.text, text.text_len);
    ghostty_surface_free_text(g->surface, &text);
    return result;
}

bool zt_ghostty_binding_action(zt_ghostty_t *g, const char *action) {
    return ghostty_surface_binding_action(g->surface, action, strlen(action));
}

void zt_ghostty_paste_text(zt_ghostty_t *g, const char *text, size_t len) {
    ghostty_surface_paste_text(g->surface, text, len);
}

void zt_ghostty_feed(zt_ghostty_t *g, const uint8_t *data, size_t len) {
    if (!g || !g->surface || !data || !len) return;
    ghostty_surface_external_output(g->surface, data, len);
    ghostty_surface_draw(g->surface);
}

// Safe off the GTK thread. It can wait on the app's mailbox, which only the GTK thread's ticks drain.
void zt_ghostty_feed_external(zt_ghostty_t *g, const uint8_t *data, size_t len) {
    ghostty_surface_external_output(g->surface, data, len);
}

ghostty_linux_frame_t zt_ghostty_take_frame(zt_ghostty_t *g, zt_frame_info_t *out) {
    if (!g || !g->surface || !out) return NULL;
    ghostty_linux_frame_info_s info;
    ghostty_linux_frame_t frame = ghostty_surface_take_frame(g->surface, &info);
    if (!frame) return NULL;
    *out = (zt_frame_info_t){0};
    out->kind = (int32_t)info.kind;
    out->width = info.width;
    out->height = info.height;
    if (info.kind == GHOSTTY_LINUX_FRAME_DMABUF) {
        out->fourcc = info.data.dmabuf.fourcc;
        out->modifier = info.data.dmabuf.modifier;
        out->premultiplied = info.data.dmabuf.premultiplied;
        out->num_planes = info.data.dmabuf.num_planes;
        for (int i = 0; i < 4; ++i) {
            out->fds[i] = info.data.dmabuf.fds[i];
            out->offsets[i] = info.data.dmabuf.offsets[i];
            out->strides[i] = info.data.dmabuf.strides[i];
        }
    } else if (info.kind == GHOSTTY_LINUX_FRAME_MEMORY) {
        out->pixels = info.data.memory.pixels;
        out->len = info.data.memory.len;
        out->stride = info.data.memory.stride;
    }
    return frame;
}

void zt_ghostty_release_frame(ghostty_linux_frame_t frame) {
    if (frame) ghostty_linux_frame_release(frame);
}

void zt_ghostty_report_health(zt_ghostty_t *g, bool healthy) {
    ghostty_surface_report_presentation_health(g->surface, healthy);
    ghostty_surface_draw(g->surface);
}

void zt_ghostty_set_visible(zt_ghostty_t *g, bool visible) {
    ghostty_surface_set_occlusion(g->surface, visible);
}

// The widget is going away, and a feed on another thread may still hold the surface.
void zt_ghostty_detach_widget(zt_ghostty_t *g) {
    if (!g->widget) return;
    g_cancellable_cancel(g->reads);
    gtk_keyboard_detach(g->keyboard);
    gtk_pointer_detach(g->pointer);
    g->widget = NULL;
}

void zt_ghostty_destroy(zt_ghostty_t *g) {
    if (!g) return;
    zt_ghostty_detach_widget(g);
    ghostty_surface_free(g->surface);
    ghostty_app_free(g->app);
    g_object_unref(g->reads);
    free(g);
}
