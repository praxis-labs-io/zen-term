#include <gtk/gtk.h>
#include <gdk/wayland/gdkwayland.h>
#include <glib-unix.h>

#include "external_io.h"
#include "fixture.h"
#include "gtk_keyboard.h"
#include "window_attachment.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <unistd.h>

typedef enum {
    SHARED_WAIT_REPLAY, SHARED_CAPTURE_REPLAY, SHARED_QUERY,
    SHARED_WAIT_LIVE, SHARED_TYPE_MARKER, SHARED_CAPTURE_LIVE, SHARED_DONE,
} SharedSmokePhase;

typedef struct {
    GMainLoop *loop;
    GtkWindow *window;
    GtkWidget *view;
    ghostty_app_t app;
    ghostty_surface_t surface;
    WindowAttachment *link;
    bool closing, attach_smoke, smoke_complete, replay_ready, log_input;
    SharedSmokePhase shared_phase;
    int wake_fd;
    int result;
    const char *capture_path, *shared_nonce;
    guint watchdog, shared_input;
    int initial_window_width, initial_window_height;
    int initial_frame_width, initial_frame_height;
} window_host_s;

typedef struct {
    GtkWidget parent;
    window_host_s *host;
    GskRenderNode *frame_node;
    bool smoke_marker_ink;
    bool logged_frame_kind;
    bool presented_dmabuf;
    int width, height;
    double scale;
} FrameView;

typedef GtkWidgetClass FrameViewClass;

G_DEFINE_TYPE(FrameView, frame_view, GTK_TYPE_WIDGET)

static gboolean close_requested(GtkWindow *window, gpointer userdata);

static void wakeup(void *userdata) {
    const window_host_s *host = userdata;
    int result;
    do {
        result = eventfd_write(host->wake_fd, 1);
    } while (result == -1 && errno == EINTR);
    // A saturated counter is already readable.
    if (result == -1 && errno != EAGAIN) g_error("Ghostty wakeup: %s", g_strerror(errno));
}

static gboolean tick_app(gint fd, GIOCondition condition, gpointer userdata) {
    window_host_s *host = userdata;
    eventfd_t pending;
    int result;
    do {
        result = eventfd_read(fd, &pending);
    } while (result == -1 && errno == EINTR);
    if (result == -1) g_error("Ghostty wakeup read (%d): %s", condition, g_strerror(errno));
    ghostty_app_tick(host->app);
    return G_SOURCE_CONTINUE;
}

static bool action(ghostty_app_t app, ghostty_target_s target, ghostty_action_s value) {
    window_host_s *host = ghostty_app_userdata(app);
    if (value.tag != GHOSTTY_ACTION_RENDER || target.tag != GHOSTTY_TARGET_SURFACE
        || target.target.surface != host->surface || host->closing) return false;
    gtk_widget_queue_draw(host->view);
    return true;
}

static void release_frame(gpointer data) {
    ghostty_linux_frame_release(data);
}

static double view_surface_scale(GtkWidget *widget) {
    GtkNative *native = gtk_widget_get_native(widget);
    if (native) {
        GdkSurface *surface = gtk_native_get_surface(native);
        if (surface) {
            const double scale = gdk_surface_get_scale(surface);
            if (scale > 0.0) return scale;
        }
    }
    const int factor = gtk_widget_get_scale_factor(widget);
    return factor > 0 ? (double)factor : 1.0;
}

static uint32_t snapped_px(int logical, double scale) {
    const double px = (double)logical * scale;
    return px >= 1.0 ? (uint32_t)(px + 0.5) : 1;
}

