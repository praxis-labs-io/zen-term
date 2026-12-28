#include <gtk/gtk.h>
#include "fixture.h"
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static void wakeup(void *userdata) {
    atomic_store((atomic_bool *)userdata, true);
}

static bool action(ghostty_app_t app, ghostty_target_s target, ghostty_action_s value) {
    (void)app;
    (void)target;
    (void)value;
    return false;
}

typedef struct {
    size_t pixels;
    uint32_t width;
} fixture_ink_s;

static fixture_ink_s fixture_ink(const ghostty_linux_frame_info_s *info) {
    const ghostty_linux_frame_memory_s *m = &info->data.memory;
    size_t count = 0;
    uint32_t left = info->width, right = 0;
    for (size_t i = 0; i < m->len; i += 4) {
        const uint8_t *pixel = m->pixels + i;
        // The fixture draws bright green text on the default background.
        if (pixel[0] < 64 && pixel[1] > 192 && pixel[2] < 64 && pixel[3] == 255) {
            const uint32_t x = (uint32_t)((i % m->stride) / 4);
            if (x < left) left = x;
            if (x > right) right = x;
            ++count;
        }
    }
    return (fixture_ink_s){ .pixels = count, .width = count ? right - left + 1 : 0 };
}

static ghostty_linux_frame_t wait_for_dmabuf(
    ghostty_app_t app, ghostty_surface_t surface, atomic_bool *needs_tick,
    uint32_t width, uint32_t height, ghostty_linux_frame_info_s *info
) {
    const struct timespec pause = { .tv_nsec = 10000000 };
    for (int attempt = 0; attempt < 500; ++attempt) {
        if (atomic_exchange(needs_tick, false)) ghostty_app_tick(app);

        ghostty_linux_frame_t frame = ghostty_surface_take_frame(surface, info);
        if (frame) {
            if (!valid_frame(info)) {
                fputs("invalid Ghostty frame metadata\n", stderr);
                ghostty_linux_frame_release(frame);
                return NULL;
            }
            if (info->width == width && info->height == height) {
                return frame;
            }
            ghostty_linux_frame_release(frame);
        }
        nanosleep(&pause, NULL);
    }
    fprintf(stderr, "timed out waiting for dmabuf frame at %ux%u\n", width, height);
    return NULL;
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
            if (!valid_frame(info)) {
                fputs("invalid Ghostty frame metadata\n", stderr);
                ghostty_linux_frame_release(frame);
                return NULL;
            }
            if (info->kind == GHOSTTY_LINUX_FRAME_MEMORY
                && info->width == width && info->height == height && fixture_ink(info).pixels > 32) {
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
           scale, info->width, info->height, info->data.memory.stride, info->data.memory.len, ink.pixels, ink.width);
}

static double bench_frames(
    ghostty_app_t app, ghostty_surface_t surface, atomic_bool *needs_tick,
    uint32_t width, uint32_t height, ghostty_linux_frame_kind_e expected_kind, int count
) {
    struct timespec start, end;
    clock_gettime(CLOCK_MONOTONIC, &start);
    const struct timespec pause = { .tv_nsec = 200000 };
    for (int i = 0; i < count; ++i) {
        char buf[32];
        int n = snprintf(buf, sizeof(buf), "\x1b[Hframe %04d", i);
        ghostty_surface_external_output(surface, (const uint8_t *)buf, (size_t)n);
        ghostty_surface_draw(surface);
        bool got = false;
        for (int attempt = 0; attempt < 2000; ++attempt) {
            if (atomic_exchange(needs_tick, false)) ghostty_app_tick(app);
            ghostty_linux_frame_info_s info;
            ghostty_linux_frame_t frame = ghostty_surface_take_frame(surface, &info);
            if (frame) {
                const bool match = info.kind == expected_kind && info.width == width && info.height == height;
                ghostty_linux_frame_release(frame);
                if (match) { got = true; break; }
            }
            nanosleep(&pause, NULL);
        }
        if (!got) return -1.0;
    }
    clock_gettime(CLOCK_MONOTONIC, &end);
    const double ms = (double)(end.tv_sec - start.tv_sec) * 1000.0
                    + (double)(end.tv_nsec - start.tv_nsec) / 1e6;
    return ms / (double)count;
}

