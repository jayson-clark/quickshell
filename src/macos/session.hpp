#pragma once

#include <qobject.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qtmetamacros.h>

namespace qs::macos {

///! The login session: the system lock screen.
/// Unlike @@MacSessionLock, which draws a cover owned by Quickshell, this is the
/// lock screen of macOS itself, which no application can get past.
///
/// ```qml
/// GlobalShortcut {
///   sequence: "Cmd+Escape"
///   onReleased: MacSession.lock()
/// }
/// ```
class MacSession: public QObject {
	Q_OBJECT;
	/// If the system lock screen is up. Animations can pause while it is.
	Q_PROPERTY(bool locked READ locked NOTIFY lockedChanged);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacSession* instance();
	static MacSession* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] bool locked() const { return this->mLocked; }

	/// Shows the system lock screen at once, as Lock Screen in the Apple menu does.
	Q_INVOKABLE static void lock();

signals:
	void lockedChanged();

private:
	explicit MacSession(QObject* parent = nullptr);

	void setLocked(bool locked);

	bool mLocked = false;
};

} // namespace qs::macos
