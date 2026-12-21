#include "attachment.h"
#include "frame.h"

#include <errno.h>
#include <fcntl.h>
#include <glib/gstdio.h>
#include <json-glib/json-glib.h>
#include <poll.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#define CHANNEL 0x01230405u
#define CHANNEL_JSON "19072005"

static const char hello_reply[] = "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"generation\":1,\"framed\":true}}\n";
static const char bound_reply[] = "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"channel\":" CHANNEL_JSON "}}";
static const char request_address[] = "air/t42";
static const uint8_t replay[] = {'o', 'l', 'd', 0};
static const uint8_t live[] = {'n', 'e', 'w'};
static const char *test_names[] = {
    "stream", "detach", "disconnect", "disconnect-with-unread-credit", "truncated", "oversized", "refused",
    "invalid-channel", "wrong-generation", "hello-refused", "plain-hello",
};
enum {
    STREAM_TEST, DETACH_TEST, DISCONNECT_TEST, RESET_TEST, TRUNCATED_TEST, OVERSIZE_TEST, REFUSAL_TEST,
    BAD_CHANNEL_TEST, GENERATION_TEST, HELLO_REFUSAL_TEST, PLAIN_HELLO_TEST,
};

static bool is_disconnect(int which) {
    return which == DISCONNECT_TEST || which == RESET_TEST;
}

static void read_all(int fd, void *data, size_t size) {
    uint8_t *bytes = data;
    while (size) {
        ssize_t count = read(fd, bytes, size);
        if (count < 0 && errno == EINTR) continue;
        g_assert_cmpint(count, >, 0);
        bytes += count;
        size -= (size_t)count;
    }
}

static void write_all(int fd, const void *data, size_t size) {
    const uint8_t *bytes = data;
    while (size) {
        ssize_t count = write(fd, bytes, size);
        if (count < 0 && errno == EINTR) continue;
        g_assert_cmpint(count, >, 0);
        bytes += count;
        size -= (size_t)count;
    }
}

static GByteArray *read_frame(ZtFrame *frame) {
    uint8_t header[ZT_FRAME_HEADER];
    read_all(STDIN_FILENO, header, sizeof(header));
    size_t length = header[5] | (size_t)header[6] << 8 | (size_t)header[7] << 16 | (size_t)header[8] << 24;
    g_assert_cmpuint(length, <=, ZT_FRAME_MAX_PAYLOAD);
    GByteArray *wire = g_byte_array_sized_new((guint)(sizeof(header) + length));
    g_byte_array_append(wire, header, sizeof(header));
    g_byte_array_set_size(wire, (guint)(sizeof(header) + length));
    read_all(STDIN_FILENO, wire->data + sizeof(header), length);
    g_assert_cmpint(zt_wire_frame(wire->data, wire->len, frame), ==, ZT_WIRE_READY);
    return wire;
}

static void append_frame(GByteArray *batch, uint32_t channel, ZtWireKind kind, const void *bytes, size_t length) {
    g_autoptr(GBytes) frame = zt_wire_encode(channel, kind, bytes, length);
    size_t wire_size;
    const uint8_t *wire = g_bytes_get_data(frame, &wire_size);
    g_byte_array_append(batch, wire, (guint)wire_size);
}

static void append_json(GByteArray *batch, uint32_t channel, ZtWireKind kind, const char *json) {
    append_frame(batch, channel, kind, json, strlen(json));
}

static void end_of_input(void) {
    uint8_t byte;
    ssize_t n;
    do n = read(STDIN_FILENO, &byte, sizeof(byte)); while (n < 0 && errno == EINTR);
    g_assert_cmpint(n, ==, 0);
}

static void signal_test(const char *executable) {
    g_autofree char *dir = g_path_get_dirname(executable);
    g_autofree char *path = g_build_filename(dir, "sync", NULL);
    int fd = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC);
    g_assert_cmpint(fd, >=, 0);
    write_all(fd, "!", 1);
    close(fd);
}

