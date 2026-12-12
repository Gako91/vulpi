// GTK3 menu implementation, included in V's C translation unit.
#ifndef VULPI_MENU_LINUX_H
#define VULPI_MENU_LINUX_H

#include "menu_native.h"

static void vulpi_gtk_menu_activate(GtkMenuItem *item, gpointer view) {
    const char *script = g_object_get_data(G_OBJECT(item), "vulpi-menu-script");
    if (script != NULL && view != NULL) {
        webkit_web_view_evaluate_javascript(WEBKIT_WEB_VIEW(view), script, -1,
            NULL, NULL, NULL, NULL, NULL);
    }
}

// GtkMenuShell owns each appended item; submenus belong to their item.
static GtkWidget *vulpi_gtk_menu_build(GtkWidget *view,
    const VulpiMenuEntry *entries, int count, gboolean application) {
    GtkWidget *root = application ? gtk_menu_bar_new() : gtk_menu_new();
    GtkWidget **parents = g_new0(GtkWidget *, count);
    for (int i = 0; i < count; ++i) {
        const VulpiMenuEntry *entry = &entries[i];
        GtkWidget *parent = entry->parent < 0 ? root : parents[entry->parent];
        GtkWidget *item = entry->kind == 2 ? gtk_separator_menu_item_new()
            : gtk_menu_item_new_with_label(entry->label);
        gtk_menu_shell_append(GTK_MENU_SHELL(parent), item);
        gtk_widget_set_sensitive(item, entry->enabled != 0);
        if (entry->kind == 1) {
            parents[i] = gtk_menu_new();
            gtk_menu_item_set_submenu(GTK_MENU_ITEM(item), parents[i]);
        } else if (entry->kind == 0) {
            g_object_set_data_full(G_OBJECT(item), "vulpi-menu-script",
                g_strdup(entry->script), g_free);
            g_signal_connect_object(item, "activate",
                G_CALLBACK(vulpi_gtk_menu_activate), view, 0);
        }
    }
    g_free(parents);
    return root;
}

static void vulpi_gtk_popup_destroy(GtkWidget *popup, gpointer window) {
    if (g_object_get_data(G_OBJECT(window), "vulpi-popup") == popup)
        g_object_set_data(G_OBJECT(window), "vulpi-popup", NULL);
}

static void vulpi_gtk_popup_dismiss(GtkMenuShell *popup, gpointer unused) {
    (void)unused;
    gtk_widget_destroy(GTK_WIDGET(popup));
}

static void vulpi_gtk_popup_close(GtkWidget *window, gpointer unused) {
    (void)unused;
    GtkWidget *popup = g_object_get_data(G_OBJECT(window), "vulpi-popup");
    if (popup != NULL) gtk_widget_destroy(popup);
}

static void vulpi_gtk_menu_layout(void *window, void *view) {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_container_add(GTK_CONTAINER(window), box);
    gtk_box_pack_start(GTK_BOX(box), GTK_WIDGET(view), TRUE, TRUE, 0);
    g_object_set_data(G_OBJECT(window), "vulpi-menu-box", box);
    g_signal_connect(window, "destroy", G_CALLBACK(vulpi_gtk_popup_close), NULL);
}

static int vulpi_gtk_menu_set(void *window, void *view,
    const VulpiMenuEntry *entries, int count) {
    GtkWidget *box = g_object_get_data(G_OBJECT(window), "vulpi-menu-box");
    if (box == NULL) return 0;
    GtkWidget *old = g_object_get_data(G_OBJECT(window), "vulpi-menu-bar");
    GtkWidget *bar = count > 0
        ? vulpi_gtk_menu_build(GTK_WIDGET(view), entries, count, TRUE) : NULL;
    if (old != NULL) gtk_widget_destroy(old);
    g_object_set_data(G_OBJECT(window), "vulpi-menu-bar", bar);
    if (bar != NULL) {
        gtk_box_pack_start(GTK_BOX(box), bar, FALSE, FALSE, 0);
        gtk_box_reorder_child(GTK_BOX(box), bar, 0);
        gtk_widget_show_all(bar);
    }
    return 1;
}

static int vulpi_gtk_menu_popup(void *window, void *view,
    const VulpiMenuEntry *entries, int count) {
    GdkWindow *anchor = gtk_widget_get_window(GTK_WIDGET(view));
    if (anchor == NULL) return 0;
    GtkWidget *old = g_object_get_data(G_OBJECT(window), "vulpi-popup");
    if (old != NULL) gtk_widget_destroy(old);
    GtkWidget *menu = vulpi_gtk_menu_build(GTK_WIDGET(view), entries, count, FALSE);
    g_object_ref_sink(menu);
    gtk_menu_attach_to_widget(GTK_MENU(menu), GTK_WIDGET(view), NULL);
    g_object_set_data(G_OBJECT(window), "vulpi-popup", menu);
    g_signal_connect(menu, "destroy", G_CALLBACK(vulpi_gtk_popup_destroy), window);
    g_signal_connect(menu, "selection-done", G_CALLBACK(vulpi_gtk_popup_dismiss), NULL);
    gtk_widget_show_all(menu);
    // Anchor at the pointer even if invoked outside a GTK input event.
    GdkSeat *seat = gdk_display_get_default_seat(gdk_window_get_display(anchor));
    GdkDevice *pointer = seat != NULL ? gdk_seat_get_pointer(seat) : NULL;
    GdkRectangle rect = {0, 0, 1, 1};
    if (pointer != NULL)
        gdk_window_get_device_position(anchor, pointer, &rect.x, &rect.y, NULL);
    GdkEvent *event = gtk_get_current_event();
    gtk_menu_popup_at_rect(GTK_MENU(menu), anchor, &rect,
        GDK_GRAVITY_NORTH_WEST, GDK_GRAVITY_NORTH_WEST, event);
    if (event != NULL) gdk_event_free(event);
    g_object_unref(menu); // attached widget owns popup until destroy
    return 1;
}
#endif
