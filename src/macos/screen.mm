#include "screen.hpp"

#include <AppKit/AppKit.h>
#include <CoreGraphics/CoreGraphics.h>
#include <qguiapplication.h>
#include <qscreen.h>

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
}

} // namespace qs::macos

#include "screen.moc"