static GskRenderNode *frame_node(FrameView *view, ghostty_linux_frame_t frame,
                                 const ghostty_linux_frame_info_s *info) {
    GdkTexture *texture = NULL;
    if (info->kind == GHOSTTY_LINUX_FRAME_DMABUF) {
        const ghostty_linux_frame_dmabuf_s *d = &info->data.dmabuf;
        GdkDmabufTextureBuilder *builder = gdk_dmabuf_texture_builder_new();
        gdk_dmabuf_texture_builder_set_display(builder, gtk_widget_get_display(GTK_WIDGET(view)));
        gdk_dmabuf_texture_builder_set_width(builder, info->width);
        gdk_dmabuf_texture_builder_set_height(builder, info->height);
        gdk_dmabuf_texture_builder_set_fourcc(builder, d->fourcc);
        gdk_dmabuf_texture_builder_set_modifier(builder, d->modifier);
        gdk_dmabuf_texture_builder_set_premultiplied(builder, d->premultiplied);
        gdk_dmabuf_texture_builder_set_n_planes(builder, d->num_planes);
        for (uint8_t i = 0; i < d->num_planes; ++i) {
            gdk_dmabuf_texture_builder_set_fd(builder, i, d->fds[i]);
            gdk_dmabuf_texture_builder_set_offset(builder, i, (guint)d->offsets[i]);
            gdk_dmabuf_texture_builder_set_stride(builder, i, (guint)d->strides[i]);
        }
        g_autoptr(GError) error = NULL;
        texture = gdk_dmabuf_texture_builder_build(builder, release_frame, frame, &error);
        g_object_unref(builder);
        if (!texture) {
            fprintf(stderr, "GdkDmabufTextureBuilder failed (%s); falling back to CPU memory frames\n",
                    error ? error->message : "unknown");
            ghostty_linux_frame_release(frame);
            ghostty_surface_report_presentation_health(view->host->surface, false);
            return NULL;
        }
        view->presented_dmabuf = true;
        if (!view->logged_frame_kind) {
            printf("presentation: DMA-BUF zero-copy (fourcc=0x%08x, modifier=0x%016llx, planes=%u)\n",
                   d->fourcc, (unsigned long long)d->modifier, d->num_planes);
            view->logged_frame_kind = true;
        }
    } else {
        const ghostty_linux_frame_memory_s *m = &info->data.memory;
        // The texture can outlive both this snapshot and the view's reference.
        GBytes *bytes = g_bytes_new_with_free_func(m->pixels, m->len, release_frame, frame);
        texture = gdk_memory_texture_new(info->width, info->height, GDK_MEMORY_R8G8B8A8_PREMULTIPLIED,
                                         bytes, m->stride);
        g_bytes_unref(bytes);
        if (!view->logged_frame_kind) {
            puts("presentation: CPU memory RGBA8 readback");
            view->logged_frame_kind = true;
        }
    }

    // Ghostty returns the bottom row first. Flip in the snapshot, not in a CPU copy.
    const float width = (float)((double)info->width / view->scale);
    const float height = (float)((double)info->height / view->scale);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gtk_snapshot_translate(snapshot, &GRAPHENE_POINT_INIT(0, height));
    gtk_snapshot_scale(snapshot, 1, -1);
    gtk_snapshot_append_texture(snapshot, texture, &GRAPHENE_RECT_INIT(0, 0, width, height));
    g_object_unref(texture);
    return gtk_snapshot_free_to_node(snapshot);
}

static bool attachment_marker_ink(const FrameView *view, const ghostty_linux_frame_info_s *info, bool replay) {
    if (info->kind != GHOSTTY_LINUX_FRAME_MEMORY) return true;
    const ghostty_linux_frame_memory_s *m = &info->data.memory;
    const uint32_t width = MIN(info->width, snapped_px(view->width, view->scale));
    const uint32_t height = MIN(info->height, snapped_px(view->height, view->scale));
    size_t ink = 0;
    // The scratch prints magenta replay and green live markers. The buffer's last rows are the visible top.
    for (uint32_t y = info->height - height; y < info->height; ++y) {
        const uint8_t *row = m->pixels + y * m->stride;
        for (uint32_t x = 0; x < width; ++x) {
            const uint8_t *p = row + x * 4;
            const bool marker = replay ? p[0] > 192 && p[1] < 64 && p[2] > 192
                                       : p[0] < 64 && p[1] > 192 && p[2] < 64;
            if (marker && p[3] == 255 && ++ink > 32) return true;
        }
    }
    return false;
}

