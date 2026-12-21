#include "attachment.h"

#include "frame.h"
#include "server_json.h"
#include <errno.h>
#include <fcntl.h>
#include <gio/gio.h>
#include <poll.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/socket.h>
#include <unistd.h>

enum {
    READ_CHUNK = 64 << 10,
    QUEUED_BYTES = 1 << 20,
    QUEUED_FRAMES = 1024,
    MAX_ARG = 4096,
    HELLO_SECONDS = 30,
    LOCAL_ATTACH_SECONDS = 15,
    REMOTE_ATTACH_SECONDS = 75,
    DRAIN_SECONDS = 2,
};

struct ZtAttachment {
    GMainContext *delivery_context;
    ZtAttachmentHandler handler;
    void *userdata;
    char *executable;
    int attach_seconds;
    GBytes *request;
    int wake;
    GMutex lock;
    GCond delivered;
    GQueue writes;
    size_t queued_bytes, queued_frames;
    uint32_t channel, credit;
    bool detach_requested, stopped, event_pending;
};

typedef struct {
    ZtAttachment *attachment;
    ZtAttachmentEvent event;
    GBytes *output;
} Delivery;

typedef enum { HELLO, ATTACH, STREAM } Stage;
typedef enum { WIRE_REQUEST, WIRE_COMMAND, WIRE_CREDIT, WIRE_DETACH } WriteKind;

typedef struct {
    ZtAttachment *attachment;
    int fd;
    Stage stage;
    uint32_t channel;
    GByteArray *input;
    size_t consumed;
    GBytes *writing;
    size_t written;
    WriteKind write_kind;
    gint64 deadline;
    bool closing, write_closed, write_broken;
} Link;

static void wake_worker(ZtAttachment *attachment) {
    int result;
    do result = eventfd_write(attachment->wake, 1); while (result < 0 && errno == EINTR);
}

static void free_attachment(ZtAttachment *attachment) {
    close(attachment->wake);
    g_bytes_unref(attachment->request);
    g_queue_clear_full(&attachment->writes, (GDestroyNotify)g_bytes_unref);
    g_cond_clear(&attachment->delivered);
    g_mutex_clear(&attachment->lock);
    g_main_context_unref(attachment->delivery_context);
    g_free(attachment->executable);
    g_free(attachment);
}

static gboolean dispatch_event(void *data) {
    Delivery *delivery = data;
    ZtAttachment *attachment = delivery->attachment;
    const ZtAttachmentEvent *event = &delivery->event;
    if (event->kind == ZT_ATTACHMENT_STOPPED) {
        attachment->handler(attachment, event, attachment->userdata);
        free_attachment(attachment);
        return G_SOURCE_REMOVE;
    }

    g_mutex_lock(&attachment->lock);
    bool deliver = !attachment->detach_requested;
    g_mutex_unlock(&attachment->lock);
    if (deliver) attachment->handler(attachment, event, attachment->userdata);

    g_mutex_lock(&attachment->lock);
    if (deliver && !attachment->detach_requested && event->kind == ZT_ATTACHMENT_OUTPUT) {
        attachment->credit += (uint32_t)event->output.length;
    }
    attachment->event_pending = false;
    wake_worker(attachment);
    g_cond_signal(&attachment->delivered);
    g_mutex_unlock(&attachment->lock);
    return G_SOURCE_REMOVE;
}

static void free_delivery(void *data) {
    Delivery *delivery = data;
    if (delivery->event.kind == ZT_ATTACHMENT_SIZE_OWNER) g_free((void *)delivery->event.owner.machine);
    if (delivery->event.kind == ZT_ATTACHMENT_STOPPED) {
        g_free((void *)delivery->event.stop.reason);
        g_free((void *)delivery->event.stop.message);
    }
    g_clear_pointer(&delivery->output, g_bytes_unref);
    g_free(delivery);
}

static void post_event(ZtAttachment *attachment, ZtAttachmentEvent event, GBytes *output) {
    if (event.kind != ZT_ATTACHMENT_STOPPED) {
        g_mutex_lock(&attachment->lock);
        attachment->event_pending = true;
        g_mutex_unlock(&attachment->lock);
    }
    Delivery *delivery = g_new(Delivery, 1);
    *delivery = (Delivery){attachment, event, output};
    // An idle source never calls the handler on the I/O worker, even if the context is idle.
    GSource *source = g_idle_source_new();
    g_source_set_priority(source, G_PRIORITY_DEFAULT);
    g_source_set_callback(source, dispatch_event, delivery, free_delivery);
    g_source_attach(source, attachment->delivery_context);
    g_source_unref(source);
}

