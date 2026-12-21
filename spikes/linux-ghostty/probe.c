#include <gtk/gtk.h>
#include <ghostty.h>

#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>

static bool uses_built_ghostty(void) {
    Dl_info image;
    struct stat expected, loaded;
    return dladdr((const void *)ghostty_surface_external_output, &image) != 0
        && stat(GHOSTTY_LIBRARY_PATH, &expected) == 0
        && stat(image.dli_fname, &loaded) == 0
        && expected.st_dev == loaded.st_dev && expected.st_ino == loaded.st_ino;
}

int main(int argc, char **argv) {
    if (!uses_built_ghostty()) {
        fprintf(stderr, "Ghostty external IO export did not load from %s\n", GHOSTTY_LIBRARY_PATH);
        return EXIT_FAILURE;
    }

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

    if (config.external_io != NULL || info.version_len == 0) {
        fputs("unexpected libghostty API defaults\n", stderr);
        return EXIT_FAILURE;
    }

    printf("GTK %u.%u.%u; Ghostty %.*s; external IO ABI linked (no surface)\n",
           gtk_get_major_version(), gtk_get_minor_version(), gtk_get_micro_version(),
           (int)info.version_len, info.version);
    return EXIT_SUCCESS;
}
