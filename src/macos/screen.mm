#include "screen.hpp"

#include <AppKit/AppKit.h>
#include <CoreGraphics/CoreGraphics.h>
#include <array>
#include <qguiapplication.h>
#include <qlist.h>
#include <qscreen.h>
#include <qset.h>
#include <qtimer.h>

namespace qs::macos {

namespace {

// Notifies every MacScreen when the display configuration (arrangement, resolution,
// menu bar visibility, Dock size) changes.
class ScreenWatcher: public QObject {
	Q_OBJECT;

public:
	static ScreenWatcher* instance() {
		static auto* watcher = new ScreenWatcher(); // NOLINT
		return watcher;
	}

signals:
	void changed();

private:
	ScreenWatcher() {
		[NSNotificationCenter.defaultCenter
		    addObserverForName:NSApplicationDidChangeScreenParametersNotification
		                object:nil
		                 queue:NSOperationQueue.mainQueue
		            usingBlock:^(NSNotification* /*note*/) { emit this->changed(); }];
	}
};

// Tells which screens the menu bar is on. macOS sends nothing when an auto-hiding menu bar
// shows or hides, but the Window Server's menu bar window (one per screen) sits just above
// its screen and off screen while hidden, and slides down onto it when shown. So its frame
// is polled, while any MacScreen exists.
class MenuBarWatcher: public QObject {
	Q_OBJECT;

public:
	static MenuBarWatcher* instance() {
		static auto* watcher = new MenuBarWatcher(); // NOLINT
		return watcher;
	}

	void ref() {
		if (this->refs++ != 0) return;
		this->poll();
		this->timer.start();
	}

	void unref() {
		if (--this->refs == 0) this->timer.stop();
	}

	[[nodiscard]] bool shown(quint32 displayId) const { return this->mShown.contains(displayId); }

signals:
	void changed();

private:
	MenuBarWatcher() {
		this->timer.setInterval(50);
		QObject::connect(&this->timer, &QTimer::timeout, this, &MenuBarWatcher::poll);
	}

	// Window titles need screen recording access, so the menu bar windows are found by
	// their owner and level instead.
	void findWindows() {
		this->windows.clear();
		auto* all = static_cast<NSArray*>(
		    CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID))
		);
		auto level = CGWindowLevelForKey(kCGMainMenuWindowLevelKey);

		for (NSDictionary* window in all) {
			if ([window[(id) kCGWindowLayer] intValue] != level) continue;
			if (![window[(id) kCGWindowOwnerName] isEqualToString:@"Window Server"]) continue;
			this->windows.append([window[(id) kCGWindowNumber] unsignedIntValue]);
		}
	}

	NSArray* describeWindows() {
		if (this->windows.isEmpty()) return @[];

		QList<const void*> ids;
		for (auto number: this->windows) {
			ids.append(reinterpret_cast<const void*>(static_cast<uintptr_t>(number)));
		}

		auto* array = CFArrayCreate(nullptr, ids.data(), static_cast<CFIndex>(ids.size()), nullptr);
		auto* list = static_cast<NSArray*>(CFBridgingRelease(CGWindowListCreateDescriptionFromArray(array)));
		CFRelease(array);
		return list ?: @[];
	}

	void poll() {
		auto* list = this->describeWindows();

		// Windows come and go with displays. Looking again is costlier, so when there are
		// none to find it is done only every few seconds.
		auto stale = this->windows.isEmpty() || list.count != static_cast<NSUInteger>(this->windows.size());
		if (stale && this->sinceSearch++ >= 0) {
			this->findWindows();
			list = this->describeWindows();
			this->sinceSearch = this->windows.isEmpty() ? -40 : 0;
		}

		std::array<CGDirectDisplayID, 32> displays {};
		uint32_t displayCount = 0;
		CGGetActiveDisplayList(displays.size(), displays.data(), &displayCount);

		QSet<quint32> shown;
		for (NSDictionary* window in list) {
			if (![window[(id) kCGWindowIsOnscreen] boolValue]) continue;

			CGRect bounds;
			if (!CGRectMakeWithDictionaryRepresentation(
			        (__bridge CFDictionaryRef) window[(id) kCGWindowBounds],
			        &bounds
			    ))
			{
				continue;
			}

			for (uint32_t i = 0; i != displayCount; i++) {
				auto display = CGDisplayBounds(displays[i]);
				auto midX = CGRectGetMidX(bounds);
				if (midX < CGRectGetMinX(display) || midX >= CGRectGetMaxX(display)) continue;
				// Hidden, the window ends at the top edge of its screen.
				if (CGRectGetMinY(bounds) < CGRectGetMinY(display) - bounds.size.height - 1) continue;
				if (CGRectGetMaxY(bounds) <= CGRectGetMinY(display) + 0.5) continue;
				shown.insert(displays[i]);
			}
		}

		if (shown != this->mShown) {
			this->mShown = shown;
			emit this->changed();
		}
	}

