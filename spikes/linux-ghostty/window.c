#include <gtk/gtk.h>
#include <gdk/wayland/gdkwayland.h>
#include <glib-unix.h>

#include "external_io.h"
#include "fixture.h"
#include "gtk_keyboard.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <unistd.h>

typedef struct {
    GMainLoop *loop;
    GtkWindow *window;
    GtkWidget *view;
    ghostty_app_t app;
    ghostty_surface_t surface;
    int wake_fd;
    int result;
    const char *capture_path;
    guint watchdog;
    int initial_window_width, initial_window_height;
    int initial_frame_width, initial_frame_height;
} window_host_s;

typedef struct {
    GtkWidget parent;
    window_host_s *host;
    GskRenderNode *frame_node;
    int width, height, scale;
} FrameView;

typedef GtkWidgetClass FrameViewClass;

G_DEFINE_TYPE(FrameView, frame_view, GTK_TYPE_WIDGET)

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
        || target.target.surface != host->surface) return false;
    gtk_widget_queue_draw(host->view);
    return true;
}

static void release_frame(gpointer data) {
    ghostty_linux_frame_release(data);
}

static GskRenderNode *frame_node(FrameView *view, ghostty_linux_frame_t frame,
                                 const ghostty_linux_frame_info_s *info) {
    // The texture can outlive both this snapshot and the view's reference.
    GBytes *bytes = g_bytes_new_with_free_func(info->pixels, info->len, release_frame, frame);
    GdkTexture *texture = gdk_memory_texture_new(info->width, info->height, GDK_MEMORY_R8G8B8A8_PREMULTIPLIED,
                                                 bytes, info->stride);
    g_bytes_unref(bytes);

    // Ghostty returns the bottom row first. Flip in the snapshot, not in a CPU copy.
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gtk_snapshot_translate(snapshot, &GRAPHENE_POINT_INIT(0, view->height));
    gtk_snapshot_scale(snapshot, 1, -1);
    gtk_snapshot_append_texture(snapshot, texture, &GRAPHENE_RECT_INIT(0, 0, view->width, view->height));
    g_object_unref(texture);
    return gtk_snapshot_free_to_node(snapshot);
}

static void frame_view_snapshot(GtkWidget *widget, GtkSnapshot *snapshot) {
    FrameView *view = (FrameView *)widget;
    ghostty_linux_frame_info_s info;
    ghostty_linux_frame_t frame = ghostty_surface_take_frame(view->host->surface, &info);
    if (frame) {
        if (!valid_frame(&info)) {
            fputs("invalid Ghostty frame metadata\n", stderr);
            view->host->result = EXIT_FAILURE;
            g_main_loop_quit(view->host->loop);
        } else if (info.width == (uint32_t)view->width * view->scale
                   && info.height == (uint32_t)view->height * view->scale) {
            g_clear_pointer(&view->frame_node, gsk_render_node_unref);
            view->frame_node = frame_node(view, frame, &info);
            frame = NULL;
        }
        if (frame) ghostty_linux_frame_release(frame);
    }
    if (view->frame_node) gtk_snapshot_append_node(snapshot, view->frame_node);
}

static void frame_view_size_allocate(GtkWidget *widget, int width, int height, int baseline) {
    (void)baseline;
    FrameView *view = (FrameView *)widget;
    const int scale = gtk_widget_get_scale_factor(widget);
    if (width < 1 || height < 1) return;
    if (width == view->width && height == view->height && scale == view->scale) return;

    const bool first_allocation = view->scale == 0;
    g_clear_pointer(&view->frame_node, gsk_render_node_unref);
    if (view->scale != scale) ghostty_surface_set_content_scale(view->host->surface, scale, scale);
    view->width = width;
    view->height = height;
    view->scale = scale;
    ghostty_surface_set_size(view->host->surface, (uint32_t)width * scale, (uint32_t)height * scale);
    if (first_allocation) ghostty_surface_external_output(view->host->surface, fixture, sizeof(fixture) - 1);
}

static void scale_changed(GtkWidget *widget, GParamSpec *property, gpointer userdata) {
    (void)property;
    (void)userdata;
    gtk_widget_queue_allocate(widget);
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
    g_signal_connect(view, "notify::scale-factor", G_CALLBACK(scale_changed), NULL);
}

static gboolean close_requested(GtkWindow *window, gpointer userdata) {
    (void)window;
    g_main_loop_quit(((window_host_s *)userdata)->loop);
    return TRUE;
}

static gboolean smoke_timed_out(gpointer userdata) {
    window_host_s *host = userdata;
    host->watchdog = 0;
    fprintf(stderr, "timed out waiting for %s fixture snapshot\n",
            host->initial_window_width ? "resized" : "initial");
    g_main_loop_quit(host->loop);
    return G_SOURCE_REMOVE;
}