static void frame_view_snapshot(GtkWidget *widget, GtkSnapshot *snapshot) {
    FrameView *view = (FrameView *)widget;
    window_host_s *host = view->host;
    if (host->closing || !view->scale) return;
    const ghostty_surface_size_s canvas = ghostty_surface_size(host->surface);
    ghostty_linux_frame_info_s info;
    ghostty_linux_frame_t frame = ghostty_surface_take_frame(host->surface, &info);
    if (frame) {
        if (!valid_frame(&info)) {
            fputs("invalid Ghostty frame metadata\n", stderr);
            host->result = EXIT_FAILURE;
            close_requested(host->window, host);
        } else if (info.width == canvas.width_px && info.height == canvas.height_px) {
            const bool replay = host->shared_nonce && host->shared_phase <= SHARED_QUERY;
            GskRenderNode *next = frame_node(view, frame, &info);
            frame = NULL;
            if (next) {
                g_clear_pointer(&view->frame_node, gsk_render_node_unref);
                view->smoke_marker_ink = host->attach_smoke && attachment_marker_ink(view, &info, replay);
                view->frame_node = next;
            }
        }
        if (frame) ghostty_linux_frame_release(frame);
    }
    if (view->frame_node && !host->closing) {
        gtk_snapshot_push_clip(snapshot, &GRAPHENE_RECT_INIT(0, 0, view->width, view->height));
        gtk_snapshot_append_node(snapshot, view->frame_node);
        gtk_snapshot_pop(snapshot);
    }
}

static void frame_view_size_allocate(GtkWidget *widget, int width, int height, int baseline) {
    (void)baseline;
    FrameView *view = (FrameView *)widget;
    const double scale = view_surface_scale(widget);
    if (width < 1 || height < 1 || view->host->closing) return;
    if (width == view->width && height == view->height && scale == view->scale) return;

    const bool first_allocation = view->scale == 0.0;
    const bool scale_changed = view->scale != scale;
    if (!view->host->link || scale_changed) g_clear_pointer(&view->frame_node, gsk_render_node_unref);
    view->width = width;
    view->height = height;
    view->scale = scale;
    if (view->host->link) {
        window_attachment_layout(view->host->link, width, height, scale);
    } else {
        if (scale_changed) ghostty_surface_set_content_scale(view->host->surface, scale, scale);
        ghostty_surface_set_size(view->host->surface, snapped_px(width, scale), snapped_px(height, scale));
        if (first_allocation) ghostty_surface_external_output(view->host->surface, fixture, sizeof(fixture) - 1);
    }
}

static void scale_changed(GObject *object, GParamSpec *property, gpointer userdata) {
    (void)object;
    (void)property;
    gtk_widget_queue_allocate(GTK_WIDGET(userdata));
}

static void frame_view_dispose(GObject *object) {
    FrameView *view = (FrameView *)object;
    g_clear_pointer(&view->frame_node, gsk_render_node_unref);
    G_OBJECT_CLASS(frame_view_parent_class)->dispose(object);
}

static void frame_view_class_init(FrameViewClass *class) {
    G_OBJECT_CLASS(class)->dispose = frame_view_dispose;
    class->snapshot = frame_view_snapshot;
    class->size_allocate = frame_view_size_allocate;
}

static void frame_view_init(FrameView *view) {
    g_signal_connect(view, "notify::scale-factor", G_CALLBACK(scale_changed), view);
}

static void sync_viewer(window_host_s *host) {
    if (host->closing) return;
    GdkSurface *toplevel = gtk_native_get_surface(GTK_NATIVE(host->window));
    const GdkToplevelState hidden = GDK_TOPLEVEL_STATE_MINIMIZED | GDK_TOPLEVEL_STATE_SUSPENDED;
    const bool shown = gtk_widget_get_mapped(host->view) && !(gdk_toplevel_get_state(GDK_TOPLEVEL(toplevel)) & hidden);
    if (host->link) window_attachment_show(host->link, shown);
    ghostty_surface_set_focus(host->surface,
        shown && gtk_window_is_active(host->window) && gtk_widget_has_focus(host->view));
}

