#include "lock.hpp"

#include <AppKit/AppKit.h>
#include <CoreGraphics/CoreGraphics.h>
#include <qguiapplication.h>
#include <qlogging.h>
#include <qqmlengine.h>
#include <qcursor.h>
#include <qquickwindow.h>
#include <qtimer.h>

#include "../core/qmlglobal.hpp"
#include "../core/qmlscreen.hpp"
#include "nativewindow.hpp"

namespace qs::macos {

namespace {

NSWindow* nativeWindow(QWindow* window) {
	if (window == nullptr || window->handle() == nullptr) return nil;
	auto* view = (__bridge NSView*) reinterpret_cast<void*>(window->winId()); // NOLINT
	return view.window;
}

constexpr NSApplicationPresentationOptions LOCKED_OPTIONS =
    NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar
    | NSApplicationPresentationDisableProcessSwitching | NSApplicationPresentationDisableForceQuit
    | NSApplicationPresentationDisableSessionTermination
    | NSApplicationPresentationDisableHideApplication | NSApplicationPresentationDisableAppleMenu;

} // namespace

MacSessionLockSurface::MacSessionLockSurface(QObject* parent): ProxyWindowBase(parent) {
	QObject::connect(
	    &this->eventFilter,
	    &MacPanelEventFilter::surfaceCreated,
	    this,
	    &MacSessionLockSurface::onSurfaceCreated
	);
}

void MacSessionLockSurface::connectWindow() {
	this->ProxyWindowBase::connectWindow();
	this->window->setFlags(Qt::Window | Qt::FramelessWindowHint | Qt::NoDropShadowWindowHint);
	this->window->installEventFilter(&this->eventFilter);
	this->updateGeometry();
	if (this->window->handle() != nullptr) this->onSurfaceCreated();
}

void MacSessionLockSurface::setScreen(QuickshellScreenInfo* screen) {
	this->ProxyWindowBase::setScreen(screen);

	auto* qscreen = screen != nullptr ? screen->screen : nullptr;
	if (qscreen == this->mTrackedScreen) return;
	if (this->mTrackedScreen) QObject::disconnect(this->mTrackedScreen, nullptr, this, nullptr);
	this->mTrackedScreen = qscreen;
	if (qscreen) {
		QObject::connect(qscreen, &QScreen::geometryChanged, this, &MacSessionLockSurface::updateGeometry);
	}
	this->updateGeometry();
}

void MacSessionLockSurface::updateGeometry() {
	if (this->window == nullptr || this->mTrackedScreen == nullptr) return;
	this->window->setGeometry(this->mTrackedScreen->geometry());
}

void MacSessionLockSurface::onSurfaceCreated() {
	this->updateGeometry();
	configureNativeWindow(
	    this->window,
	    {.level = CGShieldingWindowLevel(), .canBecomeKey = true}
	);

	if (auto* nswindow = nativeWindow(this->window)) {
		nswindow.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces
		                            | NSWindowCollectionBehaviorStationary
		                            | NSWindowCollectionBehaviorFullScreenAuxiliary
		                            | NSWindowCollectionBehaviorIgnoresCycle;
	}
}

MacSessionLock::MacSessionLock(QObject* parent): QObject(parent) {}

MacSessionLock::~MacSessionLock() {
	if (this->mLocked) this->unlock();
}

void MacSessionLock::setSurface(QQmlComponent* surface) {
	if (surface == this->mSurface) return;
	this->mSurface = surface;
	emit this->surfaceChanged();
	if (this->mLocked) {
		// Recreate the surfaces from the new component.
		for (auto* s: this->mSurfaces) s->deleteLater();
		this->mSurfaces.clear();
		this->syncScreens();
	}
}

void MacSessionLock::setLocked(bool locked) {
	if (locked == this->mLocked) return;
	if (locked) this->lock();
	else this->unlock();
}

void MacSessionLock::lock() {
	if (this->mSurface == nullptr) {
		qWarning() << "MacSessionLock.surface is not set. Not locking.";
		return;
	}

	this->mLocked = true;
	emit this->lockedChanged();

	this->syncScreens();
	QObject::connect(qGuiApp, &QGuiApplication::screenAdded, this, &MacSessionLock::syncScreens);
	QObject::connect(qGuiApp, &QGuiApplication::screenRemoved, this, &MacSessionLock::syncScreens);

	// Presentation options only apply while the application is active, so stay active.
	this->mPreviousOptions = NSApp.presentationOptions;
	[NSApp activateIgnoringOtherApps:YES];
	NSApp.presentationOptions = LOCKED_OPTIONS;

	auto observer = [NSNotificationCenter.defaultCenter
	    addObserverForName:NSApplicationDidResignActiveNotification
	                object:nil
	                 queue:NSOperationQueue.mainQueue
	            usingBlock:^(NSNotification* /*note*/) {
		            if (!this->mLocked) return;
		            [NSApp activateIgnoringOtherApps:YES];
		            NSApp.presentationOptions = LOCKED_OPTIONS;
	            }];
	this->mResignObserver = (__bridge_retained void*) observer;
}

void MacSessionLock::unlock() {
	this->mLocked = false;

	QObject::disconnect(qGuiApp, &QGuiApplication::screenAdded, this, &MacSessionLock::syncScreens);
	QObject::disconnect(qGuiApp, &QGuiApplication::screenRemoved, this, &MacSessionLock::syncScreens);

	if (this->mResignObserver != nullptr) {
		[NSNotificationCenter.defaultCenter removeObserver:(__bridge_transfer id) this->mResignObserver];
		this->mResignObserver = nullptr;
	}

	NSApp.presentationOptions = this->mPreviousOptions;

	for (auto* surface: this->mSurfaces) surface->deleteLater();
	this->mSurfaces.clear();

	// Hand activation back to whatever was in front before locking.
	[NSApp hide:nil];
	[NSApp unhideWithoutActivation];

	emit this->lockedChanged();
}

void MacSessionLock::syncScreens() {
	if (!this->mLocked) return;
	auto screens = QGuiApplication::screens();

	for (auto it = this->mSurfaces.begin(); it != this->mSurfaces.end();) {
		if (!screens.contains(it.key())) {
			it.value()->deleteLater();
			it = this->mSurfaces.erase(it);
		} else {
			++it;
		}
	}

	for (auto* screen: screens) {
		if (this->mSurfaces.contains(screen)) continue;

		auto* object = this->mSurface->create(QQmlEngine::contextForObject(this->mSurface));
		auto* surface = qobject_cast<MacSessionLockSurface*>(object);
		if (surface == nullptr) {
			qWarning() << "MacSessionLock.surface does not create a MacSessionLockSurface.";
			delete object;
			continue;
		}

		surface->setParent(this);
		surface->setScreen(QuickshellTracked::instance()->screenInfo(screen));
		surface->reload(nullptr);
		surface->setVisible(true);
		this->mSurfaces.insert(screen, surface);

		// The surface under the pointer gets keyboard focus, as that is the screen in use.
		if (screen == QGuiApplication::screenAt(QCursor::pos()) || screens.size() == 1) {
			QTimer::singleShot(0, surface, [surface] {
				if (auto* nswindow = nativeWindow(surface->backingWindow())) [nswindow makeKeyAndOrderFront:nil];
			});
		}
	}
}

} // namespace qs::macos
