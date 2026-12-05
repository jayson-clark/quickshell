#pragma once

#include <qhash.h>
#include <qjsengine.h>
#include <qobject.h>
#include <qqmlengine.h>
#include <qpointer.h>
#include <qqmlintegration.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/doc.hpp"
#include "../core/model.hpp"

namespace qs::macos {

///! A running application.
/// See @@MacApps.
class MacApp: public QObject {
	Q_OBJECT;
	/// The application's display name.
	Q_PROPERTY(QString name READ name CONSTANT);
	/// The bundle identifier, e.g. `com.apple.Safari`. Matches the id of its @@Quickshell.DesktopEntry.
	Q_PROPERTY(QString bundleId READ bundleId CONSTANT);
	/// Path to the application bundle. Usable as an icon with `Quickshell.iconPath(app.icon)`.
	Q_PROPERTY(QString icon READ bundlePath CONSTANT);
	Q_PROPERTY(qint32 pid READ pid CONSTANT);
	/// If the application is frontmost.
	Q_PROPERTY(bool active READ active NOTIFY activeChanged);
	/// If the application is hidden (Cmd+H).
	Q_PROPERTY(bool hidden READ hidden NOTIFY hiddenChanged);
	QML_ELEMENT;
	QML_UNCREATABLE("MacApps can only be obtained from MacApps");

public:
	explicit MacApp(QObject* parent, void* nsapp);
	~MacApp() override;
	Q_DISABLE_COPY_MOVE(MacApp);

	[[nodiscard]] QString name() const { return this->mName; }
	[[nodiscard]] QString bundleId() const { return this->mBundleId; }
	[[nodiscard]] QString bundlePath() const { return this->mBundlePath; }
	[[nodiscard]] qint32 pid() const { return this->mPid; }
	[[nodiscard]] bool active() const { return this->mActive; }
	[[nodiscard]] bool hidden() const { return this->mHidden; }

	/// Brings the application and all its windows to the front.
	Q_INVOKABLE void activate() const;
	Q_INVOKABLE void hide() const;
	Q_INVOKABLE void unhide() const;
	/// Asks the application to quit, as Cmd+Q would.
	Q_INVOKABLE void quit() const;

	void refresh();

signals:
	void activeChanged();
	void hiddenChanged();

private:
	void* mApp; // retained NSRunningApplication
	QString mName;
	QString mBundleId;
	QString mBundlePath;
	qint32 mPid;
	bool mActive = false;
	bool mHidden = false;
};

///! Running applications.
/// The applications that show in the Dock, kept up to date as they launch,
/// quit, activate and hide. Needs no permissions.
///
/// ```qml
/// Text { text: MacApps.frontmost?.name ?? "" }
/// ```
class MacApps: public QObject {
	Q_OBJECT;
	/// Running applications, in launch order.
	QSDOC_TYPE_OVERRIDE(ObjectModel<qs::macos::MacApp>*);
	Q_PROPERTY(UntypedObjectModel* running READ running CONSTANT);
	/// The frontmost application. Quickshell itself never is.
	Q_PROPERTY(qs::macos::MacApp* frontmost READ frontmost NOTIFY frontmostChanged);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacApps* instance();

	[[nodiscard]] ObjectModel<MacApp>* running() { return &this->mRunning; }
	[[nodiscard]] MacApp* frontmost() const { return this->mFrontmost; }

	/// Returns the running application with the given pid, or null.
	Q_INVOKABLE [[nodiscard]] qs::macos::MacApp* byPid(qint32 pid) const;
	/// Returns the running application with the given bundle id, or null.
	Q_INVOKABLE [[nodiscard]] qs::macos::MacApp* byBundleId(const QString& bundleId) const;

	static MacApps* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

signals:
	void frontmostChanged();

private:
	// Private, so QML uses create() rather than making its own instance per engine.
	explicit MacApps(QObject* parent = nullptr);

	void sync();
	void updateFrontmost();

	ObjectModel<MacApp> mRunning {this};
	QHash<qint32, MacApp*> mByPid;
	QPointer<MacApp> mFrontmost;
};

} // namespace qs::macos
