#include <ghostty.h>

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

typedef void (*zt_wakeup_cb)(void *userdata);
typedef void (*zt_render_cb)(void *userdata);

typedef struct {
    ghostty_app_t app;
    ghostty_surface_t surface;
    zt_wakeup_cb wakeup_cb;
    zt_render_cb render_cb;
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
    if (g->wakeup_cb) g->wakeup_cb(g->userdata);
}

static bool shim_action(ghostty_app_t app, ghostty_target_s target, ghostty_action_s value) {
    zt_ghostty_t *g = ghostty_app_userdata(app);
    if (value.tag == GHOSTTY_ACTION_RENDER && target.tag == GHOSTTY_TARGET_SURFACE
        && target.target.surface == g->surface) {
        if (g->render_cb) g->render_cb(g->userdata);
        return true;
    }
    return false;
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
    char prog[] = "linux-rust-host";
    char *argv[] = { prog, NULL };
    return ghostty_init(1, argv);
}

zt_ghostty_t *zt_ghostty_create(zt_wakeup_cb wakeup_cb, zt_render_cb render_cb, void *userdata) {
    zt_ghostty_t *g = calloc(1, sizeof(*g));
    if (!g) return NULL;
    g->wakeup_cb = wakeup_cb;
    g->render_cb = render_cb;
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

    const ghostty_external_io_s external_io = {0};
    ghostty_surface_config_s surface_config = ghostty_surface_config_new();
    surface_config.platform_tag = GHOSTTY_PLATFORM_LINUX;
    surface_config.external_io = &external_io;
    g->surface = ghostty_surface_new(g->app, &surface_config);
    if (!g->surface) {
        ghostty_app_free(g->app);
        free(g);
        return NULL;
    }
    return g;
}

void zt_ghostty_tick(zt_ghostty_t *g) {
    if (g && g->app) ghostty_app_tick(g->app);
}

void zt_ghostty_set_size(zt_ghostty_t *g, uint32_t width_px, uint32_t height_px, double scale) {
    if (!g || !g->surface) return;
    ghostty_surface_set_content_scale(g->surface, scale, scale);
    ghostty_surface_set_size(g->surface, width_px, height_px);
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
    if (g && g->surface) ghostty_surface_report_presentation_health(g->surface, healthy);
}

void zt_ghostty_destroy(zt_ghostty_t *g) {
    if (!g) return;
    if (g->surface) ghostty_surface_free(g->surface);
    if (g->app) ghostty_app_free(g->app);
    free(g);
}
