#include "tray_manager.h"

#include <string.h>

namespace {

const char kSniIntrospectionXml[] =
    "<node>"
    "  <interface name='org.kde.StatusNotifierItem'>"
    "    <property name='Category' type='s' access='read'/>"
    "    <property name='Id' type='s' access='read'/>"
    "    <property name='Title' type='s' access='read'/>"
    "    <property name='Status' type='s' access='read'/>"
    "    <property name='IconName' type='s' access='read'/>"
    "    <property name='Menu' type='o' access='read'/>"
    "    <property name='ItemIsMenu' type='b' access='read'/>"
    "    <method name='Activate'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <method name='SecondaryActivate'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <signal name='NewStatus'>"
    "      <arg type='s' name='status'/>"
    "    </signal>"
    "  </interface>"
    "</node>";

const char kMenuIntrospectionXml[] =
    "<node>"
    "  <interface name='com.canonical.dbusmenu'>"
    "    <property name='Version' type='u' access='read'/>"
    "    <property name='Status' type='s' access='read'/>"
    "    <method name='GetLayout'>"
    "      <arg type='i' name='parentId' direction='in'/>"
    "      <arg type='i' name='recursionDepth' direction='in'/>"
    "      <arg type='as' name='propertyNames' direction='in'/>"
    "      <arg type='u' name='revision' direction='out'/>"
    "      <arg type='(ia{sv}av)' name='layout' direction='out'/>"
    "    </method>"
    "    <method name='GetGroupProperties'>"
    "      <arg type='ai' name='ids' direction='in'/>"
    "      <arg type='as' name='propertyNames' direction='in'/>"
    "      <arg type='a(ia{sv})' name='properties' direction='out'/>"
    "    </method>"
    "    <method name='Event'>"
    "      <arg type='i' name='id' direction='in'/>"
    "      <arg type='s' name='eventId' direction='in'/>"
    "      <arg type='v' name='data' direction='in'/>"
    "      <arg type='u' name='timestamp' direction='in'/>"
    "    </method>"
    "    <method name='AboutToShow'>"
    "      <arg type='i' name='id' direction='in'/>"
    "      <arg type='b' name='needUpdate' direction='out'/>"
    "    </method>"
    "  </interface>"
    "</node>";

struct MenuItemSpec {
  gint32 id;
  const char* label;
  const char* action;
  gboolean is_separator;
};

const MenuItemSpec kMenuItems[] = {
    {1, "Open Storage Keeper", "open", FALSE},
    {2, "Quick Clean", "quick_clean", FALSE},
    {3, "Check for Updates", "check_updates", FALSE},
    {4, "Swipe Review", "swipe_review", FALSE},
    {5, nullptr, nullptr, TRUE},
    {6, "Quit", "quit", FALSE},
};

GVariant* build_item_props(const MenuItemSpec& item) {
  GVariantBuilder builder;
  g_variant_builder_init(&builder, G_VARIANT_TYPE("a{sv}"));
  if (item.is_separator) {
    g_variant_builder_add(&builder, "{sv}", "type",
                          g_variant_new_string("separator"));
  } else {
    g_variant_builder_add(&builder, "{sv}", "label",
                          g_variant_new_string(item.label));
    g_variant_builder_add(&builder, "{sv}", "enabled",
                          g_variant_new_boolean(TRUE));
    g_variant_builder_add(&builder, "{sv}", "visible",
                          g_variant_new_boolean(TRUE));
  }
  return g_variant_builder_end(&builder);
}

GVariant* build_menu_layout() {
  GVariantBuilder children;
  g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
  for (const auto& item : kMenuItems) {
    GVariantBuilder empty_children;
    g_variant_builder_init(&empty_children, G_VARIANT_TYPE("av"));
    GVariant* node = g_variant_new(
        "(i@a{sv}@av)", item.id, build_item_props(item),
        g_variant_builder_end(&empty_children));
    g_variant_builder_add(&children, "v", node);
  }

  GVariantBuilder root_props;
  g_variant_builder_init(&root_props, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&root_props, "{sv}", "children-display",
                        g_variant_new_string("submenu"));

  return g_variant_new("(i@a{sv}@av)", 0, g_variant_builder_end(&root_props),
                       g_variant_builder_end(&children));
}

}  // namespace

