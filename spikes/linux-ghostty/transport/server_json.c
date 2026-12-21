#include "server_json.h"

#include "frame.h"
#include <json-glib/json-glib.h>
#include <string.h>

#define ZT_SERVER_GENERATION 1

enum { ZT_HELLO_ID = 0, ZT_ATTACH_ID = 1 };

static JsonNode *member(JsonObject *object, const char *key) {
    return object ? json_object_get_member(object, key) : NULL;
}

static JsonObject *object(JsonNode *node) {
    return node && JSON_NODE_HOLDS_OBJECT(node) ? json_node_get_object(node) : NULL;
}

static bool type_is(JsonNode *node, GType type) {
    return node && JSON_NODE_HOLDS_VALUE(node) && json_node_get_value_type(node) == type;
}

static const char *string(JsonNode *node) {
    return type_is(node, G_TYPE_STRING) ? json_node_get_string(node) : NULL;
}

static bool integer(JsonNode *node, int64_t low, int64_t high, int64_t *value) {
    if (!type_is(node, G_TYPE_INT64)) return false;
    *value = json_node_get_int(node);
    return *value >= low && *value <= high;
}

static bool is_true(JsonNode *node) {
    return type_is(node, G_TYPE_BOOLEAN) && json_node_get_boolean(node);
}

static bool color_valid(const char *color) {
    if (!color) return true;
    if (strnlen(color, 8) != 7 || color[0] != '#') return false;
    for (int i = 1; i < 7; i++) if (!g_ascii_isxdigit(color[i])) return false;
    return true;
}

static JsonObject *display_object(const ZtViewerDisplay *display) {
    if (!display || !color_valid(display->background) || !color_valid(display->foreground) ||
        !color_valid(display->cursor) || !!display->cell_width != !!display->cell_height ||
        display->palette_length > 256 || (display->palette_length && !display->palette)) return NULL;
    for (size_t i = 0; i < display->palette_length; i++) {
        if (!display->palette[i] || !color_valid(display->palette[i])) return NULL;
    }
    JsonObject *facts = json_object_new();
    if (display->background) json_object_set_string_member(facts, "bg", display->background);
    if (display->foreground) json_object_set_string_member(facts, "fg", display->foreground);
    if (display->cursor) json_object_set_string_member(facts, "cursor", display->cursor);
    if (display->cell_width) {
        JsonArray *cell = json_array_new();
        json_array_add_int_element(cell, display->cell_width);
        json_array_add_int_element(cell, display->cell_height);
        json_object_set_array_member(facts, "cell", cell);
    }
    if (display->palette) {
        JsonArray *palette = json_array_new();
        for (size_t i = 0; i < display->palette_length; i++) json_array_add_string_element(palette, display->palette[i]);
        json_object_set_array_member(facts, "palette", palette);
    }
    return facts;
}

static char *encode_object(JsonObject *owned) {
    g_autoptr(JsonNode) root = json_node_new(JSON_NODE_OBJECT);
    json_node_take_object(root, owned);
    return json_to_string(root, false);
}

char *zt_server_display(const ZtViewerDisplay *display) {
    JsonObject *facts = display_object(display);
    return facts ? encode_object(facts) : NULL;
}

GBytes *zt_server_hello(void) {
    static const char hello[] =
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"hello\",\"params\":{\"framed\":true,\"generation\":"
        G_STRINGIFY(ZT_SERVER_GENERATION) ",\"quiet_loss\":true}}\n";
    return g_bytes_new_static(hello, sizeof(hello) - 1);
}

GBytes *zt_server_attach(const ZtAttachmentOptions *options) {
    JsonObject *facts = display_object(options->display);
    if (options->display && !facts) return NULL;
    JsonObject *params = json_object_new();
    json_object_set_string_member(params, "terminal", options->address);
    json_object_set_int_member(params, "cols", options->columns);
    json_object_set_int_member(params, "rows", options->rows);
    json_object_set_int_member(params, "history", 0);
    json_object_set_boolean_member(params, "shown", options->shown);
    json_object_set_boolean_member(params, "resize_notifications", true);
    json_object_set_boolean_member(params, "size_owner", true);
    if (facts) json_object_set_object_member(params, "display", facts);
    JsonObject *request = json_object_new();
    json_object_set_string_member(request, "jsonrpc", "2.0");
    json_object_set_int_member(request, "id", ZT_ATTACH_ID);
    json_object_set_string_member(request, "method", "terminal.attach");
    json_object_set_object_member(request, "params", params);
    g_autofree char *json = encode_object(request);
    return zt_wire_encode(0, ZT_WIRE_DATA, json, strlen(json));
}

