#include "gtk_keyboard.h"

#include <string.h>

static ghostty_input_mods_e ghostty_modifiers(GdkModifierType state) {
    ghostty_input_mods_e mods = GHOSTTY_MODS_NONE;
    if (state & GDK_SHIFT_MASK) mods |= GHOSTTY_MODS_SHIFT;
    if (state & GDK_CONTROL_MASK) mods |= GHOSTTY_MODS_CTRL;
    if (state & GDK_ALT_MASK) mods |= GHOSTTY_MODS_ALT;
    if (state & GDK_SUPER_MASK) mods |= GHOSTTY_MODS_SUPER;
    if (state & GDK_LOCK_MASK) mods |= GHOSTTY_MODS_CAPS;
    return mods;
}

bool gtk_keyboard_send(ghostty_surface_t surface, ghostty_input_action_e action, gtk_key_s key) {
    char text[7] = {0};
    const gunichar codepoint = gdk_keyval_to_unicode(key.keyval);
    if (action != GHOSTTY_ACTION_RELEASE && g_unichar_validate(codepoint) && !g_unichar_iscntrl(codepoint)) {
        g_unichar_to_utf8(codepoint, text);
    }
    const ghostty_input_key_s event = {
        .action = action,
        // On Linux the embedded API expects the native XKB keycode, not a Ghostty key enum.
        .keycode = key.keycode,
        .mods = ghostty_modifiers(key.modifiers),
        .consumed_mods = ghostty_modifiers(key.consumed_modifiers),
        .text = text[0] ? text : NULL,
        .unshifted_codepoint = gdk_keyval_to_unicode(key.unshifted_keyval),
    };
    return ghostty_surface_key(surface, event);
}

typedef enum {
    IM_OUTSIDE_KEY = 0,
    IM_IN_KEY_IDLE = 1,
    IM_IN_KEY_COMPOSING = 2,
} im_key_state_e;

typedef struct {
    GtkWidget *widget;
    ghostty_surface_t surface;
    GtkIMContext *im_context;
    im_key_state_e in_keyevent;
    bool composing;
    char im_buf[128];
    size_t im_len;
} gtk_keyboard_state_s;

static void update_ime_cursor(gtk_keyboard_state_s *kb) {
    double x = 0, y = 0, w = 0, h = 0;
    ghostty_surface_ime_point(kb->surface, &x, &y, &w, &h);
    const GdkRectangle area = { (int)x, (int)y, MAX((int)w, 1), MAX((int)h, 1) };
    gtk_im_context_set_cursor_location(kb->im_context, &area);
}

static void im_commit(GtkIMContext *context, const char *text, gpointer userdata) {
    (void)context;
    gtk_keyboard_state_s *kb = userdata;
    if (g_getenv("GHOSTTY_LOG_KEYS")) {
        printf("im-commit: text='%s' in_key=%d composing=%d\n", text ? text : "", kb->in_keyevent, kb->composing);
    }
    if (!text || !text[0]) return;
    const size_t len = strlen(text);
    // If we are inside key-pressed and were not composing, associate text with the key event.
    if (kb->in_keyevent == IM_IN_KEY_IDLE && !kb->composing && len < sizeof(kb->im_buf)) {
        memcpy(kb->im_buf, text, len);
        kb->im_buf[len] = '\0';
        kb->im_len = len;
        return;
    }
    // Dead-key completion or async IME commit sends text directly and clears preedit.
    if (kb->composing) {
        ghostty_surface_preedit(kb->surface, NULL, 0);
        kb->composing = false;
    }
    ghostty_surface_text(kb->surface, text, len);
    update_ime_cursor(kb);
}

static void im_preedit_start(GtkIMContext *context, gpointer userdata) {
    (void)context;
    gtk_keyboard_state_s *kb = userdata;
    kb->composing = true;
    update_ime_cursor(kb);
}

static void im_preedit_changed(GtkIMContext *context, gpointer userdata) {
    gtk_keyboard_state_s *kb = userdata;
    char *str = NULL;
    PangoAttrList *attrs = NULL;
    int cursor_pos = 0;
    gtk_im_context_get_preedit_string(context, &str, &attrs, &cursor_pos);
    if (attrs) pango_attr_list_unref(attrs);
    const size_t len = str ? strlen(str) : 0;
    if (g_getenv("GHOSTTY_LOG_KEYS")) {
        printf("im-preedit: text='%s' len=%zu\n", str ? str : "", len);
    }
    kb->composing = len > 0;
    ghostty_surface_preedit(kb->surface, len ? str : NULL, len);
    update_ime_cursor(kb);
    g_free(str);
}

