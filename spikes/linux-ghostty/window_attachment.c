#include "window_attachment.h"

#include "attachment.h"
#include "attachment_grid.h"

#include <string.h>

struct WindowAttachment {
    WindowAttachmentOptions options;
    external_io_sink_s sink;
    ghostty_surface_t surface;
    GMainLoop *delivery;
    ZtAttachment *attachment;
    GMutex lock;
    GCond changed;
    AttachmentGrids grids;
    ZtViewerDisplay display;
    int width, height;
    double scale, applied_scale;
    guint layout_idle, smoke_idle;
    bool shown, focused, bound, closing, failed;
    bool layout_dirty, applying, feeding;
    bool smoke_replayed, smoke_complete;
};

static gboolean apply_layout(gpointer data);
static void receive(ZtAttachment *attachment, const ZtAttachmentEvent *event, void *data);

static void queue_layout_locked(WindowAttachment *link) {
    if (!link->layout_idle && link->layout_dirty && !link->feeding && !link->applying && !link->closing
        && !resize_pending(&link->grids)) {
        link->layout_idle = g_idle_add(apply_layout, link);
    }
}

static void close_locked(WindowAttachment *link) {
    link->closing = true;
    if (link->attachment) zt_attachment_detach(link->attachment);
    g_cond_broadcast(&link->changed);
}

static gboolean delivery_finished(gpointer data) {
    WindowAttachment *link = data;
    g_clear_handle_id(&link->layout_idle, g_source_remove);
    g_clear_handle_id(&link->smoke_idle, g_source_remove);
    link->options.stopped(link->options.userdata, !link->failed);
    return G_SOURCE_REMOVE;
}

static gpointer run_delivery(gpointer data) {
    WindowAttachment *link = data;
    // The starter holds this lock until the transport handle is published.
    g_mutex_lock(&link->lock);
    bool started = link->attachment != NULL;
    g_mutex_unlock(&link->lock);
    if (started) g_main_loop_run(link->delivery);
    g_idle_add(delivery_finished, link);
    return NULL;
}

static void start_locked(WindowAttachment *link) {
    g_autoptr(GMainContext) context = g_main_context_new();
    link->delivery = g_main_loop_new(context, FALSE);
    g_autoptr(GError) error = NULL;
    GThread *thread = g_thread_try_new("zen-delivery", run_delivery, link, &error);
    if (!thread) {
        g_printerr("Start delivery: %s\n", error->message);
        link->failed = true;
        close_locked(link);
        g_idle_add(delivery_finished, link);
        return;
    }
    const ZtAttachmentOptions options = {
        .executable = link->options.executable,
        .address = link->options.address,
        .columns = link->grids.fit.columns,
        .rows = link->grids.fit.rows,
        .shown = link->shown,
        .display = &link->display,
    };
    link->attachment = zt_attachment_start(&options, context, receive, link, &error);
    if (link->attachment) {
        g_print("Attaching to %s at fitted grid %ux%u\n", options.address, options.columns, options.rows);
    } else {
        g_printerr("Start attachment: %s\n", error->message);
        link->failed = true;
        close_locked(link);
    }
    g_thread_unref(thread);
}

static uint16_t fit_cells(uint64_t pixels, uint32_t padding, uint32_t cell) {
    return CLAMP((MAX(pixels, padding) - padding) / cell, 1, UINT16_MAX);
}

