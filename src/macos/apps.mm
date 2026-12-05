#include "apps.hpp"

#include <AppKit/AppKit.h>
#include <qjsengine.h>

namespace qs::macos {

namespace {

NSRunningApplication* ns(void* app) { return (__bridge NSRunningApplication*) app; }

bool listed(NSRunningApplication* app) {
	return app.activationPolicy == NSApplicationActivationPolicyRegular && !app.terminated
	    && app.processIdentifier != NSRunningApplication.currentApplication.processIdentifier;
}

} // namespace

MacApp::MacApp(QObject* parent, void* nsapp)
    : QObject(parent)
    , mApp((__bridge_retained void*) ns(nsapp))
    , mName(QString::fromNSString(ns(nsapp).localizedName ?: @""))
    , mBundleId(QString::fromNSString(ns(nsapp).bundleIdentifier ?: @""))
    , mBundlePath(QString::fromNSString(ns(nsapp).bundleURL.path ?: @""))
    , mPid(ns(nsapp).processIdentifier) {
	this->refresh();
}

MacApp::~MacApp() { CFBridgingRelease(this->mApp); }

void MacApp::refresh() {
	auto active = static_cast<bool>(ns(this->mApp).active);
	auto hidden = static_cast<bool>(ns(this->mApp).hidden);

	if (active != this->mActive) {
		this->mActive = active;
		emit this->activeChanged();
	}

	if (hidden != this->mHidden) {
		this->mHidden = hidden;
		emit this->hiddenChanged();
	}
}

void MacApp::activate() const {
	auto* app = ns(this->mApp);
	if (app.hidden) [app unhide];
	[app activateWithOptions:NSApplicationActivateAllWindows];
}

void MacApp::hide() const { [ns(this->mApp) hide]; }
void MacApp::unhide() const { [ns(this->mApp) unhide]; }
void MacApp::quit() const { [ns(this->mApp) terminate]; }

MacApps* MacApps::instance() {
	static auto* apps = [] {
		auto* apps = new MacApps();
		QJSEngine::setObjectOwnership(apps, QJSEngine::CppOwnership);
		return apps;
	}();

	return apps;
}

MacApps::MacApps(QObject* parent): QObject(parent) {
	auto* center = NSWorkspace.sharedWorkspace.notificationCenter;

	for (NSNotificationName name in @[
	         NSWorkspaceDidLaunchApplicationNotification,
	         NSWorkspaceDidTerminateApplicationNotification,
	     ])
	{
		[center addObserverForName:name
		                    object:nil
		                     queue:NSOperationQueue.mainQueue
		                usingBlock:^(NSNotification* /*note*/) { this->sync(); }];
	}

	for (NSNotificationName name in @[
	         NSWorkspaceDidActivateApplicationNotification,
	         NSWorkspaceDidDeactivateApplicationNotification,
	         NSWorkspaceDidHideApplicationNotification,
	         NSWorkspaceDidUnhideApplicationNotification,
	     ])
	{
		[center addObserverForName:name
		                    object:nil
		                     queue:NSOperationQueue.mainQueue
		                usingBlock:^(NSNotification* note) {
			                auto* app = static_cast<NSRunningApplication*>(note.userInfo[NSWorkspaceApplicationKey]);
			                if (auto* entry = this->mByPid.value(app.processIdentifier)) entry->refresh();
			                // An app may become a regular app after launching.
			                else if (listed(app)) this->sync();
			                this->updateFrontmost();
		                }];
	}

	this->sync();
}

void MacApps::sync() {
	@autoreleasepool {
		auto alive = QHash<qint32, MacApp*>();

		for (NSRunningApplication* app in NSWorkspace.sharedWorkspace.runningApplications) {
			if (!listed(app)) continue;

			auto pid = app.processIdentifier;
			auto* entry = this->mByPid.value(pid);
			if (entry == nullptr) {
				entry = new MacApp(this, (__bridge void*) app);
				this->mRunning.insertObject(entry);
			}

			alive.insert(pid, entry);
		}

		for (auto it = this->mByPid.begin(); it != this->mByPid.end(); ++it) {
			if (!alive.contains(it.key())) {
				this->mRunning.removeObject(it.value());
				it.value()->deleteLater();
			}
		}

		this->mByPid = alive;
		this->updateFrontmost();
	}
}

void MacApps::updateFrontmost() {
	auto* front = NSWorkspace.sharedWorkspace.frontmostApplication;
	auto* entry = front ? this->mByPid.value(front.processIdentifier) : nullptr;

	if (entry != this->mFrontmost) {
		this->mFrontmost = entry;
		emit this->frontmostChanged();
	}
}

MacApp* MacApps::byPid(qint32 pid) const { return this->mByPid.value(pid); }

MacApp* MacApps::byBundleId(const QString& bundleId) const {
	for (auto* app: this->mRunning.valueList())
		if (app->bundleId() == bundleId) return app;
	return nullptr;
}

} // namespace qs::macos
