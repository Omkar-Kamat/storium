#ifndef RUNNER_TRAY_MANAGER_H_
#define RUNNER_TRAY_MANAGER_H_

#include <gio/gio.h>
#include <glib.h>

typedef void (*TrayActionCallback)(const char* action, gpointer user_data);

typedef struct _TrayManager TrayManager;

// Creates a StatusNotifierItem + dbusmenu tray manager on the session bus.
TrayManager* tray_manager_new(TrayActionCallback callback, gpointer user_data);

// Enables or disables the system tray registration.
void tray_manager_set_enabled(TrayManager* manager, gboolean enabled);

// Releases all D-Bus registrations and frees the manager.
void tray_manager_free(TrayManager* manager);

#endif  // RUNNER_TRAY_MANAGER_H_