static bool enqueue(ZtAttachment *attachment, ZtWireKind kind, const void *payload, size_t size) {
    if (size > QUEUED_BYTES - ZT_FRAME_HEADER || (size && !payload)) return false;
    g_mutex_lock(&attachment->lock);
    size_t wire_size = size + ZT_FRAME_HEADER;
    bool accepts = attachment->channel && !attachment->detach_requested && !attachment->stopped &&
        attachment->queued_frames < QUEUED_FRAMES && wire_size <= QUEUED_BYTES - attachment->queued_bytes;
    if (accepts && size) {
        g_queue_push_tail(&attachment->writes, zt_wire_encode(attachment->channel, kind, payload, size));
        attachment->queued_bytes += wire_size;
        attachment->queued_frames++;
        wake_worker(attachment);
    }
    g_mutex_unlock(&attachment->lock);
    return accepts;
}

bool zt_attachment_write(ZtAttachment *attachment, const void *bytes, size_t length) {
    return enqueue(attachment, ZT_WIRE_DATA, bytes, length);
}

bool zt_attachment_answer(ZtAttachment *attachment, const void *bytes, size_t length) {
    return enqueue(attachment, ZT_WIRE_AUTOMATIC_INPUT, bytes, length);
}

bool zt_attachment_resize(ZtAttachment *attachment, uint16_t columns, uint16_t rows) {
    if (!columns || !rows) return false;
    uint8_t bytes[4];
    zt_wire_put_u16(bytes, columns);
    zt_wire_put_u16(bytes + 2, rows);
    return enqueue(attachment, ZT_WIRE_RESIZE, bytes, sizeof(bytes));
}

bool zt_attachment_focus(ZtAttachment *attachment, bool focused) {
    uint8_t value = focused;
    return enqueue(attachment, ZT_WIRE_FOCUS, &value, sizeof(value));
}

bool zt_attachment_show(ZtAttachment *attachment, bool shown) {
    uint8_t value = shown;
    return enqueue(attachment, ZT_WIRE_SHOWN, &value, sizeof(value));
}

bool zt_attachment_report(ZtAttachment *attachment, const ZtViewerDisplay *display) {
    g_autofree char *json = zt_server_display(display);
    return json && enqueue(attachment, ZT_WIRE_FACTS, json, strlen(json));
}

void zt_attachment_detach(ZtAttachment *attachment) {
    g_mutex_lock(&attachment->lock);
    if (!attachment->stopped) {
        attachment->detach_requested = true;
        wake_worker(attachment);
    }
    g_mutex_unlock(&attachment->lock);
}

static gint64 deadline_in(int seconds) {
    return g_get_monotonic_time() + (gint64)seconds * G_TIME_SPAN_SECOND;
}

static void stop_with(ZtAttachmentEvent *stop, ZtAttachmentStop kind, const char *message) {
    stop->stop.kind = kind;
    stop->stop.message = g_strdup(message);
}

static GSubprocess *open_link(Link *link, GError **error) {
    g_autoptr(GSubprocessLauncher) launcher = NULL;
    int sockets[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sockets) < 0) goto failed;
    int output = fcntl(sockets[1], F_DUPFD_CLOEXEC, 3);
    if (output < 0 || fcntl(sockets[0], F_SETFL, O_NONBLOCK) < 0) {
        int saved = errno;
        if (output >= 0) close(output);
        close(sockets[0]);
        close(sockets[1]);
        errno = saved;
        goto failed;
    }
    launcher = g_subprocess_launcher_new(G_SUBPROCESS_FLAGS_NONE);
    g_subprocess_launcher_take_stdin_fd(launcher, sockets[1]);
    g_subprocess_launcher_take_stdout_fd(launcher, output);
    link->fd = sockets[0];
    return g_subprocess_launcher_spawn(launcher, error, link->attachment->executable,
                                       "connect", "--session", "dev-app", NULL);

failed:
    g_set_error(error, G_IO_ERROR, g_io_error_from_errno(errno), "Connect channel: %s", g_strerror(errno));
    return NULL;
}