static void smoke_after_paint(GdkFrameClock *clock, FrameView *view) {
    (void)clock;
    window_host_s *host = view->host;
    if (!view->frame_node) return;

    GdkSurface *window_surface = gtk_native_get_surface(GTK_NATIVE(host->window));
    const int window_width = gdk_surface_get_width(window_surface);
    const int window_height = gdk_surface_get_height(window_surface);
    if ((window_width == host->initial_window_width && window_height == host->initial_window_height)
        || (view->width == host->initial_frame_width && view->height == host->initial_frame_height)) return;
    if (view->scale != 2 || gdk_surface_get_scale(window_surface) != 2) {
        fputs("smoke requires a 2x Wayland window\n", stderr);
        g_main_loop_quit(host->loop);
        return;
    }

    // Render the on-screen terminal node in device pixels, without any desktop content.
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gtk_snapshot_scale(snapshot, view->scale, view->scale);
    gtk_snapshot_append_node(snapshot, view->frame_node);
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    GskRenderer *renderer = gtk_native_get_renderer(GTK_NATIVE(host->window));
    GdkTexture *capture = gsk_renderer_render_texture(renderer, node, NULL);
    gsk_render_node_unref(node);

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
    if (width != view->width * 2 || height != view->height * 2 || bottom_ink > 32) {
        fprintf(stderr, "wrong snapshot dimensions or orientation: %dx%d, top ink=%zu, bottom ink=%zu\n",
                width, height, top_ink, bottom_ink);
        g_main_loop_quit(host->loop);
    } else if (top_ink > 32) {
        printf("%s paint: Wayland window %dx%d logical; 2x fixture snapshot %dx%d pixels; top ink=%zu\n",
               host->initial_window_width ? "resized" : "initial", window_width, window_height,
               width, height, top_ink);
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

static void discard_fixture_bytes(void *userdata, external_io_bytes_e kind, GBytes *bytes) {
    (void)userdata;
    (void)kind;
    g_bytes_unref(bytes);
}

int main(int argc, char **argv) {
    const bool smoke = argc == 3 && strcmp(argv[1], "--smoke") == 0;
    if (argc != 1 && !smoke) {
        fprintf(stderr, "usage: %s [--smoke CAPTURE.png]\n", argv[0]);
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
    if (ghostty_init(1, argv) != 0) {
        fputs("ghostty_init failed\n", stderr);
        return EXIT_FAILURE;
    }
    window_host_s host = { .wake_fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC), .result = EXIT_FAILURE };
    if (host.wake_fd < 0) {
        perror("eventfd");
        return EXIT_FAILURE;
    }
    ghostty_config_t config = ghostty_config_new();
    if (!config) {
        fputs("ghostty_config_new failed\n", stderr);
        goto cleanup;
    }
    ghostty_config_finalize(config);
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
    external_io_sink_s sink = { .bytes = discard_fixture_bytes };
    const ghostty_external_io_s external_io = external_io_for_sink(&sink);
    ghostty_surface_config_s surface_config = ghostty_surface_config_new();
    surface_config.platform_tag = GHOSTTY_PLATFORM_LINUX;
    surface_config.external_io = &external_io;
    host.surface = ghostty_surface_new(host.app, &surface_config);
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
    gtk_window_set_title(host.window, "Ghostty Linux Fixture");
    gtk_window_set_default_size(host.window, 400, 240);
    // A fixed request lets the smoke resize its own toplevel without a tiling change.
    if (smoke) gtk_window_set_resizable(host.window, FALSE);
    g_signal_connect(host.window, "close-request", G_CALLBACK(close_requested), &host);
    const guint wake_source = g_unix_fd_add(host.wake_fd, G_IO_IN, tick_app, &host);
    gtk_widget_set_visible(GTK_WIDGET(host.window), TRUE);
    if (smoke) {
        host.capture_path = argv[2];
        host.watchdog = g_timeout_add_seconds(10, smoke_timed_out, &host);
        g_signal_connect_object(gtk_widget_get_frame_clock(host.view), "after-paint",
                                G_CALLBACK(smoke_after_paint), view, 0);
    } else {
        host.result = EXIT_SUCCESS;
    }
    g_main_loop_run(host.loop);
    g_clear_handle_id(&host.watchdog, g_source_remove);
    g_source_remove(wake_source);
    gtk_window_destroy(host.window);
    g_main_loop_unref(host.loop);

cleanup:
    if (host.surface) ghostty_surface_free(host.surface);
    if (host.app) ghostty_app_free(host.app);
    // The renderer and I/O threads can signal until the surface has been freed.
    close(host.wake_fd);
    if (host.result == EXIT_SUCCESS) puts("closed the window and freed the Ghostty surface and app");
    return host.result;
}
