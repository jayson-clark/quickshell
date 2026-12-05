#pragma once

#include <qobject.h>
#include <qqmlintegration.h>
#include <qtimer.h>
#include <qtmetamacros.h>

namespace qs::macos {

///! Privacy permissions granted to Quickshell.
/// Several macOS features are only available once the user allows them in
/// System Settings → Privacy & Security. Permissions belong to the Quickshell
/// executable (or app bundle), so a rebuilt unsigned binary has to be allowed again.
///
/// ```qml
/// Component.onCompleted: if (!MacPermissions.accessibility) MacPermissions.requestAccessibility()
/// ```
class MacPermissions: public QObject {
	Q_OBJECT;
	// clang-format off
	/// Needed to read the menu bar extras for the system tray, and to focus or move windows of other apps.
	Q_PROPERTY(bool accessibility READ accessibility NOTIFY changed);
	/// Needed to read window titles of other apps, and to capture the screen.
	Q_PROPERTY(bool screenRecording READ screenRecording NOTIFY changed);
	/// Needed to read delivered notifications.
	Q_PROPERTY(bool fullDiskAccess READ fullDiskAccess NOTIFY changed);
	// clang-format on
	QML_ELEMENT;
	QML_SINGLETON;

public:
	explicit MacPermissions(QObject* parent = nullptr);

	[[nodiscard]] bool accessibility() const { return this->mAccessibility; }
	[[nodiscard]] bool screenRecording() const { return this->mScreenRecording; }
	[[nodiscard]] bool fullDiskAccess() const { return this->mFullDiskAccess; }

	/// Shows the system prompt asking for accessibility access.
	Q_INVOKABLE void requestAccessibility();
	/// Shows the system prompt asking for screen recording access.
	Q_INVOKABLE void requestScreenRecording();
	/// Opens System Settings at the Full Disk Access list. There is no prompt for it.
	Q_INVOKABLE void requestFullDiskAccess();
	/// Checks all permissions again. Called automatically after a request.
	Q_INVOKABLE void refresh();

signals:
	void changed();

private:
	void watch();

	bool mAccessibility = false;
	bool mScreenRecording = false;
	bool mFullDiskAccess = false;
	QTimer mPoll;
	int mPollsLeft = 0;
};

} // namespace qs::macos