static bool receive_stream(Link *link, const ZtFrame *frame, ZtAttachmentEvent *stop) {
    ZtAttachmentEvent event = {0};
    GBytes *output = NULL;
    switch (frame->kind) {
        case ZT_WIRE_DATA:
            if (!frame->length) return true;
            event.kind = ZT_ATTACHMENT_OUTPUT;
            output = g_bytes_new(frame->payload, frame->length);
            event.output.bytes = g_bytes_get_data(output, &event.output.length);
            break;
        case ZT_WIRE_RESIZE:
            if (frame->length != 4) return true;
            event.kind = ZT_ATTACHMENT_SIZE;
            event.size.columns = zt_wire_u16(frame->payload);
            event.size.rows = zt_wire_u16(frame->payload + 2);
            break;
        case ZT_WIRE_SIZED_BY:
            event.kind = ZT_ATTACHMENT_SIZE_OWNER;
            if (!zt_server_owner(frame->payload, frame->length, &event)) return true;
            break;
        case ZT_WIRE_CLOSE:
            zt_server_ending(frame->payload, frame->length, stop);
            return false;
        default:
            return true;
    }
    post_event(link->attachment, event, output);
    return true;
}

static bool consume_input(Link *link, ZtAttachmentEvent *stop) {
    ZtAttachment *attachment = link->attachment;
    while (link->consumed < link->input->len) {
        const uint8_t *start = link->input->data + link->consumed;
        size_t available = link->input->len - link->consumed;
        if (link->stage == HELLO) {
            size_t length;
            ZtWireRead result = zt_wire_line(start, available, &length);
            if (result == ZT_WIRE_MORE) break;
            if (result == ZT_WIRE_TOO_LARGE) {
                stop_with(stop, ZT_STOP_PROTOCOL_ERROR, "Hello reply exceeds 64 KiB");
                return false;
            }
            if (link->writing) {
                stop_with(stop, ZT_STOP_PROTOCOL_ERROR, "Hello reply arrived before its request was sent");
                return false;
            }
            if (!zt_server_reply(start, length, true, NULL, stop)) return false;
            link->consumed += length + 1;
            link->stage = ATTACH;
            link->deadline = deadline_in(attachment->attach_seconds);
            link->writing = g_bytes_ref(attachment->request);
            continue;
        }

        ZtFrame frame;
        ZtWireRead result = zt_wire_frame(start, available, &frame);
        if (result == ZT_WIRE_MORE) break;
        if (result == ZT_WIRE_TOO_LARGE) {
            stop_with(stop, ZT_STOP_PROTOCOL_ERROR, "Frame payload exceeds 16 MiB");
            return false;
        }
        link->consumed += ZT_FRAME_HEADER + frame.length;
        if (link->stage == ATTACH) {
            if (frame.channel || frame.kind != ZT_WIRE_DATA) continue;
            if (link->writing) {
                stop_with(stop, ZT_STOP_PROTOCOL_ERROR, "Attach reply arrived before its request was sent");
                return false;
            }
            if (!zt_server_reply(frame.payload, frame.length, false, &link->channel, stop)) return false;
            link->stage = STREAM;
            link->deadline = 0;
            g_mutex_lock(&attachment->lock);
            attachment->channel = link->channel;
            g_mutex_unlock(&attachment->lock);
            post_event(attachment, (ZtAttachmentEvent){.kind = ZT_ATTACHMENT_BOUND}, NULL);
            return true;
        }
        if (frame.channel == link->channel) {
            // Deliver at most one event before waiting for consumption, including when recv coalesces frames.
            return receive_stream(link, &frame, stop);
        }
    }
    return true;
}

static void next_write(Link *link) {
    if (link->writing || link->write_closed || link->write_broken || !link->channel) return;
    ZtAttachment *attachment = link->attachment;
    g_mutex_lock(&attachment->lock);
    if (!link->closing && attachment->credit) {
        uint8_t payload[4];
        zt_wire_put_u32(payload, attachment->credit);
        attachment->credit = 0;
        link->writing = zt_wire_encode(link->channel, ZT_WIRE_CREDIT, payload, sizeof(payload));
        link->write_kind = WIRE_CREDIT;
    } else if ((link->writing = g_queue_pop_head(&attachment->writes))) {
        link->write_kind = WIRE_COMMAND;
    } else if (link->closing) {
        link->writing = zt_wire_encode(link->channel, ZT_WIRE_CLOSE, NULL, 0);
        link->write_kind = WIRE_DETACH;
    }
    g_mutex_unlock(&attachment->lock);
}

