/* GTK 3 status icon and close-to-tray integration.
 *
 * All callbacks run on the GTK main thread. The stack context outlives
 * every signal handler and the native objects are released before returning
 * to V. A window is never hidden without an embedded tray icon.
 */
#ifndef VULPI_TRAY_LINUX_H
#define VULPI_TRAY_LINUX_H

#include <gtk/gtk.h>
#include "tray_sni_linux.h"

typedef struct {
    GtkWidget *window;
    GtkStatusIcon *icon;
    GtkWidget *menu;
    gboolean destroyed;
} VulpiLinuxTray;

static void vulpi_tray_restore(VulpiLinuxTray *tray)
{
    if (!tray->destroyed) {
        gtk_widget_show_all(tray->window);
        gtk_window_present(GTK_WINDOW(tray->window));
    }
}

static void vulpi_tray_activate(GtkStatusIcon *icon, gpointer data)
{
    (void)icon;
    vulpi_tray_restore(data);
}

static void vulpi_tray_show(GtkMenuItem *item, gpointer data)
{
    (void)item;
    vulpi_tray_restore(data);
}

static void vulpi_tray_quit(GtkMenuItem *item, gpointer data)
{
    (void)item;
    (void)data;
    if (gtk_main_level() > 0)
        gtk_main_quit();
}

static void vulpi_tray_popup(GtkStatusIcon *icon, guint button,
                             guint activate_time, gpointer data)
{
    VulpiLinuxTray *tray = data;
    gtk_menu_popup(GTK_MENU(tray->menu), NULL, NULL,
                   gtk_status_icon_position_menu, icon, button, activate_time);
}

static gboolean vulpi_tray_delete(GtkWidget *window, GdkEvent *event,
                                  gpointer data)
{
    VulpiLinuxTray *tray = data;
    (void)event;
    if (gtk_status_icon_is_embedded(tray->icon)) {
        gtk_widget_hide(window);
    } else if (gtk_main_level() > 0) {
        /* No usable tray: close normally instead of stranding a hidden app. */
        gtk_main_quit();
    }
    /* V owns the window and destroys it after the loop exits. */
    return TRUE;
}

static void vulpi_tray_embedded(GObject *object, GParamSpec *property,
                                gpointer data)
{
    VulpiLinuxTray *tray = data;
    (void)object;
    (void)property;
    if (!tray->destroyed && !gtk_status_icon_is_embedded(tray->icon)
        && !gtk_widget_get_visible(tray->window))
        vulpi_tray_restore(tray);
}

static void vulpi_tray_destroy(GtkWidget *window, gpointer data)
{
    VulpiLinuxTray *tray = data;
    (void)window;
    tray->destroyed = TRUE;
    if (gtk_main_level() > 0)
        gtk_main_quit();
}

/* Returns 0 on setup failure, 1 on normal quit, 2 if the borrowed
 * window was destroyed elsewhere during the loop. The caller owns the
 * window; this helper holds a temporary reference for safe signal cleanup.
 * GTK's legacy status icon requires a desktop with an XEmbed tray host.
 */
static int vulpi_linux_run_tray(void *window, const char *icon_name,
                               const char *tooltip)
{
    if (!window || gtk_main_level() != 0)
        return 0;

    GtkIconTheme *theme = gtk_icon_theme_get_default();
    if (!theme)
        return 0;
    GdkPixbuf *pixbuf = gtk_icon_theme_load_icon(theme, icon_name, 24,
                                               GTK_ICON_LOOKUP_USE_BUILTIN, NULL);
    if (!pixbuf)
        return 0;
    // Wayland has no XEmbed notification area. Use the session bus
    // StatusNotifierItem protocol (also supported by many X11 panels).
    GdkDisplay *display = gtk_widget_get_display(GTK_WIDGET(window));
    if (display && g_strcmp0(G_OBJECT_TYPE_NAME(display), "GdkWaylandDisplay") == 0) {
        int result = vulpi_linux_run_sni(GTK_WIDGET(window), icon_name, tooltip, pixbuf);
        g_object_unref(pixbuf);
        return result;
    }

    GtkStatusIcon *icon = gtk_status_icon_new_from_pixbuf(pixbuf);
    g_object_unref(pixbuf);
    if (!icon)
        return 0;

    gtk_status_icon_set_visible(icon, FALSE);
    gtk_status_icon_set_tooltip_text(icon, tooltip);
    GtkWidget *menu = gtk_menu_new();
    g_object_ref_sink(menu);
    GtkWidget *show = gtk_menu_item_new_with_label("Show");
    GtkWidget *quit = gtk_menu_item_new_with_label("Quit");
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), show);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit);
    gtk_widget_show_all(menu);

    VulpiLinuxTray tray = { GTK_WIDGET(window), icon, menu, FALSE };
    g_object_ref(tray.window);
    gulong delete_id = g_signal_connect(tray.window, "delete-event",
                                        G_CALLBACK(vulpi_tray_delete), &tray);
    gulong destroy_id = g_signal_connect(tray.window, "destroy",
                                         G_CALLBACK(vulpi_tray_destroy), &tray);
    g_signal_connect(icon, "activate", G_CALLBACK(vulpi_tray_activate), &tray);
    g_signal_connect(icon, "popup-menu", G_CALLBACK(vulpi_tray_popup), &tray);
    g_signal_connect(icon, "notify::embedded", G_CALLBACK(vulpi_tray_embedded), &tray);
    g_signal_connect(show, "activate", G_CALLBACK(vulpi_tray_show), &tray);
    g_signal_connect(quit, "activate", G_CALLBACK(vulpi_tray_quit), &tray);

    gtk_status_icon_set_visible(icon, TRUE);
    if (!tray.destroyed)
        gtk_main();

    /* Disconnect before hiding the icon: hiding it may notify "embedded". */
    g_signal_handlers_disconnect_by_data(icon, &tray);
    if (g_signal_handler_is_connected(tray.window, delete_id))
        g_signal_handler_disconnect(tray.window, delete_id);
    if (g_signal_handler_is_connected(tray.window, destroy_id))
        g_signal_handler_disconnect(tray.window, destroy_id);
    g_signal_handlers_disconnect_by_data(show, &tray);
    g_signal_handlers_disconnect_by_data(quit, &tray);
    gtk_status_icon_set_visible(icon, FALSE);
    gtk_widget_destroy(menu);
    g_object_unref(menu);
    g_object_unref(icon);
    g_object_unref(tray.window);
    return tray.destroyed ? 2 : 1;
}

#endif
