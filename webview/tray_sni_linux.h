/* Wayland tray backend using the StatusNotifierItem and dbusmenu protocols.
 * No compositor-specific API or AppIndicator library is required. A private
 * session-bus connection gives each registration a unique lifetime.
 * All GTK and D-Bus callbacks run on the GTK main context.
 */
#ifndef VULPI_TRAY_SNI_LINUX_H
#define VULPI_TRAY_SNI_LINUX_H

#include <gio/gio.h>
#include <gtk/gtk.h>
#include <string.h>

#define VULPI_SNI_WATCHER "org.kde.StatusNotifierWatcher"
#define VULPI_SNI_WATCHER_PATH "/StatusNotifierWatcher"
#define VULPI_SNI_PATH "/StatusNotifierItem"
#define VULPI_SNI_MENU "/MenuBar"

static const char vulpi_sni_xml[] =
    "<node><interface name='org.kde.StatusNotifierItem'>"
    "<method name='Activate'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='SecondaryActivate'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='ContextMenu'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='Scroll'><arg type='i' direction='in'/><arg type='s' direction='in'/></method>"
    "<property name='Category' type='s' access='read'/>"
    "<property name='Id' type='s' access='read'/>"
    "<property name='Title' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='WindowId' type='u' access='read'/>"
    "<property name='IconName' type='s' access='read'/>"
    "<property name='IconPixmap' type='a(iiay)' access='read'/>"
    "<property name='OverlayIconName' type='s' access='read'/>"
    "<property name='OverlayIconPixmap' type='a(iiay)' access='read'/>"
    "<property name='AttentionIconName' type='s' access='read'/>"
    "<property name='AttentionIconPixmap' type='a(iiay)' access='read'/>"
    "<property name='AttentionMovieName' type='s' access='read'/>"
    "<property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "<property name='ItemIsMenu' type='b' access='read'/>"
    "<property name='Menu' type='o' access='read'/>"
    "</interface></node>";

static const char vulpi_sni_menu_xml[] =
    "<node><interface name='com.canonical.dbusmenu'>"
    "<method name='GetLayout'><arg type='i' direction='in'/><arg type='i' direction='in'/><arg type='as' direction='in'/>"
    "<arg type='u' direction='out'/><arg type='(ia{sv}av)' direction='out'/></method>"
    "<method name='GetGroupProperties'><arg type='ai' direction='in'/><arg type='as' direction='in'/>"
    "<arg type='a(ia{sv})' direction='out'/></method>"
    "<method name='GetProperty'><arg type='i' direction='in'/><arg type='s' direction='in'/><arg type='v' direction='out'/></method>"
    "<method name='Event'><arg type='i' direction='in'/><arg type='s' direction='in'/><arg type='v' direction='in'/><arg type='u' direction='in'/></method>"
    "<method name='EventGroup'><arg type='a(isvu)' direction='in'/><arg type='ai' direction='out'/></method>"
    "<method name='AboutToShow'><arg type='i' direction='in'/><arg type='b' direction='out'/></method>"
    "<method name='AboutToShowGroup'><arg type='ai' direction='in'/><arg type='ai' direction='out'/><arg type='ai' direction='out'/></method>"
    "<property name='Version' type='u' access='read'/>"
    "<property name='TextDirection' type='s' access='read'/>"
    "<property name='Status' type='s' access='read'/>"
    "<property name='IconThemePath' type='as' access='read'/>"
    "</interface></node>";

typedef struct {
    gint refs;
    GtkWidget *window; /* borrowed, held by run_sni until active is cleared */
    GDBusConnection *bus;
    GVariant *pixmap;
    gchar *icon_name;
    gchar *tooltip;
    gchar *owner;
    gchar *registered_id;
    gboolean active, ready, pending, destroyed;
    guint generation;
} VulpiSni;

typedef struct {
    VulpiSni *sni;
    guint generation;
} VulpiSniQuery;

static VulpiSni *vulpi_sni_ref(VulpiSni *sni) {
    sni->refs++;
    return sni;
}
static void vulpi_sni_unref(gpointer data) {
    VulpiSni *sni = data;
    if (--sni->refs) return;
    g_clear_object(&sni->bus);
    g_variant_unref(sni->pixmap);
    g_free(sni->icon_name);
    g_free(sni->tooltip);
    g_free(sni->owner);
    g_free(sni->registered_id);
    g_free(sni);
}

