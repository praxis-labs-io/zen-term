#pragma once

#include <gtk/gtk.h>
#include <ghostty.h>

typedef struct gtk_pointer gtk_pointer_t;

gtk_pointer_t *gtk_pointer_attach(GtkWidget *widget, ghostty_surface_t surface);
void gtk_pointer_set_scroll_multiplier(gtk_pointer_t *pointer, double multiplier);
void gtk_pointer_detach(gtk_pointer_t *pointer);
