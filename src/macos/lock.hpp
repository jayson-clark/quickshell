#pragma once

#include <qhash.h>
#include <qobject.h>
#include <qpointer.h>
#include <qqmlcomponent.h>
#include <qqmlintegration.h>
#include <qscreen.h>
#include <qtmetamacros.h>

#include "../core/doc.hpp"
#include "../window/proxywindow.hpp"
#include "panel_window.hpp"

namespace qs::macos {

///! A lock screen surface covering one screen.
/// See @@MacSessionLock.
class MacSessionLockSurface: public ProxyWindowBase {
	Q_OBJECT;
	QML_ELEMENT;

public:
	explicit MacSessionLockSurface(QObject* parent = nullptr);

	void connectWindow() override;
	void setScreen(QuickshellScreenInfo* screen) override;

private slots:
	void onSurfaceCreated();
	void updateGeometry();

private:
	MacPanelEventFilter eventFilter;
	QPointer<QScreen> mTrackedScreen;
};

///! A lock screen over every screen.
/// Shows a @@MacSessionLockSurface on every screen, above every window, the menu bar
/// and notification banners, and stops the user from switching applications, force
/// quitting or logging out while locked.
///
/// ```qml
/// MacSessionLock {
///   id: lock
///   MacSessionLockSurface {
///     color: "black"
///     TextField { focus: true; onAccepted: lock.locked = false }
///   }
/// }
/// ```
///
/// > [!WARNING] This is not a security boundary. Applications cannot lock the macOS session:
/// > the system can still show its own UI above the lock, and a process crash ends it.
/// > Keep "Require password after screen saver begins or display is turned off" enabled
/// > in System Settings, and use the system lock (Ctrl+Cmd+Q) when it matters.
class MacSessionLock: public QObject {
	Q_OBJECT;
	/// If the lock is active. Setting it to false unlocks.
	Q_PROPERTY(bool locked READ locked WRITE setLocked NOTIFY lockedChanged);
	/// The surface created for each screen. Must be a @@MacSessionLockSurface.
	Q_PROPERTY(QQmlComponent* surface READ surface WRITE setSurface NOTIFY surfaceChanged);
	Q_CLASSINFO("DefaultProperty", "surface");
	QML_ELEMENT;

public:
	explicit MacSessionLock(QObject* parent = nullptr);
	~MacSessionLock() override;
	Q_DISABLE_COPY_MOVE(MacSessionLock);

	[[nodiscard]] bool locked() const { return this->mLocked; }
	void setLocked(bool locked);

	[[nodiscard]] QQmlComponent* surface() const { return this->mSurface; }
	void setSurface(QQmlComponent* surface);

signals:
	void lockedChanged();
	void surfaceChanged();

private slots:
	void syncScreens();

private:
	void lock();
	void unlock();

	bool mLocked = false;
	QQmlComponent* mSurface = nullptr;
	QHash<QScreen*, MacSessionLockSurface*> mSurfaces;
	unsigned long mPreviousOptions = 0;
	void* mResignObserver = nullptr;
};

} // namespace qs::macos