static void vulpi_sni_show(VulpiSni *sni) {
    if (sni->active && !sni->destroyed) {
        gtk_widget_show_all(sni->window);
        gtk_window_present(GTK_WINDOW(sni->window));
    }
}
static void vulpi_sni_ready(VulpiSni *sni, gboolean ready) {
    if (!sni->active) return;
    sni->ready = ready;
    if (!ready && !sni->destroyed && !gtk_widget_get_visible(sni->window))
        vulpi_sni_show(sni);
}
static gboolean vulpi_sni_delete(GtkWidget *window, GdkEvent *event, gpointer data) {
    VulpiSni *sni = data;
    (void)event;
    if (sni->ready && !g_dbus_connection_is_closed(sni->bus))
        gtk_widget_hide(window);
    else
        gtk_main_quit();
    return TRUE;
}
static void vulpi_sni_destroy(GtkWidget *window, gpointer data) {
    VulpiSni *sni = data;
    (void)window;
    sni->destroyed = TRUE;
    gtk_main_quit();
}

/* Convert GTK RGBA into protocol ARGB (network byte order). */
static GVariant *vulpi_sni_pixmap(GdkPixbuf *pixbuf) {
    int w = gdk_pixbuf_get_width(pixbuf), h = gdk_pixbuf_get_height(pixbuf);
    int stride = gdk_pixbuf_get_rowstride(pixbuf), n = gdk_pixbuf_get_n_channels(pixbuf);
    const guchar *pixels = gdk_pixbuf_read_pixels(pixbuf);
    guchar *argb = g_malloc((gsize)w * h * 4);
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
        const guchar *p = pixels + y * stride + x * n;
        guchar *q = argb + ((gsize)y * w + x) * 4;
        q[0] = n == 4 ? p[3] : 255;
        q[1] = p[0]; q[2] = p[1]; q[3] = p[2];
    }
    GVariantBuilder builder;
    g_variant_builder_init(&builder, G_VARIANT_TYPE("a(iiay)"));
    GVariant *bytes = g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, argb,
                                                (gsize)w * h * 4, 1);
    g_variant_builder_add(&builder, "(ii@ay)", w, h, bytes);
    g_free(argb);
    return g_variant_ref_sink(g_variant_builder_end(&builder));
}
static GVariant *vulpi_sni_empty_pixmap(void) {
    return g_variant_new_array(G_VARIANT_TYPE("(iiay)"), NULL, 0);
}
static GVariant *vulpi_sni_property(GDBusConnection *connection, const gchar *sender,
    const gchar *path, const gchar *interface, const gchar *name, GError **error, gpointer data) {
    VulpiSni *sni = data;
    (void)connection; (void)sender; (void)path; (void)interface;
    if (g_str_equal(name, "Category")) return g_variant_new_string("ApplicationStatus");
    if (g_str_equal(name, "Id")) return g_variant_new_string("vulpi");
    if (g_str_equal(name, "Title")) return g_variant_new_string(sni->tooltip);
    if (g_str_equal(name, "Status")) return g_variant_new_string("Active");
    if (g_str_equal(name, "WindowId")) return g_variant_new_uint32(0);
    if (g_str_equal(name, "IconName")) return g_variant_new_string(sni->icon_name);
    if (g_str_equal(name, "IconPixmap")) return g_variant_ref(sni->pixmap);
    if (g_str_equal(name, "OverlayIconPixmap") || g_str_equal(name, "AttentionIconPixmap"))
        return vulpi_sni_empty_pixmap();
    if (g_str_equal(name, "OverlayIconName") || g_str_equal(name, "AttentionIconName")
        || g_str_equal(name, "AttentionMovieName")) return g_variant_new_string("");
    if (g_str_equal(name, "ItemIsMenu")) return g_variant_new_boolean(FALSE);
    if (g_str_equal(name, "Menu")) return g_variant_new_object_path(VULPI_SNI_MENU);
    if (g_str_equal(name, "ToolTip"))
        return g_variant_new("(s@a(iiay)ss)", sni->icon_name, g_variant_ref(sni->pixmap), sni->tooltip, "");
    g_set_error(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY, "Unknown property");
    return NULL;
}
static void vulpi_sni_method(GDBusConnection *connection, const gchar *sender,
    const gchar *path, const gchar *interface, const gchar *method, GVariant *parameters,
    GDBusMethodInvocation *invocation, gpointer data) {
    (void)connection; (void)sender; (void)path; (void)interface; (void)parameters;
    /* Some hosts use Activate even when a dbusmenu is available. */
    if (!g_str_equal(method, "Scroll")) vulpi_sni_show(data);
    g_dbus_method_invocation_return_value(invocation, NULL);
}