static void check_display(JsonObject *display, bool initial) {
    g_assert_cmpstr(json_object_get_string_member(display, "bg"), ==, initial ? "#123456" : "#654321");
    if (!initial) return;
    g_assert_cmpstr(json_object_get_string_member(display, "fg"), ==, "#eeeeee");
    g_assert_cmpstr(json_object_get_string_member(display, "cursor"), ==, "#000000");
    JsonArray *cell = json_object_get_array_member(display, "cell");
    g_assert_cmpuint(json_array_get_length(cell), ==, 2);
    g_assert_cmpint(json_array_get_int_element(cell, 0), ==, 12);
    g_assert_cmpint(json_array_get_int_element(cell, 1), ==, 24);
    JsonArray *palette = json_object_get_array_member(display, "palette");
    g_assert_cmpuint(json_array_get_length(palette), ==, 1);
    g_assert_cmpstr(json_array_get_string_element(palette, 0), ==, "#aabbcc");
}

static void check_initial_requests(int which) {
    char line[256];
    size_t last = 0;
    do {
        g_assert_cmpuint(last, <, sizeof(line));
        read_all(STDIN_FILENO, line + last, 1);
    } while (line[last++] != '\n');
    g_autoptr(JsonParser) parser = json_parser_new();
    g_assert_true(json_parser_load_from_data(parser, line, (gssize)last, NULL));
    JsonObject *rpc = json_node_get_object(json_parser_get_root(parser));
    g_assert_cmpstr(json_object_get_string_member(rpc, "jsonrpc"), ==, "2.0");
    g_assert_cmpint(json_object_get_int_member(rpc, "id"), ==, 0);
    g_assert_cmpstr(json_object_get_string_member(rpc, "method"), ==, "hello");
    JsonObject *params = json_object_get_object_member(rpc, "params");
    g_assert_true(json_object_get_boolean_member(params, "framed"));
    g_assert_true(json_object_get_boolean_member(params, "quiet_loss"));
    g_assert_cmpint(json_object_get_int_member(params, "generation"), ==, 1);

    if (which >= GENERATION_TEST) {
        const char *reply;
        if (which == GENERATION_TEST) reply = "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"generation\":2,\"framed\":true}}\n";
        else if (which == HELLO_REFUSAL_TEST) reply = "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"message\":\"Wrong generation\",\"data\":{\"kind\":\"unsupported_generation\"}}}\n";
        else reply = "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"generation\":1,\"framed\":false}}\n";
        write_all(STDOUT_FILENO, reply, strlen(reply));
        end_of_input();
        return;
    }
    write_all(STDOUT_FILENO, hello_reply, 3);
    write_all(STDOUT_FILENO, hello_reply + 3, sizeof(hello_reply) - 4);

    ZtFrame frame;
    g_autoptr(GByteArray) request = read_frame(&frame);
    g_assert_cmpuint(frame.channel, ==, 0);
    g_assert_cmpint(frame.kind, ==, ZT_WIRE_DATA);
    g_assert_true(json_parser_load_from_data(parser, (const char *)frame.payload, frame.length, NULL));
    rpc = json_node_get_object(json_parser_get_root(parser));
    g_assert_cmpstr(json_object_get_string_member(rpc, "jsonrpc"), ==, "2.0");
    g_assert_cmpint(json_object_get_int_member(rpc, "id"), ==, 1);
    g_assert_cmpstr(json_object_get_string_member(rpc, "method"), ==, "terminal.attach");
    params = json_object_get_object_member(rpc, "params");
    g_assert_cmpstr(json_object_get_string_member(params, "terminal"), ==, request_address);
    g_assert_cmpint(json_object_get_int_member(params, "cols"), ==, 80);
    g_assert_cmpint(json_object_get_int_member(params, "rows"), ==, 24);
    g_assert_cmpint(json_object_get_int_member(params, "history"), ==, 0);
    g_assert_false(json_object_get_boolean_member(params, "shown"));
    g_assert_true(json_object_get_boolean_member(params, "resize_notifications"));
    g_assert_true(json_object_get_boolean_member(params, "size_owner"));
    check_display(json_object_get_object_member(params, "display"), true);
}

