#include "tray.hpp"
#include <algorithm>

#include <AppKit/AppKit.h>
#include <ApplicationServices/ApplicationServices.h>
#include <qjsengine.h>
#include <qdebug.h>
#include <qlist.h>

namespace qs::macos {

namespace {

QString axString(AXUIElementRef element, CFStringRef attribute) {
	CFTypeRef value = nullptr;
	if (AXUIElementCopyAttributeValue(element, attribute, &value) != kAXErrorSuccess) return QString();
	auto result = CFGetTypeID(value) == CFStringGetTypeID() ? QString::fromCFString(static_cast<CFStringRef>(value)) : QString();
	CFRelease(value);
	return result;
}

QRect axFrame(AXUIElementRef element) {
	CGPoint point {};
	CGSize size {};
	CFTypeRef value = nullptr;

	if (AXUIElementCopyAttributeValue(element, kAXPositionAttribute, &value) == kAXErrorSuccess) {
		AXValueGetValue(static_cast<AXValueRef>(value), static_cast<AXValueType>(kAXValueCGPointType), &point);
		CFRelease(value);
	}

	if (AXUIElementCopyAttributeValue(element, kAXSizeAttribute, &value) == kAXErrorSuccess) {
		AXValueGetValue(static_cast<AXValueRef>(value), static_cast<AXValueType>(kAXValueCGSizeType), &size);
		CFRelease(value);
	}

	return QRect(qRound(point.x), qRound(point.y), qRound(size.width), qRound(size.height));
}

// One menu bar extra as read on the scanning queue.
struct Found {
	QString id;
	QString appId;
	QString appName;
	QString icon;
	QString title;
	QString description;
	QString tooltip;
	QRect geometry;
	AXUIElementRef element; // retained
};

} // namespace

MacTrayItem::~MacTrayItem() {
	if (this->mElement != nullptr) CFRelease(this->mElement);
}

void MacTrayItem::update(const QString& title, const QString& description, const QString& tooltip, const QRect& geometry, void* element) {
	if (this->mElement != nullptr) CFRelease(this->mElement);
	this->mElement = element;

	if (title == this->mTitle && description == this->mDescription && tooltip == this->mTooltip
	    && geometry == this->mGeometry)
		return;

	this->mTitle = title;
	this->mDescription = description;
	this->mTooltip = tooltip;
	this->mGeometry = geometry;
	emit this->changed();
}

void MacTrayItem::activate() const {
	if (this->mElement == nullptr) return;
	auto element = static_cast<AXUIElementRef>(this->mElement);
	CFRetain(element);
	// Pressing blocks until the item's menu closes.
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
		AXUIElementPerformAction(element, kAXPressAction);
		CFRelease(element);
	});
}

MacSystemTray* MacSystemTray::instance() {
	static auto* tray = [] {
		auto* tray = new MacSystemTray();
		QJSEngine::setObjectOwnership(tray, QJSEngine::CppOwnership);
		return tray;
	}();

	return tray;
}

MacSystemTray::MacSystemTray(QObject* parent): QObject(parent) {
	// Menu bar extras have no change notifications to subscribe to.
	this->mPoll.setInterval(3000);
	QObject::connect(&this->mPoll, &QTimer::timeout, this, &MacSystemTray::scan);
	this->mPoll.start();

	auto* center = NSWorkspace.sharedWorkspace.notificationCenter;
	for (NSNotificationName name in @[NSWorkspaceDidLaunchApplicationNotification, NSWorkspaceDidTerminateApplicationNotification]) {
		[center addObserverForName:name
		                    object:nil
		                     queue:NSOperationQueue.mainQueue
		                usingBlock:^(NSNotification* /*note*/) {
			                // Give a launching app a moment to add its item.
			                QTimer::singleShot(500, this, &MacSystemTray::scan);
		                }];
	}

	this->scan();
}

void MacSystemTray::scan() {
	if (!AXIsProcessTrusted()) return;
	if (this->mScanning) {
		this->mRescan = true;
		return;
	}
	this->mScanning = true;

	// Reading other processes may block, so it happens off the main thread.
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		auto* found = new QList<Found>();
		auto self = NSRunningApplication.currentApplication.processIdentifier;

		for (NSRunningApplication* app in NSWorkspace.sharedWorkspace.runningApplications) {
			if (app.activationPolicy == NSApplicationActivationPolicyProhibited) continue;
			if (app.processIdentifier == self) continue;

			auto element = AXUIElementCreateApplication(app.processIdentifier);
			// A hung application must not stall the tray.
			AXUIElementSetMessagingTimeout(element, 0.25F);

			CFTypeRef bar = nullptr;
			auto barErr = AXUIElementCopyAttributeValue(element, CFSTR("AXExtrasMenuBar"), &bar);
			if (barErr == kAXErrorSuccess) {
				CFTypeRef childrenValue = nullptr;
				auto err = AXUIElementCopyAttributeValue(static_cast<AXUIElementRef>(bar), kAXChildrenAttribute, &childrenValue);
				if (err == kAXErrorSuccess) {
					auto children = static_cast<CFArrayRef>(childrenValue);
					auto appId = QString::fromNSString(app.bundleIdentifier ?: @"");
					auto appName = QString::fromNSString(app.localizedName ?: @"");
					auto icon = QString::fromNSString(app.bundleURL.path ?: @"");

					for (CFIndex i = 0; i < CFArrayGetCount(children); i++) {
						auto item = static_cast<AXUIElementRef>(CFArrayGetValueAtIndex(children, i));
						CFRetain(item);
						found->append({
						    .id = QString::number(app.processIdentifier) + ':' + QString::number(i),
						    .appId = appId,
						    .appName = appName,
						    .icon = icon,
						    .title = axString(item, kAXTitleAttribute),
						    .description = axString(item, kAXDescriptionAttribute),
						    .tooltip = axString(item, kAXHelpAttribute),
						    .geometry = axFrame(item),
						    .element = item,
						});
					}

					CFRelease(children);
				}
				CFRelease(bar);
			}

			CFRelease(element);
		}

		std::ranges::sort(*found, [](const Found& a, const Found& b) { return a.geometry.x() < b.geometry.x(); });

		dispatch_async(dispatch_get_main_queue(), ^{ MacSystemTray::instance()->apply(found); });
	});
}

void MacSystemTray::apply(void* snapshot) {
	auto* found = static_cast<QList<Found>*>(snapshot);
	auto list = QList<MacTrayItem*>();
	auto alive = QHash<QString, MacTrayItem*>();

	for (auto& f: *found) {
		auto* item = this->mById.value(f.id);
		if (item == nullptr) {
			item = new MacTrayItem(this);
			item->mId = f.id;
			item->mAppId = f.appId;
			item->mAppName = f.appName;
			item->mIcon = f.icon;
		}

		// Takes ownership of the element.
		item->update(f.title, f.description, f.tooltip, f.geometry, (void*) f.element);
		list.append(item);
		alive.insert(f.id, item);
	}

	delete found;

	this->mItems.diffUpdate(list);
	for (auto it = this->mById.begin(); it != this->mById.end(); ++it)
		if (!alive.contains(it.key())) it.value()->deleteLater();
	this->mById = alive;

	this->mScanning = false;
	if (this->mRescan) {
		this->mRescan = false;
		this->scan();
	}
}

} // namespace qs::macos
