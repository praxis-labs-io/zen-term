#pragma once

#include <gtk/gtk.h>
#include <ghostty.h>

typedef struct gtk_keyboard gtk_keyboard_t;

gtk_keyboard_t *gtk_keyboard_attach(GtkWidget *widget, ghostty_surface_t surface);
void gtk_keyboard_detach(gtk_keyboard_t *kb);
ghostty_input_mods_e gtk_keyboard_mods(GdkModifierType state);
