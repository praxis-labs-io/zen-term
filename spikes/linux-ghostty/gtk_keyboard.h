#ifndef LINUX_GHOSTTY_GTK_KEYBOARD_H
#define LINUX_GHOSTTY_GTK_KEYBOARD_H

#include <gtk/gtk.h>
#include <ghostty.h>

typedef struct {
    guint keycode;
    guint keyval;
    guint unshifted_keyval;
    GdkModifierType modifiers;
    GdkModifierType consumed_modifiers;
} gtk_key_s;

bool gtk_keyboard_send(ghostty_surface_t surface, ghostty_input_action_e action, gtk_key_s key);
// The widget and its controllers must be torn down before freeing the surface.
void gtk_keyboard_attach(GtkWidget *widget, ghostty_surface_t surface);

#endif