static void check_stream_writes(const char *executable) {
    const uint8_t dimensions[] = {0x04, 0x01, 0x22, 0};
    const uint8_t kinds[] = {ZT_WIRE_RESIZE, ZT_WIRE_FOCUS, ZT_WIRE_SHOWN, ZT_WIRE_FACTS, ZT_WIRE_DATA,
                             ZT_WIRE_AUTOMATIC_INPUT};
    size_t received = 0;
    for (size_t i = 0; i < G_N_ELEMENTS(kinds); i++) {
        ZtFrame frame;
        g_autoptr(GByteArray) command = read_frame(&frame);
        g_assert_cmpuint(frame.channel, ==, CHANNEL);
        g_assert_cmpint(frame.kind, ==, kinds[i]);
        switch (frame.kind) {
            case ZT_WIRE_RESIZE:
                g_assert_cmpmem(frame.payload, frame.length, dimensions, sizeof(dimensions));
                break;
            case ZT_WIRE_SHOWN:
            case ZT_WIRE_FOCUS:
                g_assert_cmpmem(frame.payload, frame.length, "\1", 1);
                break;
            case ZT_WIRE_FACTS: {
                g_autoptr(JsonParser) parser = json_parser_new();
                g_assert_true(json_parser_load_from_data(parser, (const char *)frame.payload, frame.length, NULL));
                check_display(json_node_get_object(json_parser_get_root(parser)), false);
                break;
            }
            case ZT_WIRE_DATA:
                g_assert_cmpmem(frame.payload, frame.length, "input", 5);
                break;
            case ZT_WIRE_AUTOMATIC_INPUT:
                g_assert_cmpmem(frame.payload, frame.length, "answer", 6);
                signal_test(executable);
                break;
            default:
                g_assert_not_reached();
        }
    }
    while (received < sizeof(replay) + sizeof(live)) {
        ZtFrame frame;
        g_autoptr(GByteArray) command = read_frame(&frame);
        g_assert_cmpuint(frame.channel, ==, CHANNEL);
        g_assert_cmpint(frame.kind, ==, ZT_WIRE_CREDIT);
        g_assert_cmpuint(frame.length, ==, 4);
        uint16_t value = zt_wire_u16(frame.payload);
        g_assert_cmpuint(zt_wire_u16(frame.payload + 2), ==, 0);
        g_assert_cmpuint(value, >, 0);
        received += value;
    }
    g_assert_cmpuint(received, ==, sizeof(replay) + sizeof(live));

    g_autoptr(GByteArray) end = g_byte_array_new();
    append_json(end, CHANNEL, ZT_WIRE_CLOSE, "{\"reason\":\"exited\",\"exit_code\":12}");
    write_all(STDOUT_FILENO, end->data, end->len);
    end_of_input();
}

static void check_detach(const char *executable) {
    ZtFrame frame;
    g_autoptr(GByteArray) data = read_frame(&frame);
    g_assert_cmpuint(frame.channel, ==, CHANNEL);
    g_assert_cmpint(frame.kind, ==, ZT_WIRE_DATA);
    g_assert_cmpmem(frame.payload, frame.length, "last", 4);
    g_autoptr(GByteArray) close = read_frame(&frame);
    g_assert_cmpuint(frame.channel, ==, CHANNEL);
    g_assert_cmpint(frame.kind, ==, ZT_WIRE_CLOSE);
    g_assert_cmpuint(frame.length, ==, 0);
    end_of_input();
    signal_test(executable);
}