static gboolean apply_layout(gpointer data) {
    WindowAttachment *link = data;
    g_mutex_lock(&link->lock);
    link->layout_idle = 0;
    if (link->closing || link->feeding || resize_pending(&link->grids)) {
        g_mutex_unlock(&link->lock);
        return G_SOURCE_REMOVE;
    }
    link->layout_dirty = false;
    link->applying = true;
    AttachmentGrid terminal = link->grids.terminal;
    g_mutex_unlock(&link->lock);

    if (link->applied_scale != link->scale) {
        link->applied_scale = link->scale;
        ghostty_surface_set_content_scale(link->surface, link->scale, link->scale);
    }
    ghostty_surface_size_s size = ghostty_surface_size(link->surface);
    // The pinned default config has 2 points on each side at 96 * scale DPI.
    const uint32_t padding = 2 * (uint32_t)(2.0 * 96.0 * link->scale / 72.0 + 0.5);
    const bool has_cells = size.cell_width_px && size.cell_height_px;
    AttachmentGrid fit = {0};
    if (has_cells) {
        fit = (AttachmentGrid){
            fit_cells((uint64_t)((double)link->width * link->scale + 0.5), padding, size.cell_width_px),
            fit_cells((uint64_t)((double)link->height * link->scale + 0.5), padding, size.cell_height_px),
        };
    }
    bool valid = has_cells;
    if (valid && grid_valid(terminal)) {
        const uint64_t width = (uint64_t)terminal.columns * size.cell_width_px + padding;
        const uint64_t height = (uint64_t)terminal.rows * size.cell_height_px + padding;
        // The spike copies these frame buffers to CPU memory.
        valid = width <= 8192 && height <= 8192;
        if (valid) {
            ghostty_surface_set_size(link->surface, width, height);
            size = ghostty_surface_size(link->surface);
            valid = size.columns == terminal.columns && size.rows == terminal.rows;
        }
    }

    g_mutex_lock(&link->lock);
    link->applying = false;
    if (!valid && !link->closing) {
        g_printerr("Cannot draw the attachment grid %ux%u\n", terminal.columns, terminal.rows);
        link->failed = true;
        close_locked(link);
    }
    if (!link->closing) {
        const bool resized = set_viewer_fit(&link->grids, fit);
        if (grid_valid(terminal)) {
            link->grids.requested = (SurfaceGrid){terminal, size.cell_width_px, size.cell_height_px};
        }
        const bool cells_changed = size.cell_width_px != link->display.cell_width
            || size.cell_height_px != link->display.cell_height;
        link->display.cell_width = size.cell_width_px;
        link->display.cell_height = size.cell_height_px;
        if (!link->delivery && link->shown) {
            start_locked(link);
        } else if (link->bound) {
            if (resized) {
                g_print("Fitted grid %ux%u\n", fit.columns, fit.rows);
                zt_attachment_resize(link->attachment, fit.columns, fit.rows);
            }
            if (cells_changed) zt_attachment_report(link->attachment, &link->display);
        }
        queue_layout_locked(link);
    }
    bool failed_before_start = link->failed && !link->delivery;
    g_cond_broadcast(&link->changed);
    g_mutex_unlock(&link->lock);
    if (failed_before_start) delivery_finished(link);
    return G_SOURCE_REMOVE;
}

static gboolean smoke_progress(gpointer data) {
    WindowAttachment *link = data;
    g_mutex_lock(&link->lock);
    link->smoke_idle = 0;
    const bool complete = link->smoke_complete;
    const bool closing = link->closing;
    g_mutex_unlock(&link->lock);
    if (!closing) link->options.smoke_progress(link->options.userdata, complete);
    return G_SOURCE_REMOVE;
}

static void inspect_smoke_screen(WindowAttachment *link) {
    if (!link->options.replay_marker || link->smoke_complete) return;
    const ghostty_selection_s screen = {
        .top_left = {.tag = GHOSTTY_POINT_SCREEN, .coord = GHOSTTY_POINT_COORD_TOP_LEFT},
        .bottom_right = {.tag = GHOSTTY_POINT_SCREEN, .coord = GHOSTTY_POINT_COORD_BOTTOM_RIGHT},
    };
    ghostty_text_s text;
    if (!ghostty_surface_read_text(link->surface, screen, &text)) return;
    const char *marker = link->smoke_replayed ? link->options.live_marker : link->options.replay_marker;
    g_autofree char *screen_text = text.text_len ? g_strndup(text.text, text.text_len) : NULL;
    ghostty_surface_free_text(link->surface, &text);
    if (!screen_text) return;
    g_auto(GStrv) lines = g_strsplit(screen_text, "\n", -1);
    bool found = false;
    for (char **line = lines; marker && *line && !found; ++line) {
        found = strcmp(g_strstrip(*line), marker) == 0;
    }
    if (!found) return;

    g_print("Embedded screen contains %s\n", marker);
    g_mutex_lock(&link->lock);
    link->smoke_complete = link->smoke_replayed || !link->options.live_marker;
    link->smoke_replayed = true;
    if (!link->smoke_idle) link->smoke_idle = g_idle_add(smoke_progress, link);
    g_mutex_unlock(&link->lock);
}

