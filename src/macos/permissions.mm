#include "permissions.hpp"
#include <fcntl.h>
#include <unistd.h>

#include <AppKit/AppKit.h>
#include <ApplicationServices/ApplicationServices.h>
#include <CoreGraphics/CoreGraphics.h>
#include <qdir.h>

namespace qs::macos {

namespace {

bool hasFullDiskAccess() {
	// The TCC database is only readable with Full Disk Access.
	auto path = QDir::homePath() + "/Library/Application Support/com.apple.TCC/TCC.db";
	auto fd = open(path.toLocal8Bit().constData(), O_RDONLY | O_CLOEXEC);
	if (fd == -1) return false;
	close(fd);
	return true;
}

void openSettings(NSString* anchor) {
	auto* url = [NSURL
	    URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:anchor]];
	[NSWorkspace.sharedWorkspace openURL:url];
}

} // namespace

MacPermissions::MacPermissions(QObject* parent): QObject(parent) {
	this->mPoll.setInterval(2000);
	QObject::connect(&this->mPoll, &QTimer::timeout, this, [this] {
		this->refresh();
		if (--this->mPollsLeft <= 0) this->mPoll.stop();
	});

	// Accessibility changes are announced; the others are only seen by checking again.
	[NSDistributedNotificationCenter.defaultCenter
	    addObserverForName:@"com.apple.accessibility.api"
	                object:nil
	                 queue:NSOperationQueue.mainQueue
	            usingBlock:^(NSNotification* /*note*/) {
		            // The trust state updates shortly after the notification.
		            QTimer::singleShot(250, this, &MacPermissions::refresh);
	            }];

	this->refresh();
}

void MacPermissions::refresh() {
	auto accessibility = AXIsProcessTrusted();
	auto screenRecording = CGPreflightScreenCaptureAccess();
	auto fullDiskAccess = hasFullDiskAccess();

	if (accessibility == this->mAccessibility && screenRecording == this->mScreenRecording
	    && fullDiskAccess == this->mFullDiskAccess)
		return;

	this->mAccessibility = accessibility;
	this->mScreenRecording = screenRecording;
	this->mFullDiskAccess = fullDiskAccess;
	emit this->changed();
}

// Checks for a while after a request, as the user is likely in System Settings.
void MacPermissions::watch() {
	this->mPollsLeft = 90;
	this->mPoll.start();
}

void MacPermissions::requestAccessibility() {
	NSDictionary* options = @{(__bridge NSString*) kAXTrustedCheckOptionPrompt: @YES};
	AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef) options);
	this->watch();
}

void MacPermissions::requestScreenRecording() {
	if (!CGRequestScreenCaptureAccess()) openSettings(@"Privacy_ScreenCapture");
	this->watch();
}

void MacPermissions::requestFullDiskAccess() {
	openSettings(@"Privacy_AllFiles");
	this->watch();
}

} // namespace qs::macos