static int fixture(int argc, char **argv) {
    g_assert_cmpint(argc, ==, 4);
    g_assert_cmpstr(argv[1], ==, "connect");
    g_assert_cmpstr(argv[2], ==, "--session");
    g_assert_cmpstr(argv[3], ==, "dev-app");
    g_autofree char *name = g_path_get_basename(argv[0]);
    int which = -1;
    for (size_t i = 0; i < G_N_ELEMENTS(test_names); i++) {
        if (g_str_equal(name, test_names[i])) which = (int)i;
    }
    g_assert_cmpint(which, >=, 0);
    check_initial_requests(which);
    if (which >= GENERATION_TEST) return 0;

    g_autoptr(GByteArray) batch = g_byte_array_new();
    if (which == REFUSAL_TEST) {
        append_json(batch, 0, ZT_WIRE_DATA,
                    "{\"jsonrpc\":\"2.0\",\"id\":1,\"error\":{\"message\":\"Gone\",\"data\":{\"kind\":\"not_found\",\"removed\":true}}}");
    } else if (which == BAD_CHANNEL_TEST) {
        append_json(batch, 0, ZT_WIRE_DATA, "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"channel\":0}}");
    } else {
        if (which == STREAM_TEST) append_json(batch, CHANNEL, ZT_WIRE_DATA, "prebind");
        append_json(batch, 0, ZT_WIRE_DATA, bound_reply);
    }
    if (which == STREAM_TEST) {
        const uint8_t grid[] = {80, 0, 24, 0};
        append_json(batch, CHANNEL + 1, ZT_WIRE_DATA, "foreign");
        append_frame(batch, CHANNEL + 1, ZT_WIRE_CLOSE, NULL, 0);
        append_frame(batch, CHANNEL, ZT_WIRE_RESIZE, grid, sizeof(grid));
        append_json(batch, CHANNEL, ZT_WIRE_SIZED_BY, "{\"machine\":\"host-core\"}");
        append_frame(batch, CHANNEL, ZT_WIRE_DATA, replay, sizeof(replay));
        append_json(batch, CHANNEL, ZT_WIRE_SIZED_BY, "{\"machine\":null}");
        append_frame(batch, CHANNEL, ZT_WIRE_DATA, live, sizeof(live));
        append_json(batch, CHANNEL, ZT_WIRE_SIZED_BY, "{\"nobody\":true}");
        append_json(batch, CHANNEL, ZT_WIRE_SIZED_BY, "{}");
    } else if (which == TRUNCATED_TEST || which == OVERSIZE_TEST) {
        uint8_t header[ZT_FRAME_HEADER] = {0};
        zt_wire_put_u32(header, CHANNEL);
        zt_wire_put_u32(header + 5, ZT_FRAME_MAX_PAYLOAD + 1);
        g_byte_array_append(batch, header, sizeof(header) - (which == TRUNCATED_TEST));
    } else if (is_disconnect(which)) {
        append_frame(batch, CHANNEL, ZT_WIRE_DATA, live, sizeof(live));
    }
    write_all(STDOUT_FILENO, batch->data, 5);
    write_all(STDOUT_FILENO, batch->data + 5, batch->len - 5);
    if (which == STREAM_TEST) check_stream_writes(argv[0]);
    else if (which == DETACH_TEST) check_detach(argv[0]);
    else if (which == DISCONNECT_TEST) {
        ZtFrame frame;
        const uint8_t credit[] = {sizeof(live), 0, 0, 0};
        g_autoptr(GByteArray) response = read_frame(&frame);
        g_assert_cmpuint(frame.channel, ==, CHANNEL);
        g_assert_cmpint(frame.kind, ==, ZT_WIRE_CREDIT);
        g_assert_cmpmem(frame.payload, frame.length, credit, sizeof(credit));
        g_assert_cmpint(shutdown(STDOUT_FILENO, SHUT_WR), ==, 0);
        end_of_input();
    } else if (which == RESET_TEST) {
        // Exit only once credit is waiting, without reading it. Linux resets this peer instead of sending EOF.
        struct pollfd pending = {STDIN_FILENO, POLLIN, 0};
        int ready;
        do ready = poll(&pending, 1, 3000); while (ready < 0 && errno == EINTR);
        if (ready != 1 || !(pending.revents & POLLIN)) return 1;
    } else if (which != TRUNCATED_TEST) end_of_input();
    return 0;
}