static GVariant *vulpi_sni_menu_props(gint id) {
    GVariantBuilder b;
    g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));
    if (id == 0) g_variant_builder_add(&b, "{sv}", "children-display", g_variant_new_string("submenu"));
    else {
        g_variant_builder_add(&b, "{sv}", "label", g_variant_new_string(id == 1 ? "Show" : "Quit"));
        g_variant_builder_add(&b, "{sv}", "enabled", g_variant_new_boolean(TRUE));
        g_variant_builder_add(&b, "{sv}", "visible", g_variant_new_boolean(TRUE));
    }
    return g_variant_builder_end(&b);
}
static GVariant *vulpi_sni_layout(gint id, gint depth) {
    GVariantBuilder children;
    g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
    if (id == 0 && depth != 0) {
        g_variant_builder_add(&children, "v", vulpi_sni_layout(1, 0));
        g_variant_builder_add(&children, "v", vulpi_sni_layout(2, 0));
    }
    return g_variant_new("(i@a{sv}@av)", id, vulpi_sni_menu_props(id), g_variant_builder_end(&children));
}
static gboolean vulpi_sni_menu_event(VulpiSni *sni, gint id, const gchar *event) {
    if (id < 0 || id > 2) return FALSE;
    if (sni->active && g_str_equal(event, "clicked")) {
        if (id == 1) vulpi_sni_show(sni);
        if (id == 2) gtk_main_quit();
    }
    return TRUE;
}
static void vulpi_sni_menu_method(GDBusConnection *connection, const gchar *sender,
    const gchar *path, const gchar *interface, const gchar *method, GVariant *parameters,
    GDBusMethodInvocation *invocation, gpointer data) {
    VulpiSni *sni = data;
    (void)connection; (void)sender; (void)path; (void)interface;
    gint id = 0, depth = 0;
    if (g_str_equal(method, "GetLayout")) {
        g_variant_get_child(parameters, 0, "i", &id);
        g_variant_get_child(parameters, 1, "i", &depth);
        if (id >= 0 && id <= 2) {
            g_dbus_method_invocation_return_value(invocation,
                g_variant_new("(u@(ia{sv}av))", 1u, vulpi_sni_layout(id, depth)));
            return;
        }
    } else if (g_str_equal(method, "GetGroupProperties")) {
        GVariant *ids = g_variant_get_child_value(parameters, 0);
        GVariantIter iter;
        GVariantBuilder b;
        g_variant_builder_init(&b, G_VARIANT_TYPE("a(ia{sv})"));
        g_variant_iter_init(&iter, ids);
        while (g_variant_iter_next(&iter, "i", &id)) if (id >= 0 && id <= 2)
            g_variant_builder_add(&b, "(i@a{sv})", id, vulpi_sni_menu_props(id));
        g_variant_unref(ids);
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(@a(ia{sv}))", g_variant_builder_end(&b)));
        return;
    } else if (g_str_equal(method, "GetProperty")) {
        const gchar *name;
        g_variant_get(parameters, "(i&s)", &id, &name);
        if (id >= 0 && id <= 2) {
            GVariant *props = g_variant_ref_sink(vulpi_sni_menu_props(id));
            GVariant *value = g_variant_lookup_value(props, name, NULL);
            g_variant_unref(props);
            if (value) {
                g_dbus_method_invocation_return_value(invocation, g_variant_new("(v)", value));
                g_variant_unref(value);
                return;
            }
        }
    } else if (g_str_equal(method, "Event")) {
        const gchar *event;
        g_variant_get_child(parameters, 0, "i", &id);
        g_variant_get_child(parameters, 1, "&s", &event);
        if (vulpi_sni_menu_event(sni, id, event)) {
            g_dbus_method_invocation_return_value(invocation, NULL);
            return;
        }
    } else if (g_str_equal(method, "EventGroup")) {
        GVariant *events = g_variant_get_child_value(parameters, 0);
        GVariantIter iter;
        GVariantBuilder errors;
        GVariant *entry;
        g_variant_builder_init(&errors, G_VARIANT_TYPE("ai"));
        g_variant_iter_init(&iter, events);
        while ((entry = g_variant_iter_next_value(&iter)) != NULL) {
            const gchar *event;
            g_variant_get_child(entry, 0, "i", &id);
            g_variant_get_child(entry, 1, "&s", &event);
            if (!vulpi_sni_menu_event(sni, id, event)) g_variant_builder_add(&errors, "i", id);
            g_variant_unref(entry);
        }
        g_variant_unref(events);
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(@ai)", g_variant_builder_end(&errors)));
        return;
    } else if (g_str_equal(method, "AboutToShow")) {
        g_variant_get_child(parameters, 0, "i", &id);
        if (id >= 0 && id <= 2) {
            g_dbus_method_invocation_return_value(invocation, g_variant_new("(b)", FALSE));
            return;
        }
    } else if (g_str_equal(method, "AboutToShowGroup")) {
        GVariant *ids = g_variant_get_child_value(parameters, 0);
        GVariantIter iter;
        GVariantBuilder errors;
        g_variant_builder_init(&errors, G_VARIANT_TYPE("ai"));
        g_variant_iter_init(&iter, ids);
        while (g_variant_iter_next(&iter, "i", &id)) if (id < 0 || id > 2)
            g_variant_builder_add(&errors, "i", id);
        g_variant_unref(ids);
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(@ai@ai)",
            g_variant_new_array(G_VARIANT_TYPE_INT32, NULL, 0), g_variant_builder_end(&errors)));
        return;
    }
    g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS,
                                          "Unknown menu item or property");
}
static GVariant *vulpi_sni_menu_property(GDBusConnection *connection, const gchar *sender,
    const gchar *path, const gchar *interface, const gchar *name, GError **error, gpointer data) {
    (void)connection; (void)sender; (void)path; (void)interface; (void)data;
    if (g_str_equal(name, "Version")) return g_variant_new_uint32(3);
    if (g_str_equal(name, "TextDirection")) return g_variant_new_string("ltr");
    if (g_str_equal(name, "Status")) return g_variant_new_string("normal");
    if (g_str_equal(name, "IconThemePath")) return g_variant_new_strv(NULL, 0);
    g_set_error(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY, "Unknown property");
    return NULL;
}
static const GDBusInterfaceVTable vulpi_sni_vtable = {
    .method_call = vulpi_sni_method, .get_property = vulpi_sni_property
};
static const GDBusInterfaceVTable vulpi_sni_menu_vtable = {
    .method_call = vulpi_sni_menu_method, .get_property = vulpi_sni_menu_property
};