static void im_preedit_end(GtkIMContext *context, gpointer userdata) {
    (void)context;
    gtk_keyboard_state_s *kb = userdata;
    kb->composing = false;
    ghostty_surface_preedit(kb->surface, NULL, 0);
}

static void focus_enter(GtkEventControllerFocus *controller, gpointer userdata) {
    (void)controller;
    gtk_keyboard_state_s *kb = userdata;
    if (g_getenv("GHOSTTY_LOG_KEYS")) {
        printf("im-focus-in: context=%s\n",
               gtk_im_multicontext_get_context_id(GTK_IM_MULTICONTEXT(kb->im_context)));
    }
    gtk_im_context_focus_in(kb->im_context);
    update_ime_cursor(kb);
}

static void focus_leave(GtkEventControllerFocus *controller, gpointer userdata) {
    (void)controller;
    gtk_keyboard_state_s *kb = userdata;
    gtk_im_context_focus_out(kb->im_context);
}

static void widget_realized(GtkWidget *widget, gpointer userdata) {
    gtk_keyboard_state_s *kb = userdata;
    gtk_im_context_set_client_widget(kb->im_context, widget);
}

static void widget_unrealized(GtkWidget *widget, gpointer userdata) {
    (void)widget;
    gtk_keyboard_state_s *kb = userdata;
    gtk_im_context_set_client_widget(kb->im_context, NULL);
}

static guint remap_functional_keycode(guint keyval, guint keycode) {
    switch (keyval) {
        case GDK_KEY_Escape: return 9;
        case GDK_KEY_BackSpace: return 22;
        case GDK_KEY_Tab:
        case GDK_KEY_ISO_Left_Tab: return 23;
        case GDK_KEY_Return: return 36;
        case GDK_KEY_Home: return 110;
        case GDK_KEY_Up: return 111;
        case GDK_KEY_Page_Up: return 112;
        case GDK_KEY_Left: return 113;
        case GDK_KEY_Right: return 114;
        case GDK_KEY_End: return 115;
        case GDK_KEY_Down: return 116;
        case GDK_KEY_Page_Down: return 117;
        case GDK_KEY_Insert: return 118;
        case GDK_KEY_Delete: return 119;
        default: return keycode;
    }
}

static gboolean key_event(GtkEventControllerKey *controller, gtk_keyboard_state_s *kb,
                          ghostty_input_action_e action, guint keyval, guint keycode, GdkModifierType state) {
    GdkEvent *event = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(controller));
    if (!event) return FALSE;

    const bool debug_keys = g_getenv("GHOSTTY_LOG_KEYS") != NULL;
    if (debug_keys && action == GHOSTTY_ACTION_PRESS) {
        printf("key-press-raw: keyval=0x%x (%s) keycode=%u state=0x%x\n",
               keyval, gdk_keyval_name(keyval) ? gdk_keyval_name(keyval) : "?", keycode, state);
    }
    kb->im_len = 0;
    kb->in_keyevent = kb->composing ? IM_IN_KEY_COMPOSING : IM_IN_KEY_IDLE;
    if (action == GHOSTTY_ACTION_PRESS) {
        update_ime_cursor(kb);
        const gboolean im_handled = gtk_im_context_filter_keypress(kb->im_context, event);
        if (debug_keys) {
            printf("key-press: keyval=0x%x keycode=%u state=0x%x im_handled=%d composing=%d im_len=%zu\n",
                   keyval, keycode, state, im_handled, kb->composing, kb->im_len);
            fflush(stdout);
        }
        if (im_handled) {
            const bool consumed = kb->composing || kb->in_keyevent == IM_IN_KEY_COMPOSING || kb->im_len == 0;
            if (consumed) {
                kb->in_keyevent = IM_OUTSIDE_KEY;
                kb->im_len = 0;
                return TRUE;
            }
        }
    } else {
        if (gtk_im_context_filter_keypress(kb->im_context, event)) {
            kb->in_keyevent = IM_OUTSIDE_KEY;
            kb->im_len = 0;
            return TRUE;
        }
    }
    kb->in_keyevent = IM_OUTSIDE_KEY;

    guint unshifted = 0;
    gdk_display_translate_key(gdk_event_get_display(event), keycode, 0, gdk_key_event_get_layout(event),
                              &unshifted, NULL, NULL, NULL);

    char fallback_text[7] = {0};
    const char *text_ptr = NULL;
    if (action != GHOSTTY_ACTION_RELEASE) {
        if (kb->im_len > 0) {
            text_ptr = kb->im_buf;
        } else {
            const gunichar cp = gdk_keyval_to_unicode(keyval);
            if (g_unichar_validate(cp) && !g_unichar_iscntrl(cp)) {
                g_unichar_to_utf8(cp, fallback_text);
                text_ptr = fallback_text;
            }
        }
    }

    const ghostty_input_key_s ghostty_event = {
        .action = action,
        .keycode = remap_functional_keycode(keyval, keycode),
        .mods = ghostty_modifiers(state),
        .consumed_mods = ghostty_modifiers(gdk_key_event_get_consumed_modifiers(event)),
        .text = text_ptr,
        .unshifted_codepoint = gdk_keyval_to_unicode(unshifted),
        .composing = kb->composing,
    };
    kb->im_len = 0;
    return ghostty_surface_key(kb->surface, ghostty_event) ? TRUE : FALSE;
}

