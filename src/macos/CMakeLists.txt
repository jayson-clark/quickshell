enable_language(OBJC)
add_subdirectory(mediaremote)

qt_add_library(quickshell-macos STATIC
	apps.mm
	audio.mm
	bluetooth.mm
	inputmask.mm
	lock.mm
	media.mm
	nativewindow.mm
	notifications.mm
	panel_window.mm
	permissions.mm
	power.mm
	screen.mm
	session.mm
	shortcut.mm
	stats.mm
	tray.mm
	windows.mm
)

qt_add_qml_module(quickshell-macos
	URI Quickshell.Macos
	VERSION 0.1
	DEPENDENCIES QtQuick
)

qs_add_module_deps_light(quickshell-macos quickshell-core quickshell-window)

install_qml_module(quickshell-macos)

add_library(quickshell-macos-init OBJECT init.mm)

set(QS_MACOS_FRAMEWORKS
	"-framework AppKit"
	"-framework ApplicationServices"
	"-framework AudioToolbox"
	"-framework Carbon"
	"-framework CoreAudio"
	"-framework CoreGraphics"
	"-framework IOBluetooth"
	"-framework IOKit"
	sqlite3
)

target_compile_options(quickshell-macos PRIVATE -fobjc-arc)
target_compile_options(quickshell-macos-init PRIVATE -fobjc-arc)

target_link_libraries(quickshell-macos PRIVATE Qt::Quick Qt::QuickPrivate ${QS_MACOS_FRAMEWORKS})
target_link_libraries(quickshell-macos-init PRIVATE Qt::Quick Qt::Qml ${QS_MACOS_FRAMEWORKS})

target_link_libraries(quickshell PRIVATE quickshell-macosplugin quickshell-macos-init)
