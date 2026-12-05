#include "power.hpp"

#include <Foundation/Foundation.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <qjsengine.h>

namespace qs::macos {

MacPower* MacPower::instance() {
	static auto* power = [] {
		auto* power = new MacPower();
		QJSEngine::setObjectOwnership(power, QJSEngine::CppOwnership);
		return power;
	}();

	return power;
}

MacPower::MacPower(QObject* parent): QObject(parent) {
	auto source = IOPSNotificationCreateRunLoopSource([](void* /*context*/) { MacPower::instance()->update(); }, nullptr);
	if (source != nullptr) {
		CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
		CFRelease(source);
	}

	[NSNotificationCenter.defaultCenter addObserverForName:NSProcessInfoPowerStateDidChangeNotification
	                                                object:nil
	                                                 queue:NSOperationQueue.mainQueue
	                                            usingBlock:^(NSNotification* /*note*/) { this->update(); }];

	this->update();
}

void MacPower::update() {
	@autoreleasepool {
		bool hasBattery = false;
		bool onBattery = false;
		qreal percentage = 0;
		bool charging = false;
		bool charged = false;
		qint32 timeToEmpty = -1;
		qint32 timeToFull = -1;

		id info = CFBridgingRelease(IOPSCopyPowerSourcesInfo());
		auto* sources = static_cast<NSArray*>(CFBridgingRelease(IOPSCopyPowerSourcesList((__bridge CFTypeRef) info)));

		auto* providing = (__bridge NSString*) IOPSGetProvidingPowerSourceType((__bridge CFTypeRef) info);
		onBattery = [providing isEqualToString:@kIOPMBatteryPowerKey];

		for (id source in sources) {
			auto* desc = static_cast<NSDictionary*>(
			    (__bridge NSDictionary*) IOPSGetPowerSourceDescription((__bridge CFTypeRef) info, (__bridge CFTypeRef) source)
			);
			if (desc == nil) continue;
			if (![desc[@kIOPSTypeKey] isEqualToString:@kIOPSInternalBatteryType]) continue;
			if (![desc[@kIOPSIsPresentKey] boolValue]) continue;

			hasBattery = true;
			auto current = [desc[@kIOPSCurrentCapacityKey] doubleValue];
			auto max = [desc[@kIOPSMaxCapacityKey] doubleValue];
			percentage = max > 0 ? qBound(0.0, current / max, 1.0) : 0;
			charging = [desc[@kIOPSIsChargingKey] boolValue];
			charged = [desc[@kIOPSIsChargedKey] boolValue]
			       || ([desc[@kIOPSPowerSourceStateKey] isEqualToString:@kIOPSACPowerValue] && percentage >= 1.0 && !charging);

			// Minutes, or -1 while being calculated.
			auto empty = [desc[@kIOPSTimeToEmptyKey] intValue];
			auto full = [desc[@kIOPSTimeToFullChargeKey] intValue];
			timeToEmpty = onBattery && empty > 0 ? empty * 60 : -1;
			timeToFull = charging && full > 0 ? full * 60 : -1;
			break;
		}

		auto lowPowerMode = static_cast<bool>(NSProcessInfo.processInfo.lowPowerModeEnabled);

		if (hasBattery == this->mHasBattery && onBattery == this->mOnBattery && qFuzzyCompare(percentage + 1, this->mPercentage + 1)
		    && charging == this->mCharging && charged == this->mCharged && timeToEmpty == this->mTimeToEmpty
		    && timeToFull == this->mTimeToFull && lowPowerMode == this->mLowPowerMode)
			return;

		this->mHasBattery = hasBattery;
		this->mOnBattery = onBattery;
		this->mPercentage = percentage;
		this->mCharging = charging;
		this->mCharged = charged;
		this->mTimeToEmpty = timeToEmpty;
		this->mTimeToFull = timeToFull;
		this->mLowPowerMode = lowPowerMode;
		emit this->changed();
	}
}

} // namespace qs::macos
