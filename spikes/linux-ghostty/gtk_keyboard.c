#include "gtk_keyboard.h"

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

static bool send_key(GtkEventControllerKey *controller, ghostty_surface_t surface,
                     ghostty_input_action_e action, guint keyval, guint keycode, GdkModifierType state) {
    GdkEvent *event = gtk_event_controller_get_current_event(GTK_EVENT_CONTROLLER(controller));
    if (!event) return false;
    guint unshifted = 0;
    gdk_display_translate_key(gdk_event_get_display(event), keycode, 0, gdk_key_event_get_layout(event),
                              &unshifted, NULL, NULL, NULL);
    return gtk_keyboard_send(surface, action, (gtk_key_s){
        .keycode = keycode,
        .keyval = keyval,
        .unshifted_keyval = unshifted,
        .modifiers = state,
        .consumed_modifiers = gdk_key_event_get_consumed_modifiers(event),
    });
}

static gboolean key_pressed(GtkEventControllerKey *controller, guint keyval, guint keycode,
                            GdkModifierType state, gpointer userdata) {
    return send_key(controller, userdata, GHOSTTY_ACTION_PRESS, keyval, keycode, state);
}

static void key_released(GtkEventControllerKey *controller, guint keyval, guint keycode,
                         GdkModifierType state, gpointer userdata) {
    send_key(controller, userdata, GHOSTTY_ACTION_RELEASE, keyval, keycode, state);
}

static void focus_changed(GtkWidget *widget, GParamSpec *property, gpointer userdata) {
    (void)property;
    ghostty_surface_set_focus(userdata, gtk_widget_has_focus(widget));
}

void gtk_keyboard_attach(GtkWidget *widget, ghostty_surface_t surface) {
    GtkEventController *keyboard = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(keyboard, GTK_PHASE_TARGET);
    g_signal_connect(keyboard, "key-pressed", G_CALLBACK(key_pressed), surface);
    g_signal_connect(keyboard, "key-released", G_CALLBACK(key_released), surface);
    gtk_widget_add_controller(widget, keyboard);
    gtk_widget_set_focusable(widget, TRUE);
    g_signal_connect(widget, "notify::has-focus", G_CALLBACK(focus_changed), surface);
    ghostty_surface_set_focus(surface, gtk_widget_has_focus(widget));
}