/* Poll the watcher's properties asynchronously: never hide a window
 * until both an actual host and our own registered item are confirmed.
 * Watcher replacement invalidates older in-flight responses. */
static void vulpi_sni_register(VulpiSni *sni) {
    if (!sni->owner || !sni->active) return;
    g_dbus_connection_call(sni->bus, sni->owner, VULPI_SNI_WATCHER_PATH,
        VULPI_SNI_WATCHER, "RegisterStatusNotifierItem", g_variant_new("(s)", VULPI_SNI_PATH),
        NULL, G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000, NULL, NULL, NULL);
}
static void vulpi_sni_query_done(GObject *source, GAsyncResult *result, gpointer data) {
    VulpiSniQuery *query = data;
    VulpiSni *sni = query->sni;
    GVariant *reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, NULL);
    sni->pending = FALSE;
    if (sni->active && query->generation == sni->generation) {
        gboolean host = FALSE, registered = FALSE;
        if (reply) {
            GVariant *props = g_variant_get_child_value(reply, 0);
            g_variant_lookup(props, "IsStatusNotifierHostRegistered", "b", &host);
            GVariant *items = g_variant_lookup_value(props, "RegisteredStatusNotifierItems", G_VARIANT_TYPE("as"));
            if (items) {
                GVariantIter iter;
                const gchar *item;
                g_variant_iter_init(&iter, items);
                while (g_variant_iter_next(&iter, "&s", &item)) {
                    if (g_str_equal(item, sni->registered_id)
                        || g_str_equal(item, g_dbus_connection_get_unique_name(sni->bus))) {
                        registered = TRUE;
                        break;
                    }
                }
                g_variant_unref(items);
            }
            g_variant_unref(props);
        }
        vulpi_sni_ready(sni, host && registered);
        if (reply && !registered) vulpi_sni_register(sni);
    }
    if (reply) g_variant_unref(reply);
    vulpi_sni_unref(sni);
    g_free(query);
}
static gboolean vulpi_sni_poll(gpointer data) {
    VulpiSni *sni = data;
    if (sni->active && sni->owner && !sni->pending
        && !g_dbus_connection_is_closed(sni->bus)) {
        VulpiSniQuery *query = g_new0(VulpiSniQuery, 1);
        query->sni = vulpi_sni_ref(sni);
        query->generation = sni->generation;
        sni->pending = TRUE;
        g_dbus_connection_call(sni->bus, sni->owner, VULPI_SNI_WATCHER_PATH,
            "org.freedesktop.DBus.Properties", "GetAll", g_variant_new("(s)", VULPI_SNI_WATCHER),
            G_VARIANT_TYPE("(a{sv})"), G_DBUS_CALL_FLAGS_NO_AUTO_START, 1000,
            NULL, vulpi_sni_query_done, query);
    }
    return G_SOURCE_CONTINUE;
}
static void vulpi_sni_appeared(GDBusConnection *connection, const gchar *name,
                               const gchar *owner, gpointer data) {
    VulpiSni *sni = data;
    (void)connection; (void)name;
    if (!sni->active) return;
    ++sni->generation;
    g_free(sni->owner);
    sni->owner = g_strdup(owner);
    vulpi_sni_ready(sni, FALSE);
    vulpi_sni_register(sni);
    vulpi_sni_poll(sni);
}
static void vulpi_sni_vanished(GDBusConnection *connection, const gchar *name, gpointer data) {
    VulpiSni *sni = data;
    (void)connection; (void)name;
    ++sni->generation;
    g_clear_pointer(&sni->owner, g_free);
    vulpi_sni_ready(sni, FALSE);
}
static void vulpi_sni_bus_closed(GDBusConnection *bus, gboolean remote, GError *error, gpointer data) {
    (void)bus; (void)remote; (void)error;
    vulpi_sni_ready(data, FALSE);
}

