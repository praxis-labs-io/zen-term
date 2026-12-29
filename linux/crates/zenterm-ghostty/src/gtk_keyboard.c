#include "gtk_keyboard.h"

#include <math.h>

struct gtk_keyboard {
    GtkWidget *widget;
    ghostty_surface_t surface;
    GtkEventController *keys;
    GtkIMContext *im;
    bool composing;
    bool collect_commit;
    char *commit;
};

ghostty_input_mods_e gtk_keyboard_mods(GdkModifierType state) {
    ghostty_input_mods_e mods = GHOSTTY_MODS_NONE;
    if (state & GDK_SHIFT_MASK) mods |= GHOSTTY_MODS_SHIFT;
    if (state & GDK_CONTROL_MASK) mods |= GHOSTTY_MODS_CTRL;
    if (state & GDK_ALT_MASK) mods |= GHOSTTY_MODS_ALT;
    if (state & GDK_SUPER_MASK) mods |= GHOSTTY_MODS_SUPER;
    if (state & GDK_LOCK_MASK) mods |= GHOSTTY_MODS_CAPS;
    return mods;
}

static void update_cursor(gtk_keyboard_t *kb) {
    double x = 0, y = 0, w = 0, h = 0;
    ghostty_surface_ime_point(kb->surface, &x, &y, &w, &h);
    const int top = (int)floor(y - h);
    const GdkRectangle area = { (int)floor(x), top, 1, MAX((int)ceil(y) - top, 1) };
    gtk_im_context_set_cursor_location(kb->im, &area);
}

static void commit(gtk_keyboard_t *kb, const char *text) {
    if (!text || !*text) return;
    if (kb->collect_commit && !kb->composing) {
        g_free(kb->commit);
        kb->commit = g_strdup(text);
        return;
    }
    if (kb->composing) {
        ghostty_surface_preedit(kb->surface, NULL, 0);
        kb->composing = false;
    }
    const ghostty_input_key_s input = {
        .action = GHOSTTY_ACTION_PRESS,
        .keycode = UINT32_MAX,
        .text = text,
    };
    ghostty_surface_key(kb->surface, input);
    update_cursor(kb);
}

static void preedit_start(gtk_keyboard_t *kb) {
    kb->composing = true;
    kb->collect_commit = false;
    update_cursor(kb);
}

static void preedit_changed(gtk_keyboard_t *kb) {
    g_autofree char *text = NULL;
    gtk_im_context_get_preedit_string(kb->im, &text, NULL, NULL);
    const size_t len = text ? strlen(text) : 0;
    kb->composing = len > 0;
    ghostty_surface_preedit(kb->surface, len ? text : NULL, len);
    update_cursor(kb);
}

static void preedit_end(gtk_keyboard_t *kb) {
    kb->composing = false;
    ghostty_surface_preedit(kb->surface, NULL, 0);
}

static void focus_changed(gtk_keyboard_t *kb) {
    const bool focused = gtk_widget_has_focus(kb->widget);
    ghostty_surface_set_focus(kb->surface, focused);
    if (focused) {
        gtk_im_context_focus_in(kb->im);
        update_cursor(kb);
    } else {
        gtk_im_context_focus_out(kb->im);
    }
}

static guint functional_keycode(guint keyval, guint keycode) {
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

static gboolean key_event(gtk_keyboard_t *kb, ghostty_input_action_e action,
                          guint keyval, guint keycode, GdkModifierType state) {
    GdkEvent *event = gtk_event_controller_get_current_event(kb->keys);
    if (!event) return FALSE;
    const bool press = action == GHOSTTY_ACTION_PRESS;
    if (press) update_cursor(kb);
    g_clear_pointer(&kb->commit, g_free);
    kb->collect_commit = press && !kb->composing;
    const gboolean handled = gtk_im_context_filter_keypress(kb->im, event);
    kb->collect_commit = false;
    if (handled && (!kb->commit || kb->composing)) return TRUE;

    guint unshifted = 0;
    gdk_display_translate_key(gdk_event_get_display(event), keycode, 0, gdk_key_event_get_layout(event),
                              &unshifted, NULL, NULL, NULL);
    char fallback[7] = {0};
    const gunichar cp = gdk_keyval_to_unicode(keyval);
    if (press && !kb->commit && g_unichar_validate(cp) && !g_unichar_iscntrl(cp)) {
        g_unichar_to_utf8(cp, fallback);
    }
    const ghostty_input_key_s input = {
        .action = action,
        .keycode = functional_keycode(keyval, keycode),
        .mods = gtk_keyboard_mods(state),
        .consumed_mods = gtk_keyboard_mods(gdk_key_event_get_consumed_modifiers(event)),
        .text = kb->commit ? kb->commit : (fallback[0] ? fallback : NULL),
        .unshifted_codepoint = gdk_keyval_to_unicode(unshifted),
        .composing = kb->composing,
    };
    return ghostty_surface_key(kb->surface, input);
}

static gboolean pressed(gtk_keyboard_t *kb, guint keyval, guint code, GdkModifierType state) {
    return key_event(kb, GHOSTTY_ACTION_PRESS, keyval, code, state);
}

static void released(gtk_keyboard_t *kb, guint keyval, guint code, GdkModifierType state) {
    key_event(kb, GHOSTTY_ACTION_RELEASE, keyval, code, state);
}

gtk_keyboard_t *gtk_keyboard_attach(GtkWidget *widget, ghostty_surface_t surface) {
    gtk_keyboard_t *kb = g_new0(gtk_keyboard_t, 1);
    kb->widget = widget;
    kb->surface = surface;
    kb->im = gtk_im_multicontext_new();
    g_object_set(kb->im, "input-purpose", GTK_INPUT_PURPOSE_TERMINAL, NULL);
    gtk_im_context_set_client_widget(kb->im, widget);
    g_signal_connect_swapped(kb->im, "commit", G_CALLBACK(commit), kb);
    g_signal_connect_swapped(kb->im, "preedit-start", G_CALLBACK(preedit_start), kb);
    g_signal_connect_swapped(kb->im, "preedit-changed", G_CALLBACK(preedit_changed), kb);
    g_signal_connect_swapped(kb->im, "preedit-end", G_CALLBACK(preedit_end), kb);
    kb->keys = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(kb->keys, GTK_PHASE_TARGET);
    g_signal_connect_swapped(kb->keys, "key-pressed", G_CALLBACK(pressed), kb);
    g_signal_connect_swapped(kb->keys, "key-released", G_CALLBACK(released), kb);
    gtk_widget_add_controller(widget, kb->keys);
    gtk_widget_set_focusable(widget, TRUE);
    g_signal_connect_swapped(widget, "notify::has-focus", G_CALLBACK(focus_changed), kb);
    focus_changed(kb);
    return kb;
}

void gtk_keyboard_detach(gtk_keyboard_t *kb) {
    g_signal_handlers_disconnect_by_data(kb->widget, kb);
    g_signal_handlers_disconnect_by_data(kb->keys, kb);
    gtk_widget_remove_controller(kb->widget, kb->keys);
    g_signal_handlers_disconnect_by_data(kb->im, kb);
    gtk_im_context_set_client_widget(kb->im, NULL);
    g_object_unref(kb->im);
    g_free(kb->commit);
    g_free(kb);
}
