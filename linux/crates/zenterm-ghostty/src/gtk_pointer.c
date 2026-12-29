#include "gtk_pointer.h"

#include "gtk_keyboard.h"

enum { SCROLL_PRECISION = 1 };

extern double zt_scroll_factor(double scale, bool precision, double multiplier);

struct gtk_pointer {
    GtkWidget *widget;
    ghostty_surface_t surface;
    GtkGesture *click;
    GtkEventController *motion;
    GtkEventController *scroll;
    gboolean gesture;
    double multiplier;
};

static ghostty_input_mouse_button_e button_of(guint button) {
    switch (button) {
        case 1: return GHOSTTY_MOUSE_LEFT;
        case 2: return GHOSTTY_MOUSE_MIDDLE;
        case 3: return GHOSTTY_MOUSE_RIGHT;
        case 4: return GHOSTTY_MOUSE_FOUR;
        case 5: return GHOSTTY_MOUSE_FIVE;
        case 6: return GHOSTTY_MOUSE_SIX;
        case 7: return GHOSTTY_MOUSE_SEVEN;
        case 8: return GHOSTTY_MOUSE_EIGHT;
        case 9: return GHOSTTY_MOUSE_NINE;
        case 10: return GHOSTTY_MOUSE_TEN;
        case 11: return GHOSTTY_MOUSE_ELEVEN;
        default: return GHOSTTY_MOUSE_UNKNOWN;
    }
}

static ghostty_input_mods_e mods_of(GtkEventController *controller) {
    return gtk_keyboard_mods(gtk_event_controller_get_current_event_state(controller));
}

static void click(gtk_pointer_t *pointer, ghostty_input_mouse_state_e state, double x, double y) {
    GtkEventController *controller = GTK_EVENT_CONTROLLER(pointer->click);
    const guint button = gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(pointer->click));
    const ghostty_input_mods_e mods = mods_of(controller);
    ghostty_surface_mouse_pos(pointer->surface, x, y, mods);
    ghostty_surface_mouse_button(pointer->surface, state, button_of(button), mods);
}

static void pressed(gtk_pointer_t *pointer, int presses, double x, double y) {
    (void)presses;
    if (!gtk_widget_has_focus(pointer->widget)) gtk_widget_grab_focus(pointer->widget);
    click(pointer, GHOSTTY_MOUSE_PRESS, x, y);
}

static void released(gtk_pointer_t *pointer, int presses, double x, double y) {
    (void)presses;
    click(pointer, GHOSTTY_MOUSE_RELEASE, x, y);
}

static void moved(gtk_pointer_t *pointer, double x, double y) {
    ghostty_surface_mouse_pos(pointer->surface, x, y, mods_of(pointer->motion));
}

static void left(gtk_pointer_t *pointer) {
    ghostty_surface_mouse_pos(pointer->surface, -1, -1, mods_of(pointer->motion));
}

static double surface_scale(GtkWidget *widget) {
    GtkNative *native = gtk_widget_get_native(widget);
    GdkSurface *surface = native ? gtk_native_get_surface(native) : NULL;
    const double scale = surface ? gdk_surface_get_scale(surface) : 0;
    return scale > 0 ? scale : gtk_widget_get_scale_factor(widget);
}

static void scroll_began(gtk_pointer_t *pointer) {
    pointer->gesture = TRUE;
}

static void scroll_ended(gtk_pointer_t *pointer) {
    pointer->gesture = FALSE;
}

static gboolean scrolled(gtk_pointer_t *pointer, double dx, double dy) {
    const GdkScrollUnit unit = gtk_event_controller_scroll_get_unit(GTK_EVENT_CONTROLLER_SCROLL(pointer->scroll));
    const bool precision = pointer->gesture || unit == GDK_SCROLL_UNIT_SURFACE;
    const double factor = zt_scroll_factor(surface_scale(pointer->widget), precision, pointer->multiplier);
    const ghostty_input_scroll_mods_t mods = precision ? SCROLL_PRECISION : 0;
    ghostty_surface_mouse_scroll(pointer->surface, -dx * factor, -dy * factor, mods);
    return TRUE;
}

void gtk_pointer_set_scroll_multiplier(gtk_pointer_t *pointer, double multiplier) {
    pointer->multiplier = multiplier;
}

gtk_pointer_t *gtk_pointer_attach(GtkWidget *widget, ghostty_surface_t surface) {
    gtk_pointer_t *pointer = g_new0(gtk_pointer_t, 1);
    pointer->widget = widget;
    pointer->surface = surface;
    pointer->multiplier = 1;
    pointer->click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(pointer->click), 0);
    g_signal_connect_swapped(pointer->click, "pressed", G_CALLBACK(pressed), pointer);
    g_signal_connect_swapped(pointer->click, "released", G_CALLBACK(released), pointer);
    gtk_widget_add_controller(widget, GTK_EVENT_CONTROLLER(pointer->click));
    pointer->motion = gtk_event_controller_motion_new();
    g_signal_connect_swapped(pointer->motion, "motion", G_CALLBACK(moved), pointer);
    g_signal_connect_swapped(pointer->motion, "leave", G_CALLBACK(left), pointer);
    gtk_widget_add_controller(widget, pointer->motion);
    pointer->scroll = gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES);
    g_signal_connect_swapped(pointer->scroll, "scroll", G_CALLBACK(scrolled), pointer);
    g_signal_connect_swapped(pointer->scroll, "scroll-begin", G_CALLBACK(scroll_began), pointer);
    g_signal_connect_swapped(pointer->scroll, "scroll-end", G_CALLBACK(scroll_ended), pointer);
    gtk_widget_add_controller(widget, pointer->scroll);
    gtk_widget_set_cursor_from_name(widget, "text");
    return pointer;
}

void gtk_pointer_detach(gtk_pointer_t *pointer) {
    GtkEventController *controllers[] = {GTK_EVENT_CONTROLLER(pointer->click), pointer->motion, pointer->scroll};
    for (size_t i = 0; i < G_N_ELEMENTS(controllers); ++i) {
        g_signal_handlers_disconnect_by_data(controllers[i], pointer);
        gtk_widget_remove_controller(pointer->widget, controllers[i]);
    }
    g_free(pointer);
}