static void test_wire_frames(void) {
    const uint8_t golden[] = {0x05, 0x04, 0x23, 0x01, 6, 3, 0, 0, 0, 'a', 0, 'z'};
    g_autoptr(GBytes) wire = zt_wire_encode(CHANNEL, ZT_WIRE_AUTOMATIC_INPUT, golden + ZT_FRAME_HEADER, 3);
    size_t length;
    const uint8_t *bytes = g_bytes_get_data(wire, &length);
    g_assert_cmpmem(bytes, length, golden, sizeof(golden));
    ZtFrame frame;
    for (size_t split = 0; split < length; split++) {
        g_assert_cmpint(zt_wire_frame(bytes, split, &frame), ==, ZT_WIRE_MORE);
    }
    g_autoptr(GByteArray) batch = g_byte_array_new();
    g_byte_array_append(batch, bytes, (guint)length);
    append_frame(batch, 2, ZT_WIRE_CLOSE, NULL, 0);
    g_assert_cmpint(zt_wire_frame(batch->data, batch->len, &frame), ==, ZT_WIRE_READY);
    g_assert_cmpuint(frame.channel, ==, CHANNEL);
    g_assert_cmpuint(frame.kind, ==, ZT_WIRE_AUTOMATIC_INPUT);
    g_assert_cmpmem(frame.payload, frame.length, golden + ZT_FRAME_HEADER, 3);
    size_t offset = ZT_FRAME_HEADER + frame.length;
    g_assert_cmpint(zt_wire_frame(batch->data + offset, batch->len - offset, &frame), ==, ZT_WIRE_READY);
    g_assert_cmpuint(frame.channel, ==, 2);
    g_assert_cmpuint(frame.kind, ==, ZT_WIRE_CLOSE);
    g_assert_cmpuint(frame.length, ==, 0);
    uint8_t max[ZT_FRAME_HEADER] = {0};
    zt_wire_put_u32(max + 5, ZT_FRAME_MAX_PAYLOAD);
    g_assert_cmpint(zt_wire_frame(max, sizeof(max), &frame), ==, ZT_WIRE_MORE);
    zt_wire_put_u32(max + 5, ZT_FRAME_MAX_PAYLOAD + 1);
    if (zt_wire_frame(max, sizeof(max), &frame) != ZT_WIRE_TOO_LARGE) {
        g_test_fail_printf("An oversized frame must be refused from its header alone");
    }
    g_assert_null(zt_wire_encode(0, ZT_WIRE_DATA, "", ZT_FRAME_MAX_PAYLOAD + 1));
}

static void test_hello_line(void) {
    size_t length;
    g_autofree uint8_t *line = g_malloc(ZT_HELLO_MAX_LINE);
    memset(line, 'x', ZT_HELLO_MAX_LINE);
    g_assert_cmpint(zt_wire_line(line, ZT_HELLO_MAX_LINE - 1, &length), ==, ZT_WIRE_MORE);
    g_assert_cmpint(zt_wire_line(line, ZT_HELLO_MAX_LINE, &length), ==, ZT_WIRE_TOO_LARGE);
    line[ZT_HELLO_MAX_LINE - 1] = '\n';
    g_assert_cmpint(zt_wire_line(line, ZT_HELLO_MAX_LINE, &length), ==, ZT_WIRE_READY);
    g_assert_cmpuint(length, ==, ZT_HELLO_MAX_LINE - 1);
    const uint8_t coalesced[] = {'{', '}', '\n', 0, 0};
    g_assert_cmpint(zt_wire_line(coalesced, sizeof(coalesced), &length), ==, ZT_WIRE_READY);
    g_assert_cmpuint(length, ==, 2);
}

typedef struct {
    GMainLoop *loop;
    GThread *thread;
    int test, sync;
    size_t index;
} Harness;

static gboolean fail_timeout(void *data) {
    g_error("Fixture timed out: %s", (const char *)data);
}

static void await_signal(int fd) {
    struct pollfd p = {fd, POLLIN, 0};
    int n;
    do n = poll(&p, 1, 3000); while (n < 0 && errno == EINTR);
    g_assert_cmpint(n, ==, 1);
    char byte;
    read_all(fd, &byte, sizeof(byte));
    g_assert_cmpint(byte, ==, '!');
}

