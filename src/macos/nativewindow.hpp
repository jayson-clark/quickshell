#pragma once

class QWindow;

namespace qs::macos {

// Native window state that Quickshell owns instead of Qt.
//
// Qt's cocoa backend freely rewrites window levels (e.g. it lowers tool windows to the
// normal level whenever the application is inactive, which a shell almost always is) and
// constrains frames to stay below the menu bar. Shell surfaces need both pinned, so the
// NSWindow is moved onto a runtime subclass that defers those decisions to this config.
struct NativeWindowConfig {
	long level = 0;
	bool canBecomeKey = false;
	bool constrainToScreen = false;
};

// Applies the config to the window's NSWindow. Returns false if the window has no native
// window yet. Must be reapplied whenever Qt recreates the native window.
bool configureNativeWindow(QWindow* window, const NativeWindowConfig& config);

// Gives the window keyboard focus without activating the application.
void makeKeyWindow(QWindow* window);

} // namespace qs::macos