static void feed_output(WindowAttachment *link, const ZtAttachmentEvent *event) {
    g_mutex_lock(&link->lock);
    const gint64 deadline = g_get_monotonic_time() + 5 * G_TIME_SPAN_SECOND;
    while (!link->closing && (link->applying || link->layout_dirty || !grid_can_feed(&link->grids))) {
        if (!grid_valid(link->grids.terminal) || !g_cond_wait_until(&link->changed, &link->lock, deadline)) {
            g_printerr("Output arrived without a usable terminal grid (%ux%u)\n",
                       link->grids.terminal.columns, link->grids.terminal.rows);
            link->failed = true;
            close_locked(link);
        }
    }
    const bool feed = !link->closing;
    if (feed) link->feeding = true;
    g_mutex_unlock(&link->lock);
    if (!feed) return;

    ghostty_surface_external_output(link->surface, event->output.bytes, event->output.length);
    inspect_smoke_screen(link);
    g_mutex_lock(&link->lock);
    link->feeding = false;
    queue_layout_locked(link);
    g_mutex_unlock(&link->lock);
    // The transport returns credit only after this callback returns.
}

static void receive(ZtAttachment *attachment, const ZtAttachmentEvent *event, void *data) {
    WindowAttachment *link = data;
    if (event->kind == ZT_ATTACHMENT_OUTPUT) {
        feed_output(link, event);
        return;
    }
    g_mutex_lock(&link->lock);
    if (link->closing && event->kind != ZT_ATTACHMENT_STOPPED) {
        g_mutex_unlock(&link->lock);
        return;
    }
    const bool resized = attachment_grid_event(&link->grids, event);
    switch (event->kind) {
        case ZT_ATTACHMENT_BOUND:
            link->bound = true;
            zt_attachment_resize(attachment, link->grids.fit.columns, link->grids.fit.rows);
            zt_attachment_report(attachment, &link->display);
            zt_attachment_show(attachment, link->shown);
            zt_attachment_focus(attachment, link->focused);
            break;
        case ZT_ATTACHMENT_SIZE:
            if (resized) {
                g_print("Terminal grid %ux%u\n", event->size.columns, event->size.rows);
                link->layout_dirty = true;
                queue_layout_locked(link);
            }
            break;
        case ZT_ATTACHMENT_SIZE_OWNER: {
            const char *owner = "unknown machine";
            switch (link->grids.owner) {
                case ZT_OWNER_THIS_VIEWER: owner = "this viewer"; break;
                case ZT_OWNER_MACHINE: owner = event->owner.machine; break;
                case ZT_OWNER_UNKNOWN_MACHINE: break;
                case ZT_OWNER_NOBODY: owner = "nobody"; break;
            }
            g_print("Size owner: %s\n", owner);
            break;
        }
        case ZT_ATTACHMENT_STOPPED:
            link->attachment = NULL;
            link->bound = false;
            if (event->stop.kind != ZT_STOP_DETACHED && event->stop.kind != ZT_STOP_ENDED) link->failed = true;
            close_locked(link);
            g_print("Attachment stopped: %s%s%s\n",
                    event->stop.kind == ZT_STOP_DETACHED ? "detached" :
                    (event->stop.reason ? event->stop.reason : "stream ended"),
                    event->stop.message ? ": " : "", event->stop.message ? event->stop.message : "");
            g_main_loop_quit(link->delivery);
            break;
        case ZT_ATTACHMENT_OUTPUT: break;
    }
    g_mutex_unlock(&link->lock);
}