static void check_output(const ZtAttachmentEvent *event, const uint8_t *bytes, size_t length) {
    g_assert_cmpint(event->kind, ==, ZT_ATTACHMENT_OUTPUT);
    g_assert_cmpmem(event->output.bytes, event->output.length, bytes, length);
}

static void check_owner(const ZtAttachmentEvent *event, ZtSizeOwner owner, const char *machine) {
    g_assert_cmpint(event->kind, ==, ZT_ATTACHMENT_SIZE_OWNER);
    g_assert_cmpint(event->owner.kind, ==, owner);
    g_assert_cmpstr(event->owner.machine, ==, machine);
}

static void check_stream_event(size_t i, ZtAttachment *attachment, const ZtAttachmentEvent *event, int sync) {
    if (i == 0) {
        g_assert_cmpint(event->kind, ==, ZT_ATTACHMENT_BOUND);
        g_assert_false(zt_attachment_write(attachment, "", 1 << 20));
        g_assert_true(zt_attachment_resize(attachment, 260, 34));
        g_assert_true(zt_attachment_focus(attachment, true));
        g_assert_true(zt_attachment_show(attachment, true));
        g_assert_true(zt_attachment_report(attachment, &(ZtViewerDisplay){.background = "#654321"}));
        g_assert_true(zt_attachment_write(attachment, "input", 5));
    } else if (i == 1) {
        g_assert_cmpint(event->kind, ==, ZT_ATTACHMENT_SIZE);
        g_assert_cmpuint(event->size.columns, ==, 80);
        g_assert_cmpuint(event->size.rows, ==, 24);
    } else if (i == 2) check_owner(event, ZT_OWNER_MACHINE, "host-core");
    else if (i == 3) {
        check_output(event, replay, sizeof(replay));
        // The fixture must receive this write before it can release the callback. Credit cannot precede it.
        g_assert_true(zt_attachment_answer(attachment, "answer", 6));
        await_signal(sync);
    } else if (i == 4) check_owner(event, ZT_OWNER_UNKNOWN_MACHINE, NULL);
    else if (i == 5) check_output(event, live, sizeof(live));
    else if (i == 6) check_owner(event, ZT_OWNER_NOBODY, NULL);
    else if (i == 7) check_owner(event, ZT_OWNER_THIS_VIEWER, NULL);
    else g_assert_not_reached();
}

static void on_event(ZtAttachment *attachment, const ZtAttachmentEvent *event, void *userdata) {
    Harness *harness = userdata;
    g_assert_true(g_thread_self() == harness->thread);
    size_t i = harness->index++;
    if (event->kind == ZT_ATTACHMENT_STOPPED) {
        if (harness->test == STREAM_TEST) {
            g_assert_cmpuint(i, ==, 8);
            g_assert_cmpint(event->stop.kind, ==, ZT_STOP_ENDED);
            g_assert_cmpstr(event->stop.reason, ==, "exited");
            g_assert_true(event->stop.has_exit_code);
            g_assert_cmpint(event->stop.exit_code, ==, 12);
            g_assert_false(event->stop.has_signal);
        } else if (harness->test == DETACH_TEST) {
            g_assert_cmpuint(i, ==, 1);
            g_assert_cmpint(event->stop.kind, ==, ZT_STOP_DETACHED);
            await_signal(harness->sync);
        } else if (is_disconnect(harness->test)) {
            g_assert_cmpuint(i, ==, 2);
            if (event->stop.kind != ZT_STOP_DISCONNECTED) {
                g_test_fail_printf("A disconnect on a frame boundary must report link loss (got stop %d)",
                                   event->stop.kind);
            }
        } else if (harness->test == REFUSAL_TEST) {
            g_assert_cmpuint(i, ==, 0);
            g_assert_cmpint(event->stop.kind, ==, ZT_STOP_REFUSED);
            g_assert_cmpstr(event->stop.reason, ==, "not_found");
            g_assert_cmpstr(event->stop.message, ==, "Gone");
            g_assert_true(event->stop.removed);
        } else if (harness->test == GENERATION_TEST || harness->test == HELLO_REFUSAL_TEST) {
            g_assert_cmpuint(i, ==, 0);
            g_assert_cmpint(event->stop.kind, ==, ZT_STOP_UNSUPPORTED_GENERATION);
            g_assert_cmpstr(event->stop.reason, ==, "unsupported_generation");
        } else {
            g_assert_cmpuint(i, ==, harness->test == TRUNCATED_TEST || harness->test == OVERSIZE_TEST);
            g_assert_cmpint(event->stop.kind, ==, ZT_STOP_PROTOCOL_ERROR);
            g_assert_nonnull(event->stop.message);
        }
        g_assert_false(zt_attachment_write(attachment, "stopped", 7));
        g_main_loop_quit(harness->loop);
    } else if (harness->test == STREAM_TEST) {
        check_stream_event(i, attachment, event, harness->sync);
    } else if (i == 0) {
        g_assert_cmpint(event->kind, ==, ZT_ATTACHMENT_BOUND);
        if (harness->test == DETACH_TEST) {
            g_assert_true(zt_attachment_write(attachment, "last", 4));
            zt_attachment_detach(attachment);
            zt_attachment_detach(attachment);
            g_assert_false(zt_attachment_answer(attachment, "late", 4));
        }
    } else {
        g_assert_true(is_disconnect(harness->test));
        g_assert_cmpuint(i, ==, 1);
        check_output(event, live, sizeof(live));
    }
}