static void viewer_mapped(GtkWidget *widget, gpointer userdata) {
    (void)widget;
    sync_viewer(userdata);
}

static void viewer_changed(GObject *object, GParamSpec *property, gpointer userdata) {
    (void)object;
    (void)property;
    sync_viewer(userdata);
}

static gboolean close_requested(GtkWindow *window, gpointer userdata) {
    window_host_s *host = userdata;
    if (host->closing) return TRUE;
    host->closing = true;
    if (host->link) {
        window_attachment_close(host->link);
        gtk_widget_set_visible(GTK_WIDGET(window), FALSE);
    } else {
        g_main_loop_quit(host->loop);
    }
    return TRUE;
}

static void attachment_stopped(void *userdata, bool success) {
    window_host_s *host = userdata;
    host->closing = true;
    if (!success) host->result = EXIT_FAILURE;
    g_main_loop_quit(host->loop);
}

static void smoke_key(window_host_s *host, guint code, guint symbol) {
    const gtk_key_s key = {code, symbol, symbol, 0, 0};
    gtk_keyboard_send(host->surface, GHOSTTY_ACTION_PRESS, key);
    gtk_keyboard_send(host->surface, GHOSTTY_ACTION_RELEASE, key);
}

static void query_key(window_host_s *host) {
    // XKB codes for A and Return. Only this newly created view receives the events.
    smoke_key(host, 38, GDK_KEY_a);
    smoke_key(host, 36, GDK_KEY_Return);
}

static void attachment_smoke_progress(void *userdata, bool complete) {
    window_host_s *host = userdata;
    if (complete) {
        host->smoke_complete = true;
        gtk_widget_queue_draw(host->view);
    } else {
        host->replay_ready = true;
        if (host->shared_nonce) gtk_widget_queue_draw(host->view);
        else query_key(host);
    }
}

static GdkTexture *capture_frame(FrameView *view) {
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gtk_snapshot_scale(snapshot, (float)view->scale, (float)view->scale);
    gtk_snapshot_push_clip(snapshot, &GRAPHENE_RECT_INIT(0, 0, view->width, view->height));
    gtk_snapshot_append_node(snapshot, view->frame_node);
    gtk_snapshot_pop(snapshot);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    GskRenderer *renderer = gtk_native_get_renderer(GTK_NATIVE(view->host->window));
    GdkTexture *capture = gsk_renderer_render_texture(renderer, node, NULL);
    gsk_render_node_unref(node);
    return capture;
}

static bool save_attachment_capture(FrameView *view) {
    g_autoptr(GdkTexture) capture = capture_frame(view);
    if (!gdk_texture_save_to_png(capture, view->host->capture_path)) return false;
    puts("Captured the GTK terminal frame");
    return true;
}

static void attachment_after_paint(GdkFrameClock *clock, FrameView *view) {
    (void)clock;
    window_host_s *host = view->host;
    if (host->closing || !view->frame_node || !view->smoke_marker_ink) return;
    if (host->shared_nonce && host->shared_phase == SHARED_WAIT_REPLAY && host->replay_ready) {
        puts("Painted the replay marker in the GTK window");
        host->shared_phase = SHARED_CAPTURE_REPLAY;
    } else if (host->smoke_complete && (!host->shared_nonce || host->shared_phase == SHARED_WAIT_LIVE)) {
        puts("Painted the attachment marker in the GTK window");
        if (host->shared_nonce) {
            host->shared_phase = SHARED_TYPE_MARKER;
        } else {
            if (!host->capture_path || save_attachment_capture(view)) host->result = EXIT_SUCCESS;
            gtk_window_close(host->window);
        }
    }
}

