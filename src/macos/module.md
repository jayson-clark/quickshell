name = "Quickshell.Macos"
description = "macOS specific Quickshell types"
headers = [
	"panel_window.hpp",
	"screen.hpp",
	"shortcut.hpp",
	"permissions.hpp",
	"apps.hpp",
	"windows.hpp",
	"power.hpp",
	"audio.hpp",
	"bluetooth.hpp",
	"media.hpp",
	"notifications.hpp",
	"tray.hpp",
	"lock.hpp",
	"session.hpp",
]
-----
Integration with macOS.

@@Quickshell.PanelWindow works on macOS without this module. Import it for macOS specific
window options (@@MacPanel), and for system services:

| Type | Provides | Needs |
|---|---|---|
| @@MacPanel | layers and keyboard focus of panels | |
| @@GlobalShortcut | system-wide keyboard shortcuts | |
| @@MacScreen | notch, menu bar height and whether it is shown, display UUID | |
| @@MacPermissions | privacy permission state and requests | |
| @@MacApps | running applications, frontmost application | |
| @@MacWindows | windows of other applications | accessibility for instant updates |
| @@MacPower | battery | |
| @@MacAudio | audio devices and volume | |
| @@MacBluetooth | Bluetooth power and paired devices | |
| @@MacMedia | Now Playing and playback controls | |
| @@MacNotifications | notifications delivered to Notification Center | full disk access |
| @@MacSystemTray | menu bar extras | accessibility |
| @@MacSessionLock | lock screen cover | |
| @@MacSession | system lock screen: lock now, lock state | |

Quickshell.Networking, DesktopEntries (from application bundles) and
Quickshell.Services.Pam also work on macOS.

Permissions are granted to Quickshell.app. When running from a terminal, macOS asks on
behalf of the terminal application instead.
