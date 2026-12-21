#include "external_io.h"
#include "fixture.h"
#include "gtk_keyboard.h"

#include <string.h>

static void wakeup(void *userdata) {
    (void)userdata;
}

static bool action(ghostty_app_t app, ghostty_target_s target, ghostty_action_s value) {
    (void)app;
    (void)target;
    (void)value;
    return false;
}

typedef struct {
    GBytes *bytes;
    external_io_bytes_e kind;
    bool focused;
} recorded_event_s;

static void free_event(gpointer data) {
    recorded_event_s *event = data;
    g_clear_pointer(&event->bytes, g_bytes_unref);
    g_free(event);
}

static void record_bytes(void *userdata, external_io_bytes_e kind, GBytes *bytes) {
    recorded_event_s *event = g_new0(recorded_event_s, 1);
    *event = (recorded_event_s){ .bytes = bytes, .kind = kind };
    g_async_queue_push(userdata, event);
}

static void record_focus(void *userdata, bool focused) {
    recorded_event_s *event = g_new0(recorded_event_s, 1);
    event->focused = focused;
    g_async_queue_push(userdata, event);
}

static void expect_bytes(GAsyncQueue *events, const char *label, external_io_bytes_e kind,
                         const char *expected, gsize length) {
    g_test_message("%s: %s, %zu bytes", label, kind == EXTERNAL_IO_TYPED ? "typed" : "automatic", length);
    recorded_event_s *event = g_async_queue_timeout_pop(events, 2 * G_TIME_SPAN_SECOND);
    g_assert_nonnull(event);
    g_assert_nonnull(event->bytes);
    g_assert_cmpint(event->kind, ==, kind);
    gsize count;
    const void *data = g_bytes_get_data(event->bytes, &count);
    g_assert_cmpmem(data, count, expected, length);
    free_event(event);
}

static void expect_focus(GAsyncQueue *events, bool focused) {
    g_test_message("focus: %s", focused ? "in" : "out");
    recorded_event_s *event = g_async_queue_timeout_pop(events, 2 * G_TIME_SPAN_SECOND);
    g_assert_nonnull(event);
    g_assert_null(event->bytes);
    g_assert_cmpint(event->focused, ==, focused);
    free_event(event);
}

static external_io_sink_s recording_sink(GAsyncQueue *events) {
    return (external_io_sink_s){ .userdata = events, .bytes = record_bytes, .focus = record_focus };
}

static void external_io_copies_borrowed_bytes(void) {
    g_autoptr(GAsyncQueue) events = g_async_queue_new_full(free_event);
    external_io_sink_s sink = recording_sink(events);
    const ghostty_external_io_s io = external_io_for_sink(&sink);
    uint8_t bytes[] = { 'a', 0, 'b' };
    io.write(io.userdata, bytes, sizeof(bytes));
    io.automatic(io.userdata, bytes, sizeof(bytes));
    memset(bytes, 'x', sizeof(bytes));
    expect_bytes(events, "borrowed input", EXTERNAL_IO_TYPED, "a\0b", 3);
    expect_bytes(events, "borrowed reply", EXTERNAL_IO_AUTOMATIC, "a\0b", 3);
}

typedef struct {
    const char *label;
    gtk_key_s key;
    const char *encoded;
} key_case_s;

static void press_and_release(ghostty_surface_t surface, gtk_key_s key) {
    g_assert_true(gtk_keyboard_send(surface, GHOSTTY_ACTION_PRESS, key));
    gtk_keyboard_send(surface, GHOSTTY_ACTION_RELEASE, key);
}