static void half_close(Link *link) {
    if (!link->write_closed) shutdown(link->fd, SHUT_WR);
    link->write_closed = true;
}

static void flush_write(Link *link) {
    size_t size;
    const uint8_t *data = g_bytes_get_data(link->writing, &size);
    ssize_t sent = send(link->fd, data + link->written, size - link->written, MSG_NOSIGNAL);
    if (sent < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) return;
    if (sent <= 0) {
        // A peer can close its input with final output still in the read buffer.
        link->write_broken = true;
        if (!link->deadline) link->deadline = deadline_in(DRAIN_SECONDS);
        return;
    }
    link->written += (size_t)sent;
    if (link->written != size) return;
    if (link->write_kind == WIRE_COMMAND) {
        ZtAttachment *attachment = link->attachment;
        g_mutex_lock(&attachment->lock);
        attachment->queued_bytes -= size;
        attachment->queued_frames--;
        g_mutex_unlock(&attachment->lock);
    }
    if (link->write_kind == WIRE_DETACH) half_close(link);
    g_clear_pointer(&link->writing, g_bytes_unref);
    link->written = 0;
}

static bool read_link(Link *link, ZtAttachmentEvent *stop) {
    uint8_t bytes[READ_CHUNK];
    ssize_t received = recv(link->fd, bytes, sizeof(bytes), 0);
    if (received > 0) {
        if (!link->closing) zt_wire_append_read(link->input, &link->consumed, bytes, (guint)received);
        return true;
    }
    if (received < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) return true;
    // The helper can exit with a credit frame unread, which resets the socket instead of yielding EOF.
    bool peer_closed = received == 0 || (received < 0 && errno == ECONNRESET);
    if (link->closing && link->write_closed) {
        stop_with(stop, ZT_STOP_DETACHED, NULL);
    } else if (!peer_closed) {
        stop_with(stop, ZT_STOP_LINK_ERROR, g_strerror(errno));
    } else if (link->consumed < link->input->len && !link->closing) {
        stop_with(stop, ZT_STOP_PROTOCOL_ERROR, "Truncated server reply or frame");
    } else if (link->stage == HELLO) {
        stop_with(stop, ZT_STOP_LINK_ERROR, "Connect exited before hello");
    } else {
        stop_with(stop, ZT_STOP_DISCONNECTED, NULL);
    }
    return false;
}

static void pump(Link *link, ZtAttachmentEvent *stop) {
    ZtAttachment *attachment = link->attachment;
    for (;;) {
        g_mutex_lock(&attachment->lock);
        bool detach = attachment->detach_requested;
        bool can_read = !attachment->event_pending && attachment->credit <= UINT32_MAX - ZT_FRAME_MAX_PAYLOAD;
        g_mutex_unlock(&attachment->lock);
        if (detach && !link->closing) {
            link->closing = true;
            link->deadline = deadline_in(DRAIN_SECONDS);
            if (!link->channel) half_close(link);
        }
        if (!link->closing && can_read && link->consumed < link->input->len) {
            size_t available = link->input->len - link->consumed;
            if (!consume_input(link, stop)) return;
            if (link->input->len - link->consumed < available) continue;
        }
        next_write(link);

        short interest = (link->closing || can_read ? POLLIN : 0) |
            (link->writing && !link->write_closed && !link->write_broken ? POLLOUT : 0);
        struct pollfd fds[] = {{attachment->wake, POLLIN, 0}, {interest ? link->fd : -1, interest, 0}};
        gint64 left = link->deadline ? link->deadline - g_get_monotonic_time() : 0;
        if (link->deadline && left <= 0) {
            if (link->closing && link->write_closed) stop_with(stop, ZT_STOP_DETACHED, NULL);
            else if (link->closing) stop_with(stop, ZT_STOP_TIMEOUT, "Could not flush detach");
            else if (link->write_broken) stop_with(stop, ZT_STOP_LINK_ERROR, "Connect stopped accepting writes");
            else stop_with(stop, ZT_STOP_TIMEOUT, link->stage == HELLO ? "No hello reply" : "No attach reply");
            return;
        }
        int ready = poll(fds, G_N_ELEMENTS(fds), link->deadline ? (int)((left + 999) / 1000) : -1);
        if (ready < 0) {
            if (errno == EINTR) continue;
            stop_with(stop, ZT_STOP_LINK_ERROR, g_strerror(errno));
            return;
        }
        if (fds[0].revents) {
            eventfd_t value;
            (void)eventfd_read(attachment->wake, &value);
            continue;
        }
        if (fds[1].revents & POLLNVAL) {
            stop_with(stop, ZT_STOP_LINK_ERROR, "Invalid connect channel");
            return;
        }
        if ((interest & POLLIN) && (fds[1].revents & (POLLIN | POLLERR | POLLHUP))) {
            if (!read_link(link, stop)) return;
        }
        if ((interest & POLLOUT) && (fds[1].revents & (POLLOUT | POLLERR | POLLHUP))) flush_write(link);
    }
}

