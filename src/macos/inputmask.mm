#include "inputmask.hpp"

#include <AppKit/AppKit.h>
#include <qhash.h>
#include <qpointer.h>
#include <qwindow.h>

namespace qs::macos {

namespace {

struct MaskedWindow {
	QPointer<QWindow> window;
	QRegion region;
};

QHash<QWindow*, MaskedWindow>& masked() {
	static QHash<QWindow*, MaskedWindow> windows; // NOLINT
	return windows;
}

NSWindow* nativeWindow(QWindow* window) {
	if (window == nullptr || window->handle() == nullptr) return nil;
	auto* view = (__bridge NSView*) reinterpret_cast<void*>(window->winId()); // NOLINT
	return view.window;
}

void update() {
	// Never change hit testing mid drag, or a drag leaving the mask would be cut off.
	if (NSEvent.pressedMouseButtons != 0) return;

	auto mouse = NSEvent.mouseLocation;

	for (auto it = masked().begin(); it != masked().end();) {
		if (!it->window) {
			it = masked().erase(it);
			continue;
		}

		if (auto* nswindow = nativeWindow(it->window)) {
			auto frame = nswindow.frame;
			if (NSPointInRect(mouse, frame)) {
				// AppKit's origin is the bottom left; Qt's (and the mask's) is the top left.
				auto local = QPointF(mouse.x - frame.origin.x, NSMaxY(frame) - mouse.y).toPoint();
				auto ignore = !it->region.contains(local);
				if (nswindow.ignoresMouseEvents != ignore) nswindow.ignoresMouseEvents = ignore;
			}
		}

		++it;
	}
}

void ensureMonitors() {
	static bool installed = false;
	if (installed) return;
	installed = true;

	auto mask = NSEventMaskMouseMoved | NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp
	          | NSEventMaskOtherMouseUp | NSEventMaskScrollWheel;

	// Pointer movement over other applications, which is where it is while ignored.
	[NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:^(NSEvent* /*event*/) { update(); }];
	// Pointer movement over Quickshell's own windows.
	[NSEvent addLocalMonitorForEventsMatchingMask:mask
	                                      handler:^NSEvent*(NSEvent* event) {
		                                      update();
		                                      return event;
	                                      }];
}

} // namespace

bool applyInputMask(QWindow* window, const QRegion& region, bool hasMask) {
	if (window == nullptr) return true;

	// Qt's own mask would clip rendering; make sure none is left over.
	if (!window->mask().isEmpty()) window->setMask(QRegion());

	if (!hasMask) {
		masked().remove(window);
		if (auto* nswindow = nativeWindow(window)) nswindow.ignoresMouseEvents = NO;
		return true;
	}

	masked().insert(window, {.window = window, .region = region});
	ensureMonitors();

	// Apply right away for the current pointer position.
	if (auto* nswindow = nativeWindow(window)) {
		auto mouse = NSEvent.mouseLocation;
		auto frame = nswindow.frame;
		auto local = QPointF(mouse.x - frame.origin.x, NSMaxY(frame) - mouse.y).toPoint();
		nswindow.ignoresMouseEvents = !(NSPointInRect(mouse, frame) && region.contains(local));
	}

	return true;
}

} // namespace qs::macos