int main(int argc, char **argv) {
    const bool bench = argc == 2 && strcmp(argv[1], "--bench") == 0;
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
    ghostty_linux_frame_t dmabuf_frame = NULL, initial = NULL, resized = NULL, control = NULL;
    int result = EXIT_FAILURE;
    if (!surface) {
        fputs("ghostty_surface_new failed\n", stderr);
        goto cleanup;
    }
    if (ghostty_surface_foreground_pid(surface) != 0) {
        fputs("external IO surface has a foreground process\n", stderr);
        goto cleanup;
    }

    if (bench) {
        ghostty_surface_set_size(surface, 1920, 1080);
        ghostty_surface_external_output(surface, fixture, sizeof(fixture) - 1);
        ghostty_linux_frame_info_s warmup_info;
        ghostty_linux_frame_t warmup = wait_for_dmabuf(app, surface, &needs_tick, 1920, 1080, &warmup_info);
        if (!warmup || warmup_info.kind != GHOSTTY_LINUX_FRAME_DMABUF) {
            if (warmup) ghostty_linux_frame_release(warmup);
            fputs("benchmark requires DMA-BUF support\n", stderr);
            goto cleanup;
        }
        ghostty_linux_frame_release(warmup);
        const double dmabuf_ms = bench_frames(app, surface, &needs_tick, 1920, 1080, GHOSTTY_LINUX_FRAME_DMABUF, 60);
        ghostty_surface_report_presentation_health(surface, false);
        ghostty_surface_draw(surface);
        warmup = wait_for_fixture(app, surface, &needs_tick, 1920, 1080, &warmup_info);
        if (!warmup) goto cleanup;
        ghostty_linux_frame_release(warmup);
        const double cpu_ms = bench_frames(app, surface, &needs_tick, 1920, 1080, GHOSTTY_LINUX_FRAME_MEMORY, 60);
        printf("bench 1920x1080 (60 frames): dmabuf=%.3f ms/frame; cpu_readback=%.3f ms/frame\n",
               dmabuf_ms, cpu_ms);
        result = (dmabuf_ms > 0.0 && cpu_ms > 0.0) ? EXIT_SUCCESS : EXIT_FAILURE;
        goto cleanup;
    }

    ghostty_surface_set_size(surface, 640, 384);
    ghostty_surface_external_output(surface, fixture, sizeof(fixture) - 1);

    ghostty_linux_frame_info_s dmabuf_info;
    dmabuf_frame = wait_for_dmabuf(app, surface, &needs_tick, 640, 384, &dmabuf_info);
    if (!dmabuf_frame) goto cleanup;
    if (dmabuf_info.kind == GHOSTTY_LINUX_FRAME_DMABUF) {
        printf("dmabuf frame %ux%u; fourcc=0x%08x; modifier=0x%016llx; planes=%u; fd0=%d; stride0=%d\n",
               dmabuf_info.width, dmabuf_info.height,
               dmabuf_info.data.dmabuf.fourcc,
               (unsigned long long)dmabuf_info.data.dmabuf.modifier,
               dmabuf_info.data.dmabuf.num_planes,
               dmabuf_info.data.dmabuf.fds[0],
               dmabuf_info.data.dmabuf.strides[0]);
    } else {
        puts("dmabuf unavailable on this renderer; fell back to memory frame");
    }

    // Exercise explicit presentation health fallback to CPU memory frames for pixel checks.
    ghostty_surface_report_presentation_health(surface, false);
    ghostty_surface_draw(surface);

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
    if (bench) {
        ghostty_surface_set_size(surface, 1920, 1080);
        ghostty_surface_external_output(surface, fixture, sizeof(fixture) - 1);
        ghostty_linux_frame_info_s warmup_info;
        ghostty_linux_frame_t warmup = wait_for_dmabuf(app, surface, &needs_tick, 1920, 1080, &warmup_info);
        if (!warmup || warmup_info.kind != GHOSTTY_LINUX_FRAME_DMABUF) {
            if (warmup) ghostty_linux_frame_release(warmup);
            fputs("benchmark requires DMA-BUF support\n", stderr);
            goto cleanup;
        }
        ghostty_linux_frame_release(warmup);
        const double dmabuf_ms = bench_frames(app, surface, &needs_tick, 1920, 1080, GHOSTTY_LINUX_FRAME_DMABUF, 60);
        ghostty_surface_report_presentation_health(surface, false);
        ghostty_surface_draw(surface);
        warmup = wait_for_fixture(app, surface, &needs_tick, 1920, 1080, &warmup_info);
        if (!warmup) goto cleanup;
        ghostty_linux_frame_release(warmup);
        const double cpu_ms = bench_frames(app, surface, &needs_tick, 1920, 1080, GHOSTTY_LINUX_FRAME_MEMORY, 60);
        printf("bench 1920x1080 (60 frames): dmabuf=%.3f ms/frame; cpu_readback=%.3f ms/frame\n",
               dmabuf_ms, cpu_ms);
        result = (dmabuf_ms > 0.0 && cpu_ms > 0.0) ? EXIT_SUCCESS : EXIT_FAILURE;
        goto cleanup;
    }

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
    if (dmabuf_frame) ghostty_linux_frame_release(dmabuf_frame);
    if (control) ghostty_linux_frame_release(control);
    if (resized) ghostty_linux_frame_release(resized);
    if (initial) ghostty_linux_frame_release(initial);
    if (surface) ghostty_surface_free(surface);
    ghostty_app_free(app);
    return result;
}