static bool send_shell_marker(window_host_s *host) {
    g_autofree char *command = g_strdup_printf("echo key-''%s", host->shared_nonce);
    GdkDisplay *display = gtk_widget_get_display(host->view);
    g_autofree guint *codes = g_new(guint, strlen(command));
    for (size_t i = 0; command[i]; ++i) {
        g_autofree GdkKeymapKey *keys = NULL;
        int count = 0;
        if (!gdk_display_map_keyval(display, gdk_unicode_to_keyval(command[i]), &keys, &count)) return false;
        int j = 0;
        while (j < count && (keys[j].group != 0 || keys[j].level != 0)) ++j;
        if (j == count) return false;
        codes[i] = keys[j].keycode;
    }
    for (size_t i = 0; command[i]; ++i) smoke_key(host, codes[i], gdk_unicode_to_keyval(command[i]));
    smoke_key(host, 36, GDK_KEY_Return);
    return true;
}

static gboolean shared_smoke_input(gint fd, GIOCondition condition, gpointer userdata) {
    (void)condition;
    window_host_s *host = userdata;
    FrameView *view = (FrameView *)host->view;
    char command;
    ssize_t count = read(fd, &command, 1);
    if (count == 1 && !host->closing) {
        switch (command) {
            case 'r':
                gtk_window_set_default_size(host->window, view->width + 120, view->height + 80);
                return G_SOURCE_CONTINUE;
            case 't':
                if (host->shared_phase == SHARED_QUERY) {
                    host->shared_phase = SHARED_WAIT_LIVE;
                    view->smoke_marker_ink = false;
                    query_key(host);
                    return G_SOURCE_CONTINUE;
                }
                break;
            case 'm':
                if (host->shared_phase == SHARED_TYPE_MARKER && send_shell_marker(host)) {
                    host->shared_phase = SHARED_CAPTURE_LIVE;
                    return G_SOURCE_CONTINUE;
                }
                break;
            case 'p':
                if (view->frame_node && (host->shared_phase == SHARED_CAPTURE_REPLAY ||
                    host->shared_phase == SHARED_CAPTURE_LIVE || host->shared_phase == SHARED_DONE) &&
                    save_attachment_capture(view)) {
                    host->shared_phase = host->shared_phase == SHARED_CAPTURE_REPLAY ? SHARED_QUERY : SHARED_DONE;
                    return G_SOURCE_CONTINUE;
                }
                break;
            case 'q':
                if (host->shared_phase == SHARED_DONE) host->result = EXIT_SUCCESS;
                break;
            default: break;
        }
    }
    if (host->result != EXIT_SUCCESS) fputs("Unexpected command, capture error or incomplete shared smoke\n", stderr);
    host->shared_input = 0;
    close_requested(host->window, host);
    return G_SOURCE_REMOVE;
}

static gboolean smoke_timed_out(gpointer userdata) {
    window_host_s *host = userdata;
    host->watchdog = 0;
    host->result = EXIT_FAILURE;
    if (host->shared_nonce) fputs("Timed out waiting for shared smoke completion\n", stderr);
    else if (host->attach_smoke) fputs("Timed out waiting for attachment smoke markers\n", stderr);
    else fprintf(stderr, "timed out waiting for %s fixture snapshot\n",
                 host->initial_window_width ? "resized" : "initial");
    close_requested(host->window, host);
    return G_SOURCE_REMOVE;
}