static void gtk_keyboard_external_io(void) {
    g_assert_true(uses_built_ghostty());
    ghostty_config_t config = ghostty_config_new();
    g_assert_nonnull(config);
    ghostty_config_finalize(config);
    const ghostty_runtime_config_s runtime = {
        .wakeup_cb = wakeup,
        .action_cb = action,
        .read_clipboard_cb = read_clipboard,
        .confirm_read_clipboard_cb = confirm_read_clipboard,
        .write_clipboard_cb = write_clipboard,
    };
    ghostty_app_t app = ghostty_app_new(&runtime, config);
    ghostty_config_free(config);
    g_assert_nonnull(app);

    g_autoptr(GAsyncQueue) events = g_async_queue_new_full(free_event);
    external_io_sink_s sink = recording_sink(events);
    const ghostty_external_io_s io = external_io_for_sink(&sink);
    ghostty_surface_config_s options = ghostty_surface_config_new();
    options.platform_tag = GHOSTTY_PLATFORM_LINUX;
    options.external_io = &io;
    ghostty_surface_t surface = ghostty_surface_new(app, &options);
    g_assert_nonnull(surface);
    g_assert_cmpint(ghostty_surface_foreground_pid(surface), ==, 0);

    // Native XKB codes and GDK keyvals as delivered to GtkEventControllerKey.
    const gtk_key_s up = {111, GDK_KEY_Up, GDK_KEY_Up, 0, 0};
    const key_case_s keys[] = {
        { "a", {38, GDK_KEY_a, GDK_KEY_a, 0, GDK_SHIFT_MASK | GDK_LOCK_MASK}, "a" },
        { "Shift+A", {38, GDK_KEY_A, GDK_KEY_a, GDK_SHIFT_MASK, GDK_SHIFT_MASK | GDK_LOCK_MASK}, "A" },
        { "e acute", {11, GDK_KEY_eacute, GDK_KEY_eacute, 0, 0}, "\xc3\xa9" },
        { "non-joiner", {56, gdk_unicode_to_keyval(0x200c), GDK_KEY_Arabic_thal,
                         GDK_SHIFT_MASK, GDK_SHIFT_MASK}, "\xe2\x80\x8c" },
        { "Enter", {36, GDK_KEY_Return, GDK_KEY_Return, 0, 0}, "\r" },
        { "Up", up, "\x1b[A" },
        { "Down", {116, GDK_KEY_Down, GDK_KEY_Down, 0, 0}, "\x1b[B" },
        { "Right", {114, GDK_KEY_Right, GDK_KEY_Right, 0, 0}, "\x1b[C" },
        { "Left", {113, GDK_KEY_Left, GDK_KEY_Left, 0, 0}, "\x1b[D" },
        { "Control+C", {54, GDK_KEY_c, GDK_KEY_c, GDK_CONTROL_MASK, GDK_SHIFT_MASK | GDK_LOCK_MASK}, "\x03" },
    };
    for (size_t i = 0; i < G_N_ELEMENTS(keys); ++i) press_and_release(surface, keys[i].key);

    // Enabling focus reports delivers the current state. Subsequent focus callbacks
    // bracket the query on the same I/O mailbox without writing focus bytes.
    static const uint8_t focus_and_application_modes[] = "\x1b[?1004h\x1b[?1h";
    static const uint8_t status_query[] = "\x1b[5n";
    ghostty_surface_external_output(surface, focus_and_application_modes, sizeof(focus_and_application_modes) - 1);
    ghostty_surface_set_focus(surface, false);
    ghostty_surface_external_output(surface, status_query, sizeof(status_query) - 1);
    ghostty_surface_set_focus(surface, true);
    press_and_release(surface, up);
    ghostty_surface_set_focus(surface, false);

    for (size_t i = 0; i < G_N_ELEMENTS(keys); ++i) {
        expect_bytes(events, keys[i].label, EXTERNAL_IO_TYPED, keys[i].encoded, strlen(keys[i].encoded));
    }
    expect_focus(events, true);
    expect_focus(events, false);
    expect_bytes(events, "device status query", EXTERNAL_IO_AUTOMATIC, "\x1b[0n", 4);
    expect_focus(events, true);
    expect_bytes(events, "application Up", EXTERNAL_IO_TYPED, "\x1bOA", 3);
    expect_focus(events, false);

    ghostty_surface_free(surface);
    ghostty_app_free(app);
    g_assert_null(g_async_queue_try_pop(events));
}

int main(int argc, char **argv) {
    g_test_init(&argc, &argv, NULL);
    g_assert_cmpint(ghostty_init(1, argv), ==, 0);
    g_test_add_func("/external-io/copies-borrowed-bytes", external_io_copies_borrowed_bytes);
    g_test_add_func("/gtk-keyboard/external-io", gtk_keyboard_external_io);
    return g_test_run();
}