static JsonObject *parse_object(JsonParser *parser, const void *bytes, size_t length) {
    if (!length || memchr(bytes, '\0', length) || !json_parser_load_from_data(parser, bytes, (gssize)length, NULL)) {
        return NULL;
    }
    return object(json_parser_get_root(parser));
}

static void refused(JsonObject *error, bool hello, ZtAttachmentEvent *stop) {
    JsonObject *data = object(member(error, "data"));
    const char *reason = string(member(data, "kind"));
    stop->stop.kind = hello && g_strcmp0(reason, "unsupported_generation") == 0
        ? ZT_STOP_UNSUPPORTED_GENERATION : ZT_STOP_REFUSED;
    stop->stop.reason = g_strdup(reason ? reason : "unknown");
    stop->stop.message = g_strdup(string(member(error, "message")));
    stop->stop.removed = is_true(member(data, "removed"));
}

bool zt_server_reply(const void *bytes, size_t length, bool hello, uint32_t *channel,
                     ZtAttachmentEvent *stop) {
    const char *method = hello ? "hello" : "terminal.attach";
    g_autoptr(JsonParser) parser = json_parser_new();
    JsonObject *reply = parse_object(parser, bytes, length);
    int64_t id, expected = hello ? ZT_HELLO_ID : ZT_ATTACH_ID;
    if (g_strcmp0(string(member(reply, "jsonrpc")), "2.0") != 0 ||
        !integer(member(reply, "id"), expected, expected, &id)) goto malformed;
    JsonObject *error = object(member(reply, "error"));
    if (error) {
        refused(error, hello, stop);
        return false;
    }
    JsonObject *result = object(member(reply, "result"));
    if (!result) goto malformed;
    int64_t value;
    if (hello) {
        if (!integer(member(result, "generation"), 0, UINT32_MAX, &value) || value != ZT_SERVER_GENERATION) {
            stop->stop.kind = ZT_STOP_UNSUPPORTED_GENERATION;
            stop->stop.reason = g_strdup("unsupported_generation");
            stop->stop.message = g_strdup("The server did not negotiate generation " G_STRINGIFY(ZT_SERVER_GENERATION));
            return false;
        }
        if (!is_true(member(result, "framed"))) goto malformed;
    } else {
        if (!integer(member(result, "channel"), 1, UINT32_MAX, &value)) goto malformed;
        *channel = (uint32_t)value;
    }
    return true;

malformed:
    stop->stop.kind = ZT_STOP_PROTOCOL_ERROR;
    stop->stop.message = g_strdup_printf("Invalid %s reply", method);
    return false;
}

bool zt_server_owner(const void *bytes, size_t length, ZtAttachmentEvent *event) {
    g_autoptr(JsonParser) parser = json_parser_new();
    JsonObject *owner = parse_object(parser, bytes, length);
    if (!owner) return false;
    JsonNode *machine = member(owner, "machine");
    const char *name = string(machine);
    if (name) {
        event->owner.kind = ZT_OWNER_MACHINE;
        event->owner.machine = g_strdup(name);
    } else if (machine && JSON_NODE_HOLDS_NULL(machine)) {
        event->owner.kind = ZT_OWNER_UNKNOWN_MACHINE;
    } else {
        event->owner.kind = is_true(member(owner, "nobody")) ? ZT_OWNER_NOBODY : ZT_OWNER_THIS_VIEWER;
    }
    return true;
}

void zt_server_ending(const void *bytes, size_t length, ZtAttachmentEvent *stop) {
    g_autoptr(JsonParser) parser = json_parser_new();
    JsonObject *end = parse_object(parser, bytes, length);
    const char *reason = string(member(end, "reason"));
    stop->stop.kind = ZT_STOP_ENDED;
    stop->stop.reason = g_strdup(reason ? reason : "closed");
    int64_t value;
    if (reason && integer(member(end, "exit_code"), INT32_MIN, INT32_MAX, &value)) {
        stop->stop.has_exit_code = true;
        stop->stop.exit_code = (int32_t)value;
    }
    if (reason && integer(member(end, "signal"), INT32_MIN, INT32_MAX, &value)) {
        stop->stop.has_signal = true;
        stop->stop.signal = (int32_t)value;
    }
}