struct _TrayManager {
  TrayActionCallback callback;
  gpointer user_data;
  gboolean enabled;
  GDBusConnection* connection;
  GDBusNodeInfo* sni_node_info;
  GDBusNodeInfo* menu_node_info;
  guint sni_reg_id;
  guint menu_reg_id;
};

static void register_with_watcher(TrayManager* manager) {
  if (manager->connection == nullptr || !manager->enabled) {
    return;
  }
  const gchar* unique_name = g_dbus_connection_get_unique_name(manager->connection);
  if (unique_name == nullptr) {
    return;
  }
  g_dbus_connection_call(
      manager->connection, "org.kde.StatusNotifierWatcher",
      "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
      "RegisterStatusNotifierItem", g_variant_new("(s)", unique_name), nullptr,
      G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr, nullptr);
}

static void emit_new_status(TrayManager* manager) {
  if (manager->connection == nullptr || manager->sni_reg_id == 0) {
    return;
  }
  const char* status = manager->enabled ? "Active" : "Passive";
  g_dbus_connection_emit_signal(
      manager->connection, nullptr, "/StatusNotifierItem",
      "org.kde.StatusNotifierItem", "NewStatus",
      g_variant_new("(s)", status), nullptr);
}

static void handle_sni_method_call(GDBusConnection* connection,
                                   const gchar* sender,
                                   const gchar* object_path,
                                   const gchar* interface_name,
                                   const gchar* method_name,
                                   GVariant* parameters,
                                   GDBusMethodInvocation* invocation,
                                   gpointer user_data) {
  TrayManager* manager = static_cast<TrayManager*>(user_data);
  if (g_strcmp0(method_name, "Activate") == 0 ||
      g_strcmp0(method_name, "SecondaryActivate") == 0) {
    if (manager->callback != nullptr) {
      manager->callback("open", manager->user_data);
    }
    g_dbus_method_invocation_return_value(invocation, nullptr);
    return;
  }
  g_dbus_method_invocation_return_dbus_error(
      invocation, "org.freedesktop.DBus.Error.UnknownMethod",
      "Unknown method");
}

static GVariant* handle_sni_get_property(GDBusConnection* connection,
                                         const gchar* sender,
                                         const gchar* object_path,
                                         const gchar* interface_name,
                                         const gchar* property_name,
                                         GError** error,
                                         gpointer user_data) {
  TrayManager* manager = static_cast<TrayManager*>(user_data);
  if (g_strcmp0(property_name, "Category") == 0) {
    return g_variant_new_string("ApplicationStatus");
  }
  if (g_strcmp0(property_name, "Id") == 0) {
    return g_variant_new_string("storage_keeper");
  }
  if (g_strcmp0(property_name, "Title") == 0) {
    return g_variant_new_string("Storage Keeper");
  }
  if (g_strcmp0(property_name, "Status") == 0) {
    return g_variant_new_string(manager->enabled ? "Active" : "Passive");
  }
  if (g_strcmp0(property_name, "IconName") == 0) {
    return g_variant_new_string("drive-harddisk");
  }
  if (g_strcmp0(property_name, "Menu") == 0) {
    return g_variant_new_object_path("/MenuBar");
  }
  if (g_strcmp0(property_name, "ItemIsMenu") == 0) {
    return g_variant_new_boolean(FALSE);
  }
  return nullptr;
}

static void handle_menu_method_call(GDBusConnection* connection,
                                    const gchar* sender,
                                    const gchar* object_path,
                                    const gchar* interface_name,
                                    const gchar* method_name,
                                    GVariant* parameters,
                                    GDBusMethodInvocation* invocation,
                                    gpointer user_data) {
  TrayManager* manager = static_cast<TrayManager*>(user_data);

  if (g_strcmp0(method_name, "GetLayout") == 0) {
    GVariant* layout = build_menu_layout();
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(u@*)", static_cast<guint32>(1), layout));
    return;
  }

  if (g_strcmp0(method_name, "GetGroupProperties") == 0) {
    GVariantIter* ids_iter = nullptr;
    g_variant_get(parameters, "(ai^as)", &ids_iter, nullptr);
    GVariantBuilder builder;
    g_variant_builder_init(&builder, G_VARIANT_TYPE("a(ia{sv})"));
    gint32 id = 0;
    while (g_variant_iter_loop(ids_iter, "i", &id)) {
      for (const auto& item : kMenuItems) {
        if (item.id == id) {
          g_variant_builder_add(&builder, "(i@a{sv})", id,
                                build_item_props(item));
          break;
        }
      }
    }
    g_variant_iter_free(ids_iter);
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(@a(ia{sv}))", g_variant_builder_end(&builder)));
    return;
  }

  if (g_strcmp0(method_name, "Event") == 0) {
    gint32 id = 0;
    const gchar* event_id = nullptr;
    g_variant_get(parameters, "(i&svu)", &id, &event_id, nullptr, nullptr);
    if (g_strcmp0(event_id, "clicked") == 0 && manager->callback != nullptr) {
      for (const auto& item : kMenuItems) {
        if (item.id == id && item.action != nullptr) {
          manager->callback(item.action, manager->user_data);
          break;
        }
      }
    }
    g_dbus_method_invocation_return_value(invocation, nullptr);
    return;
  }

  if (g_strcmp0(method_name, "AboutToShow") == 0) {
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(b)", FALSE));
    return;
  }

  g_dbus_method_invocation_return_dbus_error(
      invocation, "org.freedesktop.DBus.Error.UnknownMethod",
      "Unknown method");
}

