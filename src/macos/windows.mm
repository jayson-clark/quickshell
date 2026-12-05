#include "windows.hpp"

#include <AppKit/AppKit.h>
#include <ApplicationServices/ApplicationServices.h>
#include <qjsengine.h>
#include <qlist.h>

// Private but stable API, used by every macOS window manager to map AX windows to window ids.
extern "C" AXError _AXUIElementGetWindow(AXUIElementRef element, CGWindowID* out); // NOLINT

namespace qs::macos {

namespace {

constexpr int POLL_TRUSTED_MS = 2000;
constexpr int POLL_UNTRUSTED_MS = 1000;

void onAXEvent(AXObserverRef /*observer*/, AXUIElementRef /*element*/, CFStringRef /*name*/, void* /*data*/) {
	MacWindows::instance()->scheduleRefresh();
}

CGWindowID windowIdOf(AXUIElementRef window) {
	CGWindowID windowId = 0;
	if (window == nullptr || _AXUIElementGetWindow(window, &windowId) != kAXErrorSuccess) return 0;
	return windowId;
}

// The id of the frontmost app's focused window, via accessibility.
CGWindowID focusedWindowId(pid_t pid) {
	auto app = AXUIElementCreateApplication(pid);
	CFTypeRef window = nullptr;
	CGWindowID windowId = 0;

	if (AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, &window) == kAXErrorSuccess) {
		windowId = windowIdOf(static_cast<AXUIElementRef>(window));
		CFRelease(window);
	}

	CFRelease(app);
	return windowId;
}

} // namespace

void MacWindow::setTitle(const QString& title) {
	if (title == this->mTitle) return;
	this->mTitle = title;
	emit this->titleChanged();
}

void MacWindow::setGeometry(const QRect& geometry) {
	if (geometry == this->mGeometry) return;
	this->mGeometry = geometry;
	emit this->geometryChanged();
}

void MacWindow::setFocused(bool focused) {
	if (focused == this->mFocused) return;
	this->mFocused = focused;
	emit this->focusedChanged();
}

void MacWindow::activate() const {
	if (this->mApp == nullptr) return;

	auto* app = [NSRunningApplication runningApplicationWithProcessIdentifier:this->mApp->pid()];
	if (app == nil) return;
	if (app.hidden) [app unhide];

	if (AXIsProcessTrusted()) {
		auto appElement = AXUIElementCreateApplication(app.processIdentifier);
		CFArrayRef windows = nullptr;

		if (AXUIElementCopyAttributeValues(appElement, kAXWindowsAttribute, 0, 256, &windows) == kAXErrorSuccess) {
			for (CFIndex i = 0; i < CFArrayGetCount(windows); i++) {
				auto window = static_cast<AXUIElementRef>(CFArrayGetValueAtIndex(windows, i));
				if (windowIdOf(window) != this->mId) continue;

				AXUIElementSetAttributeValue(window, kAXMinimizedAttribute, kCFBooleanFalse);
				AXUIElementSetAttributeValue(window, kAXMainAttribute, kCFBooleanTrue);
				AXUIElementPerformAction(window, kAXRaiseAction);
				break;
			}

			CFRelease(windows);
		}

		CFRelease(appElement);
		[app activateWithOptions:0];
	} else {
		[app activateWithOptions:NSApplicationActivateAllWindows];
	}

	MacWindows::instance()->scheduleRefresh();
}

MacWindows* MacWindows::instance() {
	static auto* windows = [] {
		auto* windows = new MacWindows();
		QJSEngine::setObjectOwnership(windows, QJSEngine::CppOwnership);
		return windows;
	}();

	return windows;
}

MacWindows::MacWindows(QObject* parent): QObject(parent) {
	this->mObservers = (__bridge_retained void*) [NSMutableDictionary dictionary];

	this->mCoalesce.setSingleShot(true);
	this->mCoalesce.setInterval(16);
	QObject::connect(&this->mCoalesce, &QTimer::timeout, this, &MacWindows::refresh);

	// A safety net for changes nothing reports, and the only source of updates without
	// accessibility access. One window list read costs well under a millisecond.
	QObject::connect(&this->mPoll, &QTimer::timeout, this, &MacWindows::refresh);

	auto* apps = MacApps::instance();
	QObject::connect(apps->running(), &UntypedObjectModel::valuesChanged, this, [this] {
		this->observeApps();
		this->scheduleRefresh();
	});
	QObject::connect(apps, &MacApps::frontmostChanged, this, &MacWindows::scheduleRefresh);

	[NSWorkspace.sharedWorkspace.notificationCenter
	    addObserverForName:NSWorkspaceActiveSpaceDidChangeNotification
	                object:nil
	                 queue:NSOperationQueue.mainQueue
	            usingBlock:^(NSNotification* /*note*/) { this->scheduleRefresh(); }];

	this->observeApps();
	this->refresh();
}

