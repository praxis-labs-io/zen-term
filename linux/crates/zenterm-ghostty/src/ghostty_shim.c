#include "gtk_keyboard.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

extern void zt_wakeup(void *);
extern void zt_render(void *);
extern void zt_write(void *, const uint8_t *, size_t);
extern void zt_automatic(void *, const uint8_t *, size_t);
extern void zt_resize(void *, uint16_t, uint16_t, uint32_t, uint32_t);
extern void zt_focus(void *, bool);
extern void zt_title(void *, const char *);
extern void zt_status(void *, int, int, const char *, const char *, const char *);

typedef struct {
    ghostty_app_t app;
    ghostty_surface_t surface;
    gtk_keyboard_t *keyboard;
    void *userdata;
} zt_ghostty_t;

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
        default: return false;
    }
}

static ghostty_clipboard_read_result_e shim_read_cb(
    void *u, ghostty_clipboard_e c, void *r, const char *const *m, size_t n, bool l
) {
    (void)u; (void)c; (void)r; (void)m; (void)n; (void)l;
    return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED;
}

static void shim_confirm_cb(void *u, const ghostty_clipboard_confirm_s *c, void *r, ghostty_clipboard_request_e t) {
    (void)u; (void)c; (void)r; (void)t;
}

static void shim_write_cb(void *u, ghostty_clipboard_e c, const ghostty_clipboard_content_s *x, size_t n, bool f) {
    (void)u; (void)c; (void)x; (void)n; (void)f;
}

int zt_ghostty_init(void) {
    static char prog[] = "zenterm-linux";
    static char *argv[] = { prog, NULL };
    return ghostty_init(1, argv);
}

zt_ghostty_t *zt_ghostty_create(GtkWidget *widget, void *userdata) {
    zt_ghostty_t *g = calloc(1, sizeof(*g));
    if (!g) return NULL;
    g->userdata = userdata;

    ghostty_config_t config = ghostty_config_new();
    if (!config) {
        free(g);
        return NULL;
    }
    ghostty_config_finalize(config);

    const ghostty_runtime_config_s runtime = {
        .userdata = g,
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
    surface_config.external_io = &external_io;
    g->surface = ghostty_surface_new(g->app, &surface_config);
    if (!g->surface) {
        ghostty_app_free(g->app);
        free(g);
        return NULL;
    }
    g->keyboard = gtk_keyboard_attach(widget, g->surface);
    return g;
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

void zt_ghostty_feed(zt_ghostty_t *g, const uint8_t *data, size_t len) {
    if (!g || !g->surface || !data || !len) return;
    ghostty_surface_external_output(g->surface, data, len);
    ghostty_surface_draw(g->surface);
}

void zt_ghostty_canvas_size(zt_ghostty_t *g, uint32_t *width_px, uint32_t *height_px) {
    if (!g || !g->surface) {
        *width_px = 0;
        *height_px = 0;
        return;
    }
    const ghostty_surface_size_s sz = ghostty_surface_size(g->surface);
    *width_px = sz.width_px;
    *height_px = sz.height_px;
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

void zt_ghostty_destroy(zt_ghostty_t *g) {
    if (!g) return;
    gtk_keyboard_detach(g->keyboard);
    ghostty_surface_free(g->surface);
    if (g->app) ghostty_app_free(g->app);
    free(g);
}