static void smoke_after_paint(GdkFrameClock *clock, FrameView *view) {
    (void)clock;
    window_host_s *host = view->host;
    if (!view->frame_node) return;

    GdkSurface *window_surface = gtk_native_get_surface(GTK_NATIVE(host->window));
    const int window_width = gdk_surface_get_width(window_surface);
    const int window_height = gdk_surface_get_height(window_surface);
    const double surface_scale = gdk_surface_get_scale(window_surface);
    if ((window_width == host->initial_window_width && window_height == host->initial_window_height)
        || (view->width == host->initial_frame_width && view->height == host->initial_frame_height)) return;
    if (view->scale != surface_scale || surface_scale <= 0.0) return;

    // Render the on-screen terminal node in device pixels, without any desktop content.
    GdkTexture *capture = capture_frame(view);

    const int width = gdk_texture_get_width(capture);
    const int height = gdk_texture_get_height(capture);
    const size_t stride = (size_t)width * 4;
    g_autofree uint8_t *pixels = g_malloc(stride * height);
    gdk_texture_download(capture, pixels, stride);
    size_t top_ink = 0, bottom_ink = 0;
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            // The native download format on x86_64 is premultiplied BGRA8.
            const uint8_t *pixel = pixels + y * stride + x * 4;
            if (pixel[0] < 64 && pixel[1] > 192 && pixel[2] < 64 && pixel[3] == 255) {
                if (y < height / 2) ++top_ink;
                else ++bottom_ink;
            }
        }
    }
    const int expected_w = (int)snapped_px(view->width, view->scale);
    const int expected_h = (int)snapped_px(view->height, view->scale);
    if (abs(width - expected_w) > 1 || abs(height - expected_h) > 1 || bottom_ink > 32) {
        fprintf(stderr, "wrong snapshot dimensions or orientation: %dx%d (expected %dx%d at %.2fx), top ink=%zu, bottom ink=%zu\n",
                width, height, expected_w, expected_h, view->scale, top_ink, bottom_ink);
        g_main_loop_quit(host->loop);
    } else if (top_ink > 32) {
        printf("%s paint: Wayland window %dx%d logical; %.2fx fixture snapshot %dx%d pixels; top ink=%zu; dmabuf=%s\n",
               host->initial_window_width ? "resized" : "initial", window_width, window_height,
               view->scale, width, height, top_ink, view->presented_dmabuf ? "yes" : "no");
        if (!host->initial_window_width) {
            host->initial_window_width = window_width;
            host->initial_window_height = window_height;
            host->initial_frame_width = view->width;
            host->initial_frame_height = view->height;
            gtk_window_set_default_size(host->window, 560, 300);
        } else if (!gdk_texture_save_to_png(capture, host->capture_path)) {
            fprintf(stderr, "could not save %s\n", host->capture_path);
            g_main_loop_quit(host->loop);
        } else {
            printf("saved window content to %s\n", host->capture_path);
            host->result = EXIT_SUCCESS;
            gtk_window_close(host->window);
        }
    }
    g_object_unref(capture);
}

static void fixture_bytes(void *userdata, external_io_bytes_e kind, GBytes *bytes) {
    const window_host_s *host = userdata;
    if (host && host->log_input) {
        gsize len = 0;
        const uint8_t *data = g_bytes_get_data(bytes, &len);
        printf("input(%s, %zu):", kind == EXTERNAL_IO_TYPED ? "typed" : "auto", (size_t)len);
        for (gsize i = 0; i < len; ++i) printf(" %02x", data[i]);
        putchar('\n');
        fflush(stdout);
    }
    g_bytes_unref(bytes);
}

