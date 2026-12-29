#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "tray_manager.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_tray_channel;
  FlMethodChannel* window_geometry_channel;
  TrayManager* tray_manager;
  gboolean start_minimized;
  gboolean tray_enabled;
  gboolean is_maximized;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void show_main_window(MyApplication* self) {
  if (self->window == nullptr) {
    return;
  }
  gtk_widget_show(GTK_WIDGET(self->window));
  gtk_window_deiconify(self->window);
  gtk_window_present(self->window);
}

static void hide_main_window(MyApplication* self) {
  if (self->window == nullptr) {
    return;
  }
  gtk_widget_hide(GTK_WIDGET(self->window));
}

static void on_tray_action(const char* action, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (g_strcmp0(action, "quit") == 0) {
    g_application_quit(G_APPLICATION(self));
    return;
  }
  show_main_window(self);
  if (self->window_tray_channel != nullptr) {
    g_autoptr(FlValue) arg = fl_value_new_string(action);
    fl_method_channel_invoke_method(self->window_tray_channel, "onTrayAction",
                                    arg, nullptr, nullptr, nullptr);
  }
}

static gboolean on_window_delete_event(GtkWidget* widget,
                                       GdkEvent* event,
                                       gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->tray_enabled) {
    hide_main_window(self);
    return TRUE;
  }
  return FALSE;
}

static void handle_window_tray_method_call(FlMethodChannel* channel,
                                           FlMethodCall* method_call,
                                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(method, "showWindow") == 0) {
    show_main_window(self);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  if (g_strcmp0(method, "hideWindow") == 0) {
    hide_main_window(self);
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  if (g_strcmp0(method, "setStartMinimized") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      self->start_minimized = fl_value_get_bool(args);
      if (self->start_minimized) {
        hide_main_window(self);
      }
    }
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  if (g_strcmp0(method, "setTrayEnabled") == 0) {
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      self->tray_enabled = fl_value_get_bool(args);
      tray_manager_set_enabled(self->tray_manager, self->tray_enabled);
    }
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  if (g_strcmp0(method, "quit") == 0) {
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    g_application_quit(G_APPLICATION(self));
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

static void emit_window_geometry(MyApplication* self) {
  if (self->window == nullptr || self->window_geometry_channel == nullptr) {
    return;
  }
  gint width = 0;
  gint height = 0;
  gtk_window_get_size(self->window, &width, &height);
  if (width < 960) {
    width = 960;
  }
  if (height < 640) {
    height = 640;
  }
  g_autoptr(FlValue) payload = fl_value_new_map();
  fl_value_set_string_take(payload, "width", fl_value_new_int(width));
  fl_value_set_string_take(payload, "height", fl_value_new_int(height));
  fl_value_set_string_take(
      payload, "maximized", fl_value_new_bool(self->is_maximized));
  fl_method_channel_invoke_method(
      self->window_geometry_channel, "onWindowGeometryChanged", payload,
      nullptr, nullptr, nullptr);
}

static gboolean on_window_configure_event(GtkWidget* widget,
                                          GdkEventConfigure* event,
                                          gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->is_maximized) {
    emit_window_geometry(self);
  }
  return FALSE;
}

static gboolean on_window_state_event(GtkWidget* widget,
                                      GdkEventWindowState* event,
                                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  gboolean next_maximized =
      (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  if (next_maximized != self->is_maximized) {
    self->is_maximized = next_maximized;
    emit_window_geometry(self);
  }
  return FALSE;
}

static void handle_window_geometry_method_call(FlMethodChannel* channel,
                                               FlMethodCall* method_call,
                                               gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(method, "setWindowGeometry") == 0 && self->window != nullptr &&
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* width_val = fl_value_lookup_string(args, "width");
    FlValue* height_val = fl_value_lookup_string(args, "height");
    FlValue* max_val = fl_value_lookup_string(args, "maximized");
    if (width_val != nullptr && height_val != nullptr &&
        fl_value_get_type(width_val) == FL_VALUE_TYPE_INT &&
        fl_value_get_type(height_val) == FL_VALUE_TYPE_INT) {
      gint width = static_cast<gint>(fl_value_get_int(width_val));
      gint height = static_cast<gint>(fl_value_get_int(height_val));
      if (width < 960) {
        width = 960;
      }
      if (height < 640) {
        height = 640;
      }
      gtk_window_resize(self->window, width, height);
    }
    if (max_val != nullptr && fl_value_get_type(max_val) == FL_VALUE_TYPE_BOOL) {
      gboolean maximized = fl_value_get_bool(max_val);
      self->is_maximized = maximized;
      if (maximized) {
        gtk_window_maximize(self->window);
      } else {
        gtk_window_unmaximize(self->window);
      }
    }
    fl_method_call_respond_success(method_call, nullptr, nullptr);
    return;
  }

  fl_method_call_respond_not_implemented(method_call, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  if (!self->start_minimized) {
    gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  self->tray_enabled = TRUE;
  gtk_window_set_default_size(window, 1280, 720);

  if (self->dart_entrypoint_arguments != nullptr) {
    for (int i = 0; self->dart_entrypoint_arguments[i] != nullptr; ++i) {
      if (g_strcmp0(self->dart_entrypoint_arguments[i], "--minimized") == 0 ||
          g_strcmp0(self->dart_entrypoint_arguments[i], "--minimised") == 0) {
        self->start_minimized = TRUE;
      }
    }
  }

  g_signal_connect(window, "delete-event",
                   G_CALLBACK(on_window_delete_event), self);
  g_signal_connect(window, "configure-event",
                   G_CALLBACK(on_window_configure_event), self);
  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(on_window_state_event), self);

  GdkGeometry geometry;
  geometry.min_width = 960;
  geometry.min_height = 640;
  gtk_window_set_geometry_hints(window, nullptr, &geometry, GDK_HINT_MIN_SIZE);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "Storium");
  gtk_window_set_icon_name(window, "storage_keeper");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_tray_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine),
      "storage_keeper/window_tray",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_tray_channel,
      handle_window_tray_method_call,
      self,
      nullptr);
  self->window_geometry_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine),
      "storage_keeper/window_geometry",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_geometry_channel,
      handle_window_geometry_method_call,
      self,
      nullptr);
  self->tray_manager = tray_manager_new(on_tray_action, self);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->tray_manager, tray_manager_free);
  g_clear_object(&self->window_tray_channel);
  g_clear_object(&self->window_geometry_channel);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
