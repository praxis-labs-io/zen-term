#include <gtk/gtk.h>
#include <ghostty.h>

#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    GtkApplication *gtk = gtk_application_new(NULL, G_APPLICATION_NON_UNIQUE);
    if (!gtk) {
        fputs("gtk_application_new failed\n", stderr);
        return EXIT_FAILURE;
    }
    g_object_unref(gtk);

    if (ghostty_init((uintptr_t)argc, argv) != 0) {
        fputs("ghostty_init failed\n", stderr);
        return EXIT_FAILURE;
    }

    ghostty_info_s info = ghostty_info();
    ghostty_surface_config_s config = ghostty_surface_config_new();

    // Require a relocation to the patched export even though there is no surface to call it on.
    void (*volatile external_output)(ghostty_surface_t, const uint8_t *, size_t) =
        ghostty_surface_external_output;
    if (!external_output || config.external_io != NULL || info.version_len == 0) {
        fputs("unexpected libghostty API defaults\n", stderr);
        return EXIT_FAILURE;
    }

    printf("GTK %u.%u.%u; Ghostty %.*s; external IO ABI linked (no surface)\n",
           gtk_get_major_version(), gtk_get_minor_version(), gtk_get_micro_version(),
           (int)info.version_len, info.version);
    return EXIT_SUCCESS;
}
