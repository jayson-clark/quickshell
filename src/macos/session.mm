#include "session.hpp"

#include <CoreGraphics/CoreGraphics.h>
#include <Foundation/Foundation.h>
#include <dlfcn.h>
#include <qjsengine.h>
#include <qlogging.h>
#include <qloggingcategory.h>
#include <qprocess.h>

namespace qs::macos {

namespace {
Q_LOGGING_CATEGORY(logSession, "quickshell.macos.session", QtWarningMsg);

bool screenIsLocked() {
	NSDictionary* session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
	return [session[@"CGSSessionScreenIsLocked"] boolValue];
}
} // namespace

MacSession* MacSession::instance() {
	static auto* session = [] {
		auto* session = new MacSession();
		QJSEngine::setObjectOwnership(session, QJSEngine::CppOwnership);
		return session;
	}();

	return session;
}

MacSession::MacSession(QObject* parent): QObject(parent), mLocked(screenIsLocked()) {
	auto* center = NSDistributedNotificationCenter.defaultCenter;

	[center addObserverForName:@"com.apple.screenIsLocked"
	                    object:nil
	                     queue:NSOperationQueue.mainQueue
	                usingBlock:^(NSNotification* /*note*/) { this->setLocked(true); }];

	[center addObserverForName:@"com.apple.screenIsUnlocked"
	                    object:nil
	                     queue:NSOperationQueue.mainQueue
	                usingBlock:^(NSNotification* /*note*/) { this->setLocked(false); }];
}

void MacSession::setLocked(bool locked) {
	if (locked == this->mLocked) return;
	this->mLocked = locked;
	emit this->lockedChanged();
}

void MacSession::lock() {
	// What Lock Screen in the Apple menu calls. It has no public equivalent.
	using LockFn = int (*)();
	static auto lockNow = [] {
		void* login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY);
		return login != nullptr ? reinterpret_cast<LockFn>(dlsym(login, "SACLockScreenImmediate")) : nullptr;
	}();

	if (lockNow != nullptr) {
		lockNow();
		return;
	}

	// Locks only when a password is required right after the display sleeps.
	qCWarning(logSession) << "System lock is unavailable; sleeping the display instead";
	QProcess::startDetached("/usr/bin/pmset", {"displaysleepnow"});
}

} // namespace qs::macos
