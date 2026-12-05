#pragma once

#include <qdatetime.h>
#include <qfilesystemwatcher.h>
#include <qhash.h>
#include <qobject.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qtimer.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/doc.hpp"
#include "../core/model.hpp"

namespace qs::macos {

///! A notification delivered to Notification Center.
/// See @@MacNotifications.
class MacNotification: public QObject {
	Q_OBJECT;
	/// Unique id of the notification.
	Q_PROPERTY(QString id READ id CONSTANT);
	/// Bundle identifier of the sending application.
	Q_PROPERTY(QString appId READ appId CONSTANT);
	/// Display name of the sending application.
	Q_PROPERTY(QString appName READ appName CONSTANT);
	/// Path to the sending application. Usable as an icon with `Quickshell.iconPath(n.appIcon)`.
	Q_PROPERTY(QString appIcon READ appIcon CONSTANT);
	Q_PROPERTY(QString title READ title CONSTANT);
	Q_PROPERTY(QString subtitle READ subtitle CONSTANT);
	Q_PROPERTY(QString body READ body CONSTANT);
	/// When the notification was delivered.
	Q_PROPERTY(QDateTime time READ time CONSTANT);
	QML_ELEMENT;
	QML_UNCREATABLE("MacNotifications can only be obtained from MacNotifications");

public:
	explicit MacNotification(QObject* parent = nullptr): QObject(parent) {}

	[[nodiscard]] QString id() const { return this->mId; }
	[[nodiscard]] QString appId() const { return this->mAppId; }
	[[nodiscard]] QString appName() const { return this->mAppName; }
	[[nodiscard]] QString appIcon() const { return this->mAppIcon; }
	[[nodiscard]] QString title() const { return this->mTitle; }
	[[nodiscard]] QString subtitle() const { return this->mSubtitle; }
	[[nodiscard]] QString body() const { return this->mBody; }
	[[nodiscard]] QDateTime time() const { return this->mTime; }

	/// Opens the sending application.
	Q_INVOKABLE void activate() const;

	qint64 recordId = 0;
	QString mId;
	QString mAppId;
	QString mAppName;
	QString mAppIcon;
	QString mTitle;
	QString mSubtitle;
	QString mBody;
	QDateTime mTime;
};

///! Notifications delivered to Notification Center.
/// macOS does not let other applications replace Notification Center, so notifications are
/// read from its database as they arrive. The system keeps showing its own banners; turn
/// them off per application (or set the style to "None") in System Settings → Notifications
/// to show only your own.
///
/// Needs @@MacPermissions.fullDiskAccess.
///
/// ```qml
/// Connections {
///   target: MacNotifications
///   function onNotified(n) { popups.show(n.appName, n.title, n.body) }
/// }
/// ```
class MacNotifications: public QObject {
	Q_OBJECT;
	/// If the notification database can be read. False without Full Disk Access.
	Q_PROPERTY(bool available READ available NOTIFY availableChanged);
	/// Notifications currently in Notification Center, newest first.
	/// Notifications dismissed in Notification Center are removed.
	QSDOC_TYPE_OVERRIDE(ObjectModel<qs::macos::MacNotification>*);
	Q_PROPERTY(UntypedObjectModel* notifications READ notifications CONSTANT);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacNotifications* instance();
	static MacNotifications* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] bool available() const { return this->mDb != nullptr; }
	[[nodiscard]] ObjectModel<MacNotification>* notifications() { return &this->mNotifications; }

signals:
	/// Sent when a new notification arrives.
	void notified(qs::macos::MacNotification* notification);
	void availableChanged();

private slots:
	void sync();

private:
	explicit MacNotifications(QObject* parent = nullptr);
	bool open();

	void* mDb = nullptr; // sqlite3*
	QString mDbPath;
	bool mInitialSync = true;
	ObjectModel<MacNotification> mNotifications {this};
	QHash<qint64, MacNotification*> mByRecord;
	QFileSystemWatcher mWatcher;
	QTimer mDebounce;
	QTimer mFallback;
};

} // namespace qs::macos
