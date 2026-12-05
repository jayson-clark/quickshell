#pragma once

#include <qhash.h>
#include <qobject.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qrect.h>
#include <qtimer.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/doc.hpp"
#include "../core/model.hpp"

namespace qs::macos {

///! An application's menu bar extra.
/// See @@MacSystemTray.
class MacTrayItem: public QObject {
	Q_OBJECT;
	/// Stable while the item exists.
	Q_PROPERTY(QString id READ id CONSTANT);
	/// Bundle identifier of the owning application.
	Q_PROPERTY(QString appId READ appId CONSTANT);
	/// Display name of the owning application.
	Q_PROPERTY(QString appName READ appName CONSTANT);
	/// Path to the owning application, usable as an icon with `Quickshell.iconPath(item.icon)`.
	/// macOS does not expose the images of menu bar extras, so this is the application's icon.
	Q_PROPERTY(QString icon READ icon CONSTANT);
	/// Text shown in the menu bar, for items that show text (e.g. a timer). Often empty.
	Q_PROPERTY(QString title READ title NOTIFY changed);
	/// Accessibility description of the item, e.g. "Battery".
	Q_PROPERTY(QString description READ description NOTIFY changed);
	/// Tooltip of the item.
	Q_PROPERTY(QString tooltip READ tooltip NOTIFY changed);
	/// Where the item is in the menu bar, in global coordinates.
	Q_PROPERTY(QRect geometry READ geometry NOTIFY changed);
	QML_ELEMENT;
	QML_UNCREATABLE("MacTrayItems can only be obtained from MacSystemTray");

public:
	explicit MacTrayItem(QObject* parent = nullptr): QObject(parent) {}
	~MacTrayItem() override;
	Q_DISABLE_COPY_MOVE(MacTrayItem);

	[[nodiscard]] QString id() const { return this->mId; }
	[[nodiscard]] QString appId() const { return this->mAppId; }
	[[nodiscard]] QString appName() const { return this->mAppName; }
	[[nodiscard]] QString icon() const { return this->mIcon; }
	[[nodiscard]] QString title() const { return this->mTitle; }
	[[nodiscard]] QString description() const { return this->mDescription; }
	[[nodiscard]] QString tooltip() const { return this->mTooltip; }
	[[nodiscard]] QRect geometry() const { return this->mGeometry; }

	/// Clicks the item, which usually opens its menu at its place in the menu bar.
	Q_INVOKABLE void activate() const;

	void update(const QString& title, const QString& description, const QString& tooltip, const QRect& geometry, void* element);

	QString mId;
	QString mAppId;
	QString mAppName;
	QString mIcon;

signals:
	void changed();

private:
	QString mTitle;
	QString mDescription;
	QString mTooltip;
	QRect mGeometry;
	void* mElement = nullptr; // retained AXUIElementRef
};

///! Menu bar extras of running applications.
/// The items applications put in the right side of the menu bar, as read through the
/// accessibility interface. Includes the system's own items (Control Center, Wi-Fi, …),
/// whose @@MacTrayItem.appId starts with `com.apple.`.
///
/// Needs @@MacPermissions.accessibility.
///
/// ```qml
/// Repeater {
///   model: MacSystemTray.items.values.filter(i => !i.appId.startsWith("com.apple."))
///   IconImage {
///     required property var modelData
///     source: Quickshell.iconPath(modelData.icon)
///     MouseArea { anchors.fill: parent; onClicked: modelData.activate() }
///   }
/// }
/// ```
class MacSystemTray: public QObject {
	Q_OBJECT;
	/// Menu bar extras, ordered as in the menu bar from left to right.
	QSDOC_TYPE_OVERRIDE(ObjectModel<qs::macos::MacTrayItem>*);
	Q_PROPERTY(UntypedObjectModel* items READ items CONSTANT);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacSystemTray* instance();
	static MacSystemTray* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] ObjectModel<MacTrayItem>* items() { return &this->mItems; }

	void apply(void* snapshot);

private:
	explicit MacSystemTray(QObject* parent = nullptr);
	void scan();

	ObjectModel<MacTrayItem> mItems {this};
	QHash<QString, MacTrayItem*> mById;
	QTimer mPoll;
	bool mScanning = false;
	bool mRescan = false;
};

} // namespace qs::macos