static void *run_link(void *data) {
    ZtAttachment *attachment = data;
    Link link = {.attachment = attachment, .fd = -1};
    ZtAttachmentEvent stop = {.kind = ZT_ATTACHMENT_STOPPED};
    g_autoptr(GError) error = NULL;
    g_autoptr(GSubprocess) child = open_link(&link, &error);
    if (!child) {
        stop_with(&stop, ZT_STOP_LINK_ERROR, error->message);
    } else {
        link.input = g_byte_array_sized_new(READ_CHUNK);
        link.writing = zt_server_hello();
        link.deadline = deadline_in(HELLO_SECONDS);
        pump(&link, &stop);
        g_byte_array_unref(link.input);
        g_clear_pointer(&link.writing, g_bytes_unref);
    }
    g_mutex_lock(&attachment->lock);
    attachment->stopped = true;
    g_mutex_unlock(&attachment->lock);

    if (link.fd >= 0) close(link.fd);
    if (child) {
        g_subprocess_force_exit(child);
        g_subprocess_wait(child, NULL, NULL);
    }
    g_mutex_lock(&attachment->lock);
    while (attachment->event_pending) g_cond_wait(&attachment->delivered, &attachment->lock);
    g_mutex_unlock(&attachment->lock);
    post_event(attachment, stop, NULL);
    return NULL;
}

ZtAttachment *zt_attachment_start(const ZtAttachmentOptions *options, GMainContext *delivery_context,
                                 ZtAttachmentHandler handler, void *userdata, GError **error) {
    if (!delivery_context || delivery_context == g_main_context_default()) {
        g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT, "A private delivery context is required");
        return NULL;
    }
    if (!options || !handler || !options->executable || !options->executable[0] ||
        strnlen(options->executable, MAX_ARG + 1) > MAX_ARG || !options->address || !options->address[0] ||
        strnlen(options->address, MAX_ARG + 1) > MAX_ARG || !g_utf8_validate(options->address, -1, NULL) ||
        !options->columns || !options->rows) {
        g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT, "An executable, terminal address and grid are required");
        return NULL;
    }
    g_autoptr(GBytes) request = zt_server_attach(options);
    if (!request) {
        g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT, "Invalid viewer display");
        return NULL;
    }
    int wake = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    if (wake < 0) {
        g_set_error(error, G_IO_ERROR, g_io_error_from_errno(errno), "Transport wakeup: %s", g_strerror(errno));
        return NULL;
    }
    ZtAttachment *attachment = g_new0(ZtAttachment, 1);
    *attachment = (ZtAttachment){
        .delivery_context = g_main_context_ref(delivery_context),
        .handler = handler,
        .userdata = userdata,
        .executable = g_strdup(options->executable),
        .attach_seconds = strchr(options->address, '/') ? REMOTE_ATTACH_SECONDS : LOCAL_ATTACH_SECONDS,
        .request = g_steal_pointer(&request),
        .wake = wake,
    };
    g_mutex_init(&attachment->lock);
    g_cond_init(&attachment->delivered);
    GThread *thread = g_thread_try_new("zen-attach", run_link, attachment, error);
    if (!thread) {
        free_attachment(attachment);
        return NULL;
    }
    g_thread_unref(thread);
    return attachment;
}