static bool explicit_address(const char *address) {
    const char *terminal = strrchr(address, '/');
    return terminal && terminal != address && terminal[1] == 't' && terminal[2] >= '1' && terminal[2] <= '9'
        && strspn(terminal + 3, "0123456789bcdfghjkmnpqrstvwxyz") == strlen(terminal + 3);
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    const bool log_input = argc == 2 && strcmp(argv[1], "--log-input") == 0;
    const bool smoke = argc == 3 && strcmp(argv[1], "--smoke") == 0;
    const bool shared_smoke = argc == 6 && strcmp(argv[1], "--shared-smoke") == 0;
    const bool replay_capture = argc == 7 && strcmp(argv[1], "--attach-smoke") == 0 && strcmp(argv[5], "--capture") == 0;
    const bool attach_smoke = shared_smoke || replay_capture ||
        ((argc == 5 || argc == 6) && strcmp(argv[1], "--attach-smoke") == 0);
    const bool attach = (argc == 4 && strcmp(argv[1], "--attach") == 0) || attach_smoke;
    const char *nonce = shared_smoke ? argv[4] : NULL;
    if ((argc != 1 && !log_input && !smoke && !attach) || (attach && (!g_path_is_absolute(argv[2]) || !explicit_address(argv[3])))
        || (nonce && (!*nonce || strlen(nonce) > 24 || strspn(nonce, "0123456789-") != strlen(nonce)))) {
        fprintf(stderr, "usage: %s [--smoke CAPTURE.png | --attach SERVER MACHINE/TERMINAL |\n"
                        "       --attach-smoke SERVER MACHINE/TERMINAL REPLAY [LIVE | --capture CAPTURE.png] |\n"
                        "       --shared-smoke SERVER MACHINE/TERMINAL NONCE CAPTURE.png]\n", argv[0]);
        return EXIT_FAILURE;
    }
    if (!uses_built_ghostty()) {
        fprintf(stderr, "Ghostty external IO export did not load from %s\n", GHOSTTY_LIBRARY_PATH);
        return EXIT_FAILURE;
    }
    if (!gtk_init_check() || !GDK_IS_WAYLAND_DISPLAY(gdk_display_get_default())) {
        fputs("GTK could not open a Wayland display\n", stderr);
        return EXIT_FAILURE;
    }
    // Local bindings such as font zoom can reflow the parser between server SIZE frames.
    char attachment_keybinds[] = "--keybind=clear";
    char *ghostty_argv[] = {argv[0], attach ? attachment_keybinds : NULL, NULL};
    if (ghostty_init(attach ? 2 : 1, ghostty_argv) != 0) {
        fputs("ghostty_init failed\n", stderr);
        return EXIT_FAILURE;
    }
    g_autofree char *title = attach ? g_strdup_printf("Ghostty Linux: %s", argv[3]) : NULL;
    g_autofree char *replay = nonce ? g_strdup_printf("REPLAY-%s", nonce) : NULL;
    g_autofree char *live = nonce ? g_strdup_printf("LIVE-%s", nonce) : NULL;
    window_host_s host = {
        .wake_fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC), .result = EXIT_FAILURE, .shared_nonce = nonce,
        .log_input = log_input,
    };
    if (host.wake_fd < 0) {
        perror("eventfd");
        return EXIT_FAILURE;
    }
    ghostty_config_t config = ghostty_config_new();
    if (!config) {
        fputs("ghostty_config_new failed\n", stderr);
        goto cleanup;
    }
    if (attach) ghostty_config_load_cli_args(config);
    ghostty_config_finalize(config);
    if (ghostty_config_diagnostics_count(config)) {
        const ghostty_diagnostic_s diagnostic = ghostty_config_get_diagnostic(config, 0);
        fprintf(stderr, "Ghostty config: %s\n", diagnostic.message);
        ghostty_config_free(config);
        goto cleanup;
    }
    const ghostty_runtime_config_s runtime = {
        .userdata = &host,
        .wakeup_cb = wakeup,
        .action_cb = action,
        .read_clipboard_cb = read_clipboard,
        .confirm_read_clipboard_cb = confirm_read_clipboard,
        .write_clipboard_cb = write_clipboard,
    };
    host.app = ghostty_app_new(&runtime, config);
    ghostty_config_free(config);
    if (!host.app) {
        fputs("ghostty_app_new failed\n", stderr);
        goto cleanup;
    }
    if (attach) {
        host.attach_smoke = attach_smoke;
        host.link = window_attachment_new((WindowAttachmentOptions){
            .executable = argv[2], .address = argv[3], .userdata = &host, .stopped = attachment_stopped,
            .replay_marker = nonce ? replay : (attach_smoke ? argv[4] : NULL),
            .live_marker = nonce ? live : (argc == 6 ? argv[5] : NULL),
            .smoke_progress = attachment_smoke_progress,
        });
    }
    external_io_sink_s sink = { .userdata = &host, .bytes = fixture_bytes };
    const ghostty_external_io_s external_io = host.link ? window_attachment_external_io(host.link) : external_io_for_sink(&sink);
    ghostty_surface_config_s surface_config = ghostty_surface_config_new();
    surface_config.platform_tag = GHOSTTY_PLATFORM_LINUX;
    surface_config.external_io = &external_io;
    host.surface = ghostty_surface_new(host.app, &surface_config);
    if (host.link) window_attachment_set_surface(host.link, host.surface);
    if (!host.surface || ghostty_surface_foreground_pid(host.surface) != 0) {
        fputs("could not create a Ghostty surface without a foreground process\n", stderr);
        goto cleanup;
    }

    host.loop = g_main_loop_new(NULL, FALSE);
    host.window = GTK_WINDOW(gtk_window_new());
    FrameView *view = g_object_new(frame_view_get_type(), NULL);
    host.view = GTK_WIDGET(view);
    view->host = &host;
    gtk_keyboard_attach(host.view, host.surface);
    gtk_window_set_child(host.window, host.view);
    gtk_window_set_focus(host.window, host.view);
    gtk_window_set_title(host.window, title ? title : "Ghostty Linux Fixture");
    gtk_window_set_default_size(host.window, attach ? 640 : 400, attach ? 400 : 240);
    // Fixed requests keep the smoke windows independent of tiling layout.
    if (smoke || attach_smoke) gtk_window_set_resizable(host.window, FALSE);
    g_signal_connect(host.window, "close-request", G_CALLBACK(close_requested), &host);
    g_signal_connect(host.window, "notify::is-active", G_CALLBACK(viewer_changed), &host);
    g_signal_connect(host.view, "notify::has-focus", G_CALLBACK(viewer_changed), &host);
    g_signal_connect(host.view, "map", G_CALLBACK(viewer_mapped), &host);
    g_signal_connect(host.view, "unmap", G_CALLBACK(viewer_mapped), &host);
    gtk_widget_realize(GTK_WIDGET(host.window));
    GdkSurface *native_surface = gtk_native_get_surface(GTK_NATIVE(host.window));
    g_signal_connect(native_surface, "notify::state", G_CALLBACK(viewer_changed), &host);
    g_signal_connect(native_surface, "notify::scale", G_CALLBACK(scale_changed), host.view);
    const guint wake_source = g_unix_fd_add(host.wake_fd, G_IO_IN, tick_app, &host);
    gtk_widget_set_visible(GTK_WIDGET(host.window), TRUE);
    if (smoke) {
        host.capture_path = argv[2];
        host.watchdog = g_timeout_add_seconds(10, smoke_timed_out, &host);
        g_signal_connect_object(gtk_widget_get_frame_clock(host.view), "after-paint",
                                G_CALLBACK(smoke_after_paint), view, 0);
    } else if (attach_smoke) {
        host.watchdog = g_timeout_add_seconds(shared_smoke ? 180 : 30, smoke_timed_out, &host);
        if (shared_smoke) {
            host.capture_path = argv[5];
            host.shared_input = g_unix_fd_add(STDIN_FILENO, G_IO_IN | G_IO_HUP | G_IO_ERR, shared_smoke_input, &host);
        } else if (replay_capture) {
            host.capture_path = argv[6];
        }
        g_signal_connect_object(gtk_widget_get_frame_clock(host.view), "after-paint",
                                G_CALLBACK(attachment_after_paint), view, 0);
    } else {
        host.result = EXIT_SUCCESS;
    }
    g_main_loop_run(host.loop);
    host.closing = true;
    g_clear_handle_id(&host.watchdog, g_source_remove);
    g_clear_handle_id(&host.shared_input, g_source_remove);
    g_source_remove(wake_source);
    gtk_window_destroy(host.window);
    g_main_loop_unref(host.loop);

cleanup:
    if (host.surface) ghostty_surface_free(host.surface);
    window_attachment_free(host.link);
    if (host.app) ghostty_app_free(host.app);
    // The renderer and I/O threads can signal until the surface has been freed.
    close(host.wake_fd);
    if (host.result == EXIT_SUCCESS) puts("closed the window and freed the Ghostty surface and app");
    return host.result;
}