static void test_attachment(gconstpointer data) {
    int which = GPOINTER_TO_INT(data);
    g_autoptr(GError) error = NULL;
    g_autofree char *self = g_file_read_link("/proc/self/exe", &error);
    g_assert_no_error(error);
    g_autofree char *dir = g_dir_make_tmp("zen-attachment-XXXXXX", &error);
    g_assert_no_error(error);
    g_autofree char *executable = g_build_filename(dir, test_names[which], NULL);
    g_assert_cmpint(symlink(self, executable), ==, 0);
    g_autofree char *sync = g_build_filename(dir, "sync", NULL);
    g_assert_cmpint(mkfifo(sync, 0600), ==, 0);
    int fd = open(sync, O_RDWR | O_CLOEXEC);
    g_assert_cmpint(fd, >=, 0);

    g_autoptr(GMainContext) context = g_main_context_new();
    g_autoptr(GMainLoop) loop = g_main_loop_new(context, false);
    Harness harness = {.loop = loop, .thread = g_thread_self(), .test = which, .sync = fd};
    g_autoptr(GSource) timeout = g_timeout_source_new_seconds(5);
    g_source_set_callback(timeout, fail_timeout, (void *)test_names[which], NULL);
    g_source_attach(timeout, context);
    const char *palette[] = {"#aabbcc"};
    const ZtViewerDisplay display = {
        .background = "#123456", .foreground = "#eeeeee", .cursor = "#000000", .cell_width = 12, .cell_height = 24,
        .palette = palette, .palette_length = G_N_ELEMENTS(palette),
    };
    ZtAttachmentOptions options = {executable, request_address, 80, 24, false, &display};
    g_assert_nonnull(zt_attachment_start(&options, context, on_event, &harness, &error));
    g_assert_no_error(error);
    g_main_loop_run(loop);
    g_source_destroy(timeout);
    close(fd);
    g_assert_cmpint(g_unlink(sync), ==, 0);
    g_assert_cmpint(g_unlink(executable), ==, 0);
    g_assert_cmpint(g_rmdir(dir), ==, 0);
}

int main(int argc, char **argv) {
    if (argc > 1 && g_str_equal(argv[1], "connect")) return fixture(argc, argv);
    g_test_init(&argc, &argv, NULL);
    g_test_add_func("/frame/split-coalesced-and-bounds", test_wire_frames);
    g_test_add_func("/hello/line-bounds", test_hello_line);
    for (size_t i = 0; i < G_N_ELEMENTS(test_names); i++) {
        g_autofree char *path = g_strdup_printf("/attachment/%s", test_names[i]);
        g_test_add_data_func(path, GINT_TO_POINTER((int)i), test_attachment);
    }
    return g_test_run();
}
