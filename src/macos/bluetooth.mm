#include "bluetooth.hpp"

#include <IOBluetooth/IOBluetooth.h>
#include <qjsengine.h>
#include <qlist.h>

// Private IOBluetooth functions for the controller power switch, as used by blueutil.
// There is no public API to turn Bluetooth on or off.
extern "C" int IOBluetoothPreferenceGetControllerPowerState(); // NOLINT
extern "C" void IOBluetoothPreferenceSetControllerPowerState(int state); // NOLINT

@interface QSBluetoothObserver: NSObject
@end

@implementation QSBluetoothObserver
- (void)connected:(IOBluetoothUserNotification*)note device:(IOBluetoothDevice*)device {
	qs::macos::MacBluetooth::instance()->syncDevices();
}
- (void)disconnected:(IOBluetoothUserNotification*)note device:(IOBluetoothDevice*)device {
	qs::macos::MacBluetooth::instance()->syncDevices();
}
@end

namespace qs::macos {

namespace {

IOBluetoothDevice* ns(void* device) { return (__bridge IOBluetoothDevice*) device; }

QSBluetoothObserver* observer() {
	static auto* observer = [QSBluetoothObserver new];
	return observer;
}

} // namespace

MacBluetoothDevice::MacBluetoothDevice(QObject* parent, void* device)
    : QObject(parent)
    , mDevice((__bridge_retained void*) ns(device))
    , mAddress(QString::fromNSString(ns(device).addressString ?: @"")) {
	auto* note = [ns(device) registerForDisconnectNotification:observer() selector:@selector(disconnected:device:)];
	this->mDisconnectNotification = (__bridge_retained void*) note;

	this->refresh();
}

MacBluetoothDevice::~MacBluetoothDevice() {
	if (this->mDisconnectNotification) {
		[(__bridge_transfer IOBluetoothUserNotification*) this->mDisconnectNotification unregister];
	}
	CFBridgingRelease(this->mDevice);
}

void MacBluetoothDevice::refresh() {
	auto name = QString::fromNSString(ns(this->mDevice).name ?: ns(this->mDevice).addressString ?: @"");
	auto connected = static_cast<bool>(ns(this->mDevice).isConnected);

	if (name != this->mName) {
		this->mName = name;
		emit this->nameChanged();
	}

	if (connected != this->mConnected) {
		this->mConnected = connected;
		emit this->connectedChanged();
	}
}

void MacBluetoothDevice::connect() {
	auto* device = ns(this->mDevice);
	// Blocks while connecting; IOBluetooth runs it on its own thread.
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ [device openConnection]; });
}

void MacBluetoothDevice::disconnect() { [ns(this->mDevice) closeConnection]; }

MacBluetooth* MacBluetooth::instance() {
	static auto* bluetooth = [] {
		auto* bluetooth = new MacBluetooth();
		QJSEngine::setObjectOwnership(bluetooth, QJSEngine::CppOwnership);
		bluetooth->syncDevices();
		return bluetooth;
	}();

	return bluetooth;
}

MacBluetooth::MacBluetooth(QObject* parent): QObject(parent) {
	this->mAvailable = IOBluetoothHostController.defaultController != nil;
	if (!this->mAvailable) return;

	[IOBluetoothDevice registerForConnectNotifications:observer() selector:@selector(connected:device:)];

	// The power state has no change notification.
	this->mPowerPoll.setInterval(3000);
	QObject::connect(&this->mPowerPoll, &QTimer::timeout, this, &MacBluetooth::updatePower);
	this->mPowerPoll.start();
	this->updatePower();
}

void MacBluetooth::updatePower() {
	auto enabled = IOBluetoothPreferenceGetControllerPowerState() != 0;
	if (enabled == this->mEnabled) return;
	this->mEnabled = enabled;
	emit this->enabledChanged();
	this->syncDevices();
}

void MacBluetooth::setEnabled(bool enabled) {
	if (!this->mAvailable) return;
	IOBluetoothPreferenceSetControllerPowerState(enabled ? 1 : 0);
	this->updatePower();
}

void MacBluetooth::syncDevices() {
	if (!this->mAvailable) return;

	@autoreleasepool {
		auto list = QList<MacBluetoothDevice*>();
		auto alive = QHash<QString, MacBluetoothDevice*>();

		for (IOBluetoothDevice* device in IOBluetoothDevice.pairedDevices) {
			auto address = QString::fromNSString(device.addressString ?: @"");
			if (address.isEmpty()) continue;

			auto* entry = this->mByAddress.value(address);
			if (entry == nullptr) entry = new MacBluetoothDevice(this, (__bridge void*) device);
			else entry->refresh();

			list.append(entry);
			alive.insert(address, entry);
		}

		this->mDevices.diffUpdate(list);
		for (auto it = this->mByAddress.begin(); it != this->mByAddress.end(); ++it)
			if (!alive.contains(it.key())) it.value()->deleteLater();
		this->mByAddress = alive;
	}
}

} // namespace qs::macos