void MacWindows::scheduleRefresh() {
	if (!this->mCoalesce.isActive()) this->mCoalesce.start();
}

// Keeps one accessibility observer per running application while accessibility is granted.
void MacWindows::observeApps() {
	auto* observers = (__bridge NSMutableDictionary*) this->mObservers;
	auto trusted = AXIsProcessTrusted();

	this->mPoll.setInterval(trusted ? POLL_TRUSTED_MS : POLL_UNTRUSTED_MS);
	if (!this->mPoll.isActive()) this->mPoll.start();

	auto alive = [NSMutableSet set];
	if (trusted) {
		for (auto* app: MacApps::instance()->running()->valueList()) [alive addObject:@(app->pid())];
	}

	for (NSNumber* pid in observers.allKeys) {
		if ([alive containsObject:pid]) continue;
		auto observer = (__bridge AXObserverRef) observers[pid];
		CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
		[observers removeObjectForKey:pid];
	}

	for (NSNumber* pid in alive) {
		if (observers[pid] != nil) continue;

		AXObserverRef observer = nullptr;
		if (AXObserverCreate(pid.intValue, &onAXEvent, &observer) != kAXErrorSuccess) continue;

		auto appElement = AXUIElementCreateApplication(pid.intValue);
		for (CFStringRef name: {
		         kAXWindowCreatedNotification,
		         kAXUIElementDestroyedNotification,
		         kAXWindowMovedNotification,
		         kAXWindowResizedNotification,
		         kAXWindowMiniaturizedNotification,
		         kAXWindowDeminiaturizedNotification,
		         kAXFocusedWindowChangedNotification,
		         kAXTitleChangedNotification,
		     })
		{
			AXObserverAddNotification(observer, appElement, name, nullptr);
		}
		CFRelease(appElement);

		CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopDefaultMode);
		observers[pid] = (__bridge_transfer id) observer;
	}
}

void MacWindows::refresh() {
	@autoreleasepool {
		// Accessibility may have been granted or revoked since the last refresh.
		auto* observers = (__bridge NSMutableDictionary*) this->mObservers;
		if (AXIsProcessTrusted() != (observers.count != 0 || MacApps::instance()->running()->valueList().isEmpty())) {
			this->observeApps();
		}

		auto* info = static_cast<NSArray*>(CFBridgingRelease(CGWindowListCopyWindowInfo(
		    kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
		    kCGNullWindowID
		)));

		auto* apps = MacApps::instance();
		auto* frontmost = apps->frontmost();
		CGWindowID focusedId = 0;
		if (frontmost != nullptr && AXIsProcessTrusted()) focusedId = focusedWindowId(frontmost->pid());

		auto list = QList<MacWindow*>();
		auto byId = QHash<quint32, MacWindow*>();

		for (NSDictionary* window in info) {
			if ([window[(id) kCGWindowLayer] intValue] != 0) continue;
			if ([window[(id) kCGWindowAlpha] doubleValue] <= 0) continue;

			auto* app = apps->byPid([window[(id) kCGWindowOwnerPID] intValue]);
			if (app == nullptr) continue;

			CGRect bounds {};
			CGRectMakeWithDictionaryRepresentation(
			    (__bridge CFDictionaryRef) window[(id) kCGWindowBounds],
			    &bounds
			);
			// Skips helper windows that are not really windows (e.g. 1px tracking windows).
			if (bounds.size.width < 20 || bounds.size.height < 20) continue;

			auto windowId = [window[(id) kCGWindowNumber] unsignedIntValue];
			auto* entry = this->mById.value(windowId);
			if (entry == nullptr) entry = new MacWindow(this, windowId, app);

			entry->setTitle(QString::fromNSString(window[(id) kCGWindowName] ?: @""));
			entry->setGeometry(QRect(
			    qRound(bounds.origin.x),
			    qRound(bounds.origin.y),
			    qRound(bounds.size.width),
			    qRound(bounds.size.height)
			));

			// Without accessibility, the frontmost app's topmost window is the best guess.
			if (focusedId == 0 && app == frontmost) focusedId = windowId;

			list.append(entry);
			byId.insert(windowId, entry);
		}

		MacWindow* focused = nullptr;
		for (auto* window: list) {
			window->setFocused(window->id() == focusedId);
			if (window->id() == focusedId) focused = window;
		}

		this->mWindows.diffUpdate(list);

		for (auto it = this->mById.begin(); it != this->mById.end(); ++it) {
			if (!byId.contains(it.key())) it.value()->deleteLater();
		}
		this->mById = byId;

		if (focused != this->mFocused) {
			this->mFocused = focused;
			emit this->focusedChanged();
		}
	}
}

} // namespace qs::macos