static int vulpi_linux_run_sni(GtkWidget *window, const char *icon_name,
                              const char *tooltip, GdkPixbuf *pixbuf) {
    gchar *address = g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SESSION, NULL, NULL);
    if (!address) return 0;
    GDBusConnection *bus = g_dbus_connection_new_for_address_sync(address,
        G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT | G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION,
        NULL, NULL, NULL);
    g_free(address);
    if (!bus) return 0;
    g_dbus_connection_set_exit_on_close(bus, FALSE);
    VulpiSni *sni = g_new0(VulpiSni, 1);
    sni->refs = 1;
    sni->bus = bus;
    sni->window = window;
    sni->icon_name = g_strdup(icon_name);
    sni->tooltip = g_strdup(tooltip);
    sni->pixmap = vulpi_sni_pixmap(pixbuf);
    sni->registered_id = g_strconcat(g_dbus_connection_get_unique_name(bus), VULPI_SNI_PATH, NULL);
    GDBusNodeInfo *item = g_dbus_node_info_new_for_xml(vulpi_sni_xml, NULL);
    GDBusNodeInfo *menu = g_dbus_node_info_new_for_xml(vulpi_sni_menu_xml, NULL);
    guint item_id = item ? g_dbus_connection_register_object(bus, VULPI_SNI_PATH,
        item->interfaces[0], &vulpi_sni_vtable, sni, NULL, NULL) : 0;
    guint menu_id = menu ? g_dbus_connection_register_object(bus, VULPI_SNI_MENU,
        menu->interfaces[0], &vulpi_sni_menu_vtable, sni, NULL, NULL) : 0;
    int outcome = 0;
    if (item_id && menu_id) {
        sni->active = TRUE;
        g_object_ref(window);
        gulong delete_id = g_signal_connect(window, "delete-event", G_CALLBACK(vulpi_sni_delete), sni);
        gulong destroy_id = g_signal_connect(window, "destroy", G_CALLBACK(vulpi_sni_destroy), sni);
        gulong closed_id = g_signal_connect(bus, "closed", G_CALLBACK(vulpi_sni_bus_closed), sni);
        guint watch = g_bus_watch_name_on_connection(bus, VULPI_SNI_WATCHER,
            G_BUS_NAME_WATCHER_FLAGS_NONE, vulpi_sni_appeared, vulpi_sni_vanished,
            vulpi_sni_ref(sni), vulpi_sni_unref);
        guint timer = g_timeout_add(1000, vulpi_sni_poll, sni);
        gtk_main();
        sni->active = FALSE;
        g_source_remove(timer);
        g_bus_unwatch_name(watch);
        g_signal_handler_disconnect(bus, closed_id);
        if (g_signal_handler_is_connected(window, delete_id)) g_signal_handler_disconnect(window, delete_id);
        if (g_signal_handler_is_connected(window, destroy_id)) g_signal_handler_disconnect(window, destroy_id);
        outcome = sni->destroyed ? 2 : 1;
        g_object_unref(window);
    }
    if (item_id) g_dbus_connection_unregister_object(bus, item_id);
    if (menu_id) g_dbus_connection_unregister_object(bus, menu_id);
    if (item) g_dbus_node_info_unref(item);
    if (menu) g_dbus_node_info_unref(menu);
    g_dbus_connection_close_sync(bus, NULL, NULL);
    vulpi_sni_unref(sni);
    return outcome;
}

#endif
