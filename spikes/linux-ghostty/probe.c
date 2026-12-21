#include <gtk/gtk.h>
#include <ghostty.h>

#include <dlfcn.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <time.h>

static bool uses_built_ghostty(void) {
    Dl_info image;
    struct stat expected, loaded;
    return dladdr((const void *)ghostty_surface_external_output, &image) != 0
        && stat(GHOSTTY_LIBRARY_PATH, &expected) == 0
        && stat(image.dli_fname, &loaded) == 0
        && expected.st_dev == loaded.st_dev && expected.st_ino == loaded.st_ino;
}

static void wakeup(void *userdata) {
    atomic_store((atomic_bool *)userdata, true);
}

static bool action(ghostty_app_t app, ghostty_target_s target, ghostty_action_s value) {
    (void)app;
    (void)target;
    (void)value;
    return false;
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

typedef struct {
    size_t pixels;
    uint32_t width;
} fixture_ink_s;

static fixture_ink_s fixture_ink(const ghostty_linux_frame_info_s *info) {
    size_t count = 0;
    uint32_t left = info->width, right = 0;
    for (size_t i = 0; i < info->len; i += 4) {
        const uint8_t *pixel = info->pixels + i;
        // The fixture draws bright green text on the default background.
        if (pixel[0] < 64 && pixel[1] > 192 && pixel[2] < 64 && pixel[3] == 255) {
            const uint32_t x = (uint32_t)((i % info->stride) / 4);
            if (x < left) left = x;
            if (x > right) right = x;
            ++count;
        }
    }
    return (fixture_ink_s){ .pixels = count, .width = count ? right - left + 1 : 0 };
}

static ghostty_linux_frame_t wait_for_fixture(
    ghostty_app_t app, ghostty_surface_t surface, atomic_bool *needs_tick,
    uint32_t width, uint32_t height, ghostty_linux_frame_info_s *info
) {
    const struct timespec pause = { .tv_nsec = 10000000 };
    for (int attempt = 0; attempt < 500; ++attempt) {
        if (atomic_exchange(needs_tick, false)) ghostty_app_tick(app);

        ghostty_linux_frame_t frame = ghostty_surface_take_frame(surface, info);
        if (frame) {
            if (!info->pixels || info->width == 0 || info->height == 0
                || info->format != GHOSTTY_LINUX_FRAME_RGBA8_PREMULTIPLIED
                || info->stride != (size_t)info->width * 4
                || info->len != info->stride * info->height) {
                fputs("invalid Ghostty frame metadata\n", stderr);
                ghostty_linux_frame_release(frame);
                return NULL;
            }
            if (info->width == width && info->height == height && fixture_ink(info).pixels > 32) {
                return frame;
            }
            ghostty_linux_frame_release(frame);
        }
        nanosleep(&pause, NULL);
    }
    fprintf(stderr, "timed out waiting for fixture pixels at %ux%u\n", width, height);
    return NULL;
}

static void print_frame(const char *scale, const ghostty_linux_frame_info_s *info) {
    const fixture_ink_s ink = fixture_ink(info);
    printf("%s frame %ux%u; stride=%zu; format=RGBA8 premultiplied, bottom row first; bytes=%zu; fixture pixels=%zu; fixture width=%u\n",
           scale, info->width, info->height, info->stride, info->len, ink.pixels, ink.width);
}

int main(int argc, char **argv) {
    if (!uses_built_ghostty()) {
        fprintf(stderr, "Ghostty external IO export did not load from %s\n", GHOSTTY_LIBRARY_PATH);
        return EXIT_FAILURE;
    }

    GtkApplication *gtk = gtk_application_new(NULL, G_APPLICATION_NON_UNIQUE);
    if (!gtk) {
        fputs("gtk_application_new failed\n", stderr);
        return EXIT_FAILURE;
    }
    g_object_unref(gtk);

    if (ghostty_init((uintptr_t)argc, argv) != 0) {
        fputs("ghostty_init failed\n", stderr);
        return EXIT_FAILURE;
    }

    ghostty_info_s info = ghostty_info();
    ghostty_surface_config_s surface_config = ghostty_surface_config_new();
    if (surface_config.external_io != NULL || info.version_len == 0) {
        fputs("unexpected libghostty API defaults\n", stderr);
        return EXIT_FAILURE;
    }

    ghostty_config_t config = ghostty_config_new();
    if (!config) {
        fputs("ghostty_config_new failed\n", stderr);
        return EXIT_FAILURE;
    }
    ghostty_config_finalize(config);

    atomic_bool needs_tick = false;
    const ghostty_runtime_config_s runtime = {
        .userdata = &needs_tick,
        .wakeup_cb = wakeup,
        .action_cb = action,
        .read_clipboard_cb = read_clipboard,
        .confirm_read_clipboard_cb = confirm_read_clipboard,
        .write_clipboard_cb = write_clipboard,
    };
    ghostty_app_t app = ghostty_app_new(&runtime, config);
    ghostty_config_free(config);
    if (!app) {
        fputs("ghostty_app_new failed\n", stderr);
        return EXIT_FAILURE;
    }

    const ghostty_external_io_s external_io = {0};
    surface_config.platform_tag = GHOSTTY_PLATFORM_LINUX;
    surface_config.platform = (ghostty_platform_u){0};
    surface_config.scale_factor = 2;
    surface_config.external_io = &external_io;
    ghostty_surface_t surface = ghostty_surface_new(app, &surface_config);
    ghostty_linux_frame_t initial = NULL, resized = NULL, control = NULL;
    int result = EXIT_FAILURE;
    if (!surface) {
        fputs("ghostty_surface_new failed\n", stderr);
        goto cleanup;
    }
    if (ghostty_surface_foreground_pid(surface) != 0) {
        fputs("external IO surface has a foreground process\n", stderr);
        goto cleanup;
    }

    const uint8_t fixture[] = "\x1b[?25l\x1b[38;2;0;255;0mGhostty Linux frame fixture\x1b[0m\r\n";
    ghostty_surface_set_size(surface, 640, 384);
    ghostty_surface_external_output(surface, fixture, sizeof(fixture) - 1);

    ghostty_linux_frame_info_s initial_info, resized_info, control_info;
    initial = wait_for_fixture(app, surface, &needs_tick, 640, 384, &initial_info);
    if (!initial) goto cleanup;
    const fixture_ink_s initial_ink = fixture_ink(&initial_info);

    ghostty_surface_set_size(surface, 960, 480);
    ghostty_surface_draw(surface);
    resized = wait_for_fixture(app, surface, &needs_tick, 960, 480, &resized_info);
    if (!resized) goto cleanup;
    const fixture_ink_s retained_ink = fixture_ink(&initial_info);
    if (retained_ink.pixels != initial_ink.pixels || retained_ink.width != initial_ink.width) {
        fputs("retained frame changed after resize\n", stderr);
        goto cleanup;
    }

    ghostty_surface_set_content_scale(surface, 1, 1);
    ghostty_surface_set_size(surface, 640, 384);
    control = wait_for_fixture(app, surface, &needs_tick, 640, 384, &control_info);
    if (!control) goto cleanup;
    const unsigned resized_width = fixture_ink(&resized_info).width;
    const unsigned control_width = fixture_ink(&control_info).width;
    // Allow font hinting and cell rounding to move the ink width by 10%.
    if (initial_ink.width != resized_width
        || initial_ink.width * 10 < control_width * 18 || initial_ink.width * 10 > control_width * 22) {
        fprintf(stderr, "expected 2x fixture width before and after resize, got %u and %u pixels vs %u at 1x\n",
                initial_ink.width, resized_width, control_width);
        goto cleanup;
    }

    printf("GTK %u.%u.%u; Ghostty %.*s; external IO surface\n",
           gtk_get_major_version(), gtk_get_minor_version(), gtk_get_micro_version(),
           (int)info.version_len, info.version);
    print_frame("2x", &initial_info);
    print_frame("2x", &resized_info);
    print_frame("1x control", &control_info);
    result = EXIT_SUCCESS;

cleanup:
    if (control) ghostty_linux_frame_release(control);
    if (resized) ghostty_linux_frame_release(resized);
    if (initial) ghostty_linux_frame_release(initial);
    if (surface) ghostty_surface_free(surface);
    ghostty_app_free(app);
    return result;
}