static void surface_bytes(void *data, external_io_bytes_e kind, GBytes *bytes) {
    WindowAttachment *link = data;
    gsize length;
    const void *input = g_bytes_get_data(bytes, &length);
    g_mutex_lock(&link->lock);
    if (link->bound && !link->closing) {
        const bool sent = kind == EXTERNAL_IO_TYPED ? zt_attachment_write(link->attachment, input, length)
                                                   : zt_attachment_answer(link->attachment, input, length);
        if (!sent) g_printerr("Attachment did not queue %s bytes\n", kind == EXTERNAL_IO_TYPED ? "typed" : "reply");
        else if (link->options.live_marker && kind == EXTERNAL_IO_AUTOMATIC) {
            g_print("Queued automatic reply (%zu bytes)\n", length);
        }
    }
    g_mutex_unlock(&link->lock);
    g_bytes_unref(bytes);
}

static void surface_focus(void *data, bool focused) {
    WindowAttachment *link = data;
    g_mutex_lock(&link->lock);
    link->focused = focused;
    if (link->bound && !link->closing) zt_attachment_focus(link->attachment, focused);
    g_mutex_unlock(&link->lock);
}

static void surface_resize(void *data, uint16_t columns, uint16_t rows, uint32_t cell_width, uint32_t cell_height) {
    WindowAttachment *link = data;
    g_mutex_lock(&link->lock);
    // Ghostty calls under the same lock as its parser, before committing the resize.
    // A feed released here takes that lock after the resize, not in the middle of it.
    link->grids.confirmed = (SurfaceGrid){{columns, rows}, cell_width, cell_height};
    queue_layout_locked(link);
    g_cond_broadcast(&link->changed);
    g_mutex_unlock(&link->lock);
}

WindowAttachment *window_attachment_new(WindowAttachmentOptions options) {
    WindowAttachment *link = g_new0(WindowAttachment, 1);
    link->options = options;
    link->sink = (external_io_sink_s){
        .userdata = link, .bytes = surface_bytes, .focus = surface_focus, .resize = surface_resize,
    };
    g_mutex_init(&link->lock);
    g_cond_init(&link->changed);
    return link;
}

ghostty_external_io_s window_attachment_external_io(WindowAttachment *link) {
    return external_io_for_sink(&link->sink);
}

void window_attachment_set_surface(WindowAttachment *link, ghostty_surface_t surface) {
    link->surface = surface;
}

void window_attachment_layout(WindowAttachment *link, int width, int height, double scale) {
    link->width = width;
    link->height = height;
    link->scale = scale;
    g_mutex_lock(&link->lock);
    link->layout_dirty = true;
    queue_layout_locked(link);
    g_mutex_unlock(&link->lock);
}

void window_attachment_show(WindowAttachment *link, bool shown) {
    g_mutex_lock(&link->lock);
    if (shown != link->shown) {
        link->shown = shown;
        if (link->bound && !link->closing) zt_attachment_show(link->attachment, shown);
        if (shown && link->scale && !link->delivery) {
            link->layout_dirty = true;
            queue_layout_locked(link);
        }
    }
    g_mutex_unlock(&link->lock);
}

void window_attachment_close(WindowAttachment *link) {
    g_mutex_lock(&link->lock);
    close_locked(link);
    const bool started = link->delivery != NULL;
    g_mutex_unlock(&link->lock);
    if (!started) delivery_finished(link);
}

void window_attachment_free(WindowAttachment *link) {
    if (!link) return;
    g_clear_pointer(&link->delivery, g_main_loop_unref);
    g_cond_clear(&link->changed);
    g_mutex_clear(&link->lock);
    g_free(link);
}