static gboolean key_pressed(GtkEventControllerKey *controller, guint keyval, guint keycode,
                            GdkModifierType state, gpointer userdata) {
    return key_event(controller, userdata, GHOSTTY_ACTION_PRESS, keyval, keycode, state);
}

static void key_released(GtkEventControllerKey *controller, guint keyval, guint keycode,
                         GdkModifierType state, gpointer userdata) {
    key_event(controller, userdata, GHOSTTY_ACTION_RELEASE, keyval, keycode, state);
}

static void free_keyboard_state(gpointer data) {
    gtk_keyboard_state_s *kb = data;
    if (kb->im_context) {
        gtk_im_context_set_client_widget(kb->im_context, NULL);
        g_object_unref(kb->im_context);
    }
    g_free(kb);
}

static void widget_mapped(GtkWidget *widget, gpointer userdata) {
    gtk_keyboard_state_s *kb = userdata;
    if (g_getenv("GHOSTTY_LOG_KEYS")) {
        printf("widget-mapped: has_focus=%d context=%s\n",
               gtk_widget_has_focus(widget),
               gtk_im_multicontext_get_context_id(GTK_IM_MULTICONTEXT(kb->im_context)));
    }
    gtk_im_context_focus_in(kb->im_context);
    update_ime_cursor(kb);
}

void gtk_keyboard_attach(GtkWidget *widget, ghostty_surface_t surface) {
    gtk_keyboard_state_s *kb = g_new0(gtk_keyboard_state_s, 1);
    kb->widget = widget;
    kb->surface = surface;
    kb->im_context = gtk_im_multicontext_new();
    g_object_set(kb->im_context, "input-purpose", GTK_INPUT_PURPOSE_TERMINAL, NULL);
    g_signal_connect(kb->im_context, "commit", G_CALLBACK(im_commit), kb);
    g_signal_connect(kb->im_context, "preedit-start", G_CALLBACK(im_preedit_start), kb);
    g_signal_connect(kb->im_context, "preedit-changed", G_CALLBACK(im_preedit_changed), kb);
    g_signal_connect(kb->im_context, "preedit-end", G_CALLBACK(im_preedit_end), kb);
    g_signal_connect(widget, "realize", G_CALLBACK(widget_realized), kb);
    g_signal_connect(widget, "unrealize", G_CALLBACK(widget_unrealized), kb);
    g_signal_connect(widget, "map", G_CALLBACK(widget_mapped), kb);

    GtkEventController *keyboard = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keyboard, GTK_PHASE_TARGET);
    g_signal_connect(keyboard, "key-pressed", G_CALLBACK(key_pressed), kb);
    g_signal_connect(keyboard, "key-released", G_CALLBACK(key_released), kb);
    gtk_widget_add_controller(widget, keyboard);

    GtkEventController *focus = gtk_event_controller_focus_new();
    g_signal_connect(focus, "enter", G_CALLBACK(focus_enter), kb);
    g_signal_connect(focus, "leave", G_CALLBACK(focus_leave), kb);
    gtk_widget_add_controller(widget, focus);

    g_object_set_data_full(G_OBJECT(widget), "ghostty-keyboard-state", kb, free_keyboard_state);
    gtk_widget_set_focusable(widget, TRUE);
}
