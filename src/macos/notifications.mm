#include "notifications.hpp"

#include <AppKit/AppKit.h>
#include <qdir.h>
#include <qfileinfo.h>
#include <qurl.h>
#include <ranges>
#include <qjsengine.h>
#include <qlist.h>
#include <qlogging.h>
#include <qloggingcategory.h>
#include <sqlite3.h>

#include "../core/logcat.hpp"

namespace qs::macos {

namespace {

QS_LOGGING_CATEGORY(logNotifications, "quickshell.macos.notifications", QtWarningMsg);

// Seconds between the Unix epoch and the Core Foundation epoch (2001-01-01).
constexpr double CF_EPOCH = 978307200.0;

struct AppInfo {
	QString name;
	QString path;
};

AppInfo appInfo(const QString& bundleId) {
	static QHash<QString, AppInfo> cache; // NOLINT
	if (auto it = cache.find(bundleId); it != cache.end()) return *it;

	auto info = AppInfo {.name = bundleId, .path = QString()};
	if (auto* url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundleId.toNSString()]) {
		info.path = QString::fromNSString(url.path);
		auto name = QString::fromNSString([NSFileManager.defaultManager displayNameAtPath:url.path]);
		if (name.endsWith(".app")) name.chop(4);
		info.name = name;
	}

	cache.insert(bundleId, info);
	return info;
}

QString str(id value) {
	return [value isKindOfClass:[NSString class]] ? QString::fromNSString(value) : QString();
}

} // namespace

void MacNotification::activate() const {
	auto* url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:this->mAppId.toNSString()];
	if (url == nil) return;
	[NSWorkspace.sharedWorkspace openApplicationAtURL:url
	                                    configuration:[NSWorkspaceOpenConfiguration configuration]
	                                completionHandler:nil];
}

MacNotifications* MacNotifications::instance() {
	static auto* notifications = [] {
		auto* notifications = new MacNotifications();
		QJSEngine::setObjectOwnership(notifications, QJSEngine::CppOwnership);
		return notifications;
	}();

	return notifications;
}

MacNotifications::MacNotifications(QObject* parent): QObject(parent) {
	this->mDbPath = QDir::homePath() + "/Library/Group Containers/group.com.apple.usernoted/db2/db";

	this->mDebounce.setSingleShot(true);
	this->mDebounce.setInterval(150);
	QObject::connect(&this->mDebounce, &QTimer::timeout, this, &MacNotifications::sync);

	// Notification Center writes through the write-ahead log, so watching it sees every change.
	QObject::connect(&this->mWatcher, &QFileSystemWatcher::fileChanged, this, [this](const QString& path) {
		// Files replaced by a checkpoint drop out of the watcher.
		if (!this->mWatcher.files().contains(path) && QFileInfo::exists(path)) this->mWatcher.addPath(path);
		this->mDebounce.start();
	});

	// Covers changes the watcher misses, and Full Disk Access being granted later.
	this->mFallback.setInterval(10000);
	QObject::connect(&this->mFallback, &QTimer::timeout, this, &MacNotifications::sync);
	this->mFallback.start();

	this->sync();
}

bool MacNotifications::open() {
	if (this->mDb != nullptr) return true;

	sqlite3* db = nullptr;
	auto uri = "file:" + QUrl::toPercentEncoding(this->mDbPath, "/") + "?mode=ro";
	auto flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX;

	if (sqlite3_open_v2(uri.constData(), &db, flags, nullptr) != SQLITE_OK
	    || sqlite3_exec(db, "select 1 from record limit 1", nullptr, nullptr, nullptr) != SQLITE_OK)
	{
		qCDebug(logNotifications) << "Cannot read the notification database:" << sqlite3_errmsg(db);
		sqlite3_close(db);
		return false;
	}

	this->mDb = db;
	for (const auto& file: {this->mDbPath, this->mDbPath + "-wal"}) {
		if (QFileInfo::exists(file)) this->mWatcher.addPath(file);
	}

	emit this->availableChanged();
	return true;
}

void MacNotifications::sync() {
	if (!this->open()) return;
	auto* db = static_cast<sqlite3*>(this->mDb);

	sqlite3_stmt* stmt = nullptr;
	auto* sql = "select rec_id, data, delivered_date from record order by rec_id desc limit 200";
	if (sqlite3_prepare_v2(db, sql, -1, &stmt, nullptr) != SQLITE_OK) {
		qCWarning(logNotifications) << "Could not query notifications:" << sqlite3_errmsg(db);
		return;
	}

	auto list = QList<MacNotification*>();
	auto alive = QHash<qint64, MacNotification*>();
	auto added = QList<MacNotification*>();

	while (sqlite3_step(stmt) == SQLITE_ROW) {
		auto recordId = sqlite3_column_int64(stmt, 0);

		auto* notification = this->mByRecord.value(recordId);
		if (notification == nullptr) {
			@autoreleasepool {
				auto* bytes = sqlite3_column_blob(stmt, 1);
				auto length = sqlite3_column_bytes(stmt, 1);
				if (bytes == nullptr || length <= 0) continue;

				auto* data = [NSData dataWithBytes:bytes length:static_cast<NSUInteger>(length)];
				NSDictionary* plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:nil error:nil];
				if (![plist isKindOfClass:[NSDictionary class]]) continue;
				NSDictionary* req = plist[@"req"];
				if (![req isKindOfClass:[NSDictionary class]]) continue;

				notification = new MacNotification(this);
				notification->recordId = recordId;
				notification->mAppId = str(plist[@"app"]);
				auto app = appInfo(notification->mAppId);
				notification->mAppName = app.name;
				notification->mAppIcon = app.path;
				notification->mTitle = str(req[@"titl"]);
				notification->mSubtitle = str(req[@"subt"]);
				notification->mBody = str(req[@"body"]);

				auto* uuid = static_cast<NSData*>(plist[@"uuid"]);
				notification->mId = [uuid isKindOfClass:[NSData class]]
				                      ? QString::fromLatin1(QByteArray::fromNSData(uuid).toHex())
				                      : QString::number(recordId);

				auto date = sqlite3_column_double(stmt, 2);
				if (date <= 0) date = [plist[@"date"] doubleValue];
				notification->mTime = QDateTime::fromMSecsSinceEpoch(static_cast<qint64>((date + CF_EPOCH) * 1000));
			}

			added.append(notification);
		}

		list.append(notification);
		alive.insert(recordId, notification);
	}

	sqlite3_finalize(stmt);

	this->mNotifications.diffUpdate(list);

	for (auto it = this->mByRecord.begin(); it != this->mByRecord.end(); ++it) {
		if (!alive.contains(it.key())) it.value()->deleteLater();
	}
	this->mByRecord = alive;

	// Those already present at startup are history, not news.
	if (!this->mInitialSync) {
		for (auto* notification: added | std::views::reverse) emit this->notified(notification);
	}
	this->mInitialSync = false;
}

} // namespace qs::macos