static GVariant* handle_menu_get_property(GDBusConnection* connection,
                                          const gchar* sender,
                                          const gchar* object_path,
                                          const gchar* interface_name,
                                          const gchar* property_name,
                                          GError** error,
                                          gpointer user_data) {
  if (g_strcmp0(property_name, "Version") == 0) {
    return g_variant_new_uint32(3);
  }
  if (g_strcmp0(property_name, "Status") == 0) {
    return g_variant_new_string("normal");
  }
  return nullptr;
}

static const GDBusInterfaceVTable kSniVTable = {
    handle_sni_method_call,
    handle_sni_get_property,
    nullptr,
};

static const GDBusInterfaceVTable kMenuVTable = {
    handle_menu_method_call,
    handle_menu_get_property,
    nullptr,
};

static void register_objects(TrayManager* manager) {
  if (manager->connection == nullptr) {
    return;
  }
  if (manager->sni_reg_id == 0) {
    manager->sni_reg_id = g_dbus_connection_register_object(
        manager->connection, "/StatusNotifierItem",
        manager->sni_node_info->interfaces[0], &kSniVTable, manager, nullptr,
        nullptr);
  }
  if (manager->menu_reg_id == 0) {
    manager->menu_reg_id = g_dbus_connection_register_object(
        manager->connection, "/MenuBar",
        manager->menu_node_info->interfaces[0], &kMenuVTable, manager, nullptr,
        nullptr);
  }
  register_with_watcher(manager);
  emit_new_status(manager);
}

static void unregister_objects(TrayManager* manager) {
  if (manager->connection == nullptr) {
    return;
  }
  if (manager->sni_reg_id != 0) {
    g_dbus_connection_unregister_object(manager->connection, manager->sni_reg_id);
    manager->sni_reg_id = 0;
  }
  if (manager->menu_reg_id != 0) {
    g_dbus_connection_unregister_object(manager->connection,
                                        manager->menu_reg_id);
    manager->menu_reg_id = 0;
  }
}

TrayManager* tray_manager_new(TrayActionCallback callback, gpointer user_data) {
  TrayManager* manager = g_new0(TrayManager, 1);
  manager->callback = callback;
  manager->user_data = user_data;
  manager->enabled = TRUE;
  manager->sni_node_info =
      g_dbus_node_info_new_for_xml(kSniIntrospectionXml, nullptr);
  manager->menu_node_info =
      g_dbus_node_info_new_for_xml(kMenuIntrospectionXml, nullptr);
  manager->connection = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (manager->connection != nullptr) {
    register_objects(manager);
  }
  return manager;
}

void tray_manager_set_enabled(TrayManager* manager, gboolean enabled) {
  if (manager == nullptr || manager->enabled == enabled) {
    return;
  }
  manager->enabled = enabled;
  if (enabled) {
    register_objects(manager);
  } else {
    emit_new_status(manager);
    unregister_objects(manager);
  }
}

void tray_manager_free(TrayManager* manager) {
  if (manager == nullptr) {
    return;
  }
  unregister_objects(manager);
  g_clear_object(&manager->connection);
  g_clear_pointer(&manager->sni_node_info, g_dbus_node_info_unref);
  g_clear_pointer(&manager->menu_node_info, g_dbus_node_info_unref);
  g_free(manager);
}