	QTimer timer;
	qint32 refs = 0;
	qint32 sinceSearch = 0;
	QList<CGWindowID> windows;
	QSet<quint32> mShown;
};

NSScreen* findNSScreen(QScreen* screen) {
	if (screen == nullptr) return nil;

	// Qt's global coordinates have their origin at the top left of the primary screen,
	// while AppKit's are at the bottom left.
	auto primaryHeight = NSScreen.screens.firstObject.frame.size.height;
	auto geometry = screen->geometry();

	for (NSScreen* candidate in NSScreen.screens) {
		auto frame = candidate.frame;
		auto top = primaryHeight - (frame.origin.y + frame.size.height);
		if (qRound(frame.origin.x) == geometry.x() && qRound(top) == geometry.y()
		    && qRound(frame.size.width) == geometry.width()
		    && qRound(frame.size.height) == geometry.height())
		{
			return candidate;
		}
	}

	return nil;
}

} // namespace

MacScreen::MacScreen(QObject* parent): QObject(parent) {
	QObject::connect(ScreenWatcher::instance(), &ScreenWatcher::changed, this, &MacScreen::update);

	auto* menuBar = MenuBarWatcher::instance();
	QObject::connect(menuBar, &MenuBarWatcher::changed, this, &MacScreen::updateMenuBar);
	menuBar->ref();
}

MacScreen::~MacScreen() { MenuBarWatcher::instance()->unref(); }

void MacScreen::updateMenuBar() {
	auto shown = this->mDisplayId != 0 && MenuBarWatcher::instance()->shown(this->mDisplayId);
	if (shown == this->mMenuBarShown) return;
	this->mMenuBarShown = shown;
	emit this->menuBarShownChanged();
}

void MacScreen::setScreen(QuickshellScreenInfo* screen) {
	if (screen == this->mScreen) return;

	if (this->mScreen != nullptr) QObject::disconnect(this->mScreen, nullptr, this, nullptr);
	this->mScreen = screen;

	if (screen != nullptr) {
		QObject::connect(screen, &QuickshellScreenInfo::geometryChanged, this, &MacScreen::update);
	}

	emit this->screenChanged();
	this->update();
}

void MacScreen::update() {
	auto* nsscreen = findNSScreen(this->mScreen ? this->mScreen->screen : nullptr);

	QString uuid;
	quint32 displayId = 0;
	bool builtin = false;
	QRectF notch;
	qreal menuBarHeight = 0;
	QRectF visibleArea;

	if (nsscreen != nil) {
		displayId = [nsscreen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
		builtin = CGDisplayIsBuiltin(displayId);

		if (auto uuidRef = CGDisplayCreateUUIDFromDisplayID(displayId)) {
			auto* str = static_cast<NSString*>(CFBridgingRelease(CFUUIDCreateString(nullptr, uuidRef)));
			uuid = QString::fromNSString(str);
			CFRelease(uuidRef);
		}

		auto frame = nsscreen.frame;
		auto visible = nsscreen.visibleFrame;

		// Converted to top-left origin, relative to the screen.
		visibleArea = QRectF(
		    visible.origin.x - frame.origin.x,
		    (frame.origin.y + frame.size.height) - (visible.origin.y + visible.size.height),
		    visible.size.width,
		    visible.size.height
		);

		auto safeTop = nsscreen.safeAreaInsets.top;
		auto left = nsscreen.auxiliaryTopLeftArea;
		auto right = nsscreen.auxiliaryTopRightArea;

		if (safeTop > 0 && !NSIsEmptyRect(left) && !NSIsEmptyRect(right)) {
			auto notchLeft = NSMaxX(left) - frame.origin.x;
			auto notchRight = NSMinX(right) - frame.origin.x;
			notch = QRectF(notchLeft, 0, notchRight - notchLeft, safeTop);
		}

		// The menu bar is as tall as the notch on notched screens, and otherwise reported
		// by the system menu bar. It is reported even when the menu bar auto-hides.
		menuBarHeight = safeTop > 0 ? safeTop : NSApp.mainMenu.menuBarHeight;
		if (menuBarHeight <= 0) menuBarHeight = NSStatusBar.systemStatusBar.thickness;
	}

	auto changed = uuid != this->mUuid || displayId != this->mDisplayId || builtin != this->mBuiltin
	            || notch != this->mNotch || menuBarHeight != this->mMenuBarHeight
	            || visibleArea != this->mVisibleArea;

	this->mUuid = uuid;
	this->mDisplayId = displayId;
	this->mBuiltin = builtin;
	this->mNotch = notch;
	this->mMenuBarHeight = menuBarHeight;
	this->mVisibleArea = visibleArea;

	if (changed) emit this->infoChanged();
	this->updateMenuBar();
}

} // namespace qs::macos

#include "screen.moc"
