#include "backend.hpp"

#include <CoreWLAN/CoreWLAN.h>
#include <Foundation/Foundation.h>
#include <Network/Network.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <dispatch/dispatch.h>
#include <qlogging.h>
#include <qloggingcategory.h>
#include <qpointer.h>

#include "../../core/logcat.hpp"
#include "../network.hpp"

using qs::network::MacNetworkBackend;

@interface QSWiFiEventDelegate: NSObject <CWEventDelegate>
@property(nonatomic, assign) MacNetworkBackend* backend;
@end

@implementation QSWiFiEventDelegate
// CoreWLAN delivers events on its own queue.
- (void)update {
	auto* backend = self.backend;
	dispatch_async(dispatch_get_main_queue(), ^{ backend->updateWifi(); });
}
- (void)powerStateDidChangeForWiFiInterfaceWithName:(NSString*)name { [self update]; }
- (void)ssidDidChangeForWiFiInterfaceWithName:(NSString*)name { [self update]; }
- (void)linkDidChangeForWiFiInterfaceWithName:(NSString*)name { [self update]; }
- (void)linkQualityDidChangeForWiFiInterfaceWithName:(NSString*)name
                                                rssi:(NSInteger)rssi
                                        transmitRate:(double)transmitRate {
	[self update];
}
@end

namespace qs::network {

namespace {

QS_LOGGING_CATEGORY(logMacNetwork, "quickshell.network.macos", QtWarningMsg);

// Scan results by SSID, for joining a network. Accessed on the main thread only.
NSMutableDictionary<NSString*, CWNetwork*>* scanResults() {
	static NSMutableDictionary* results = [NSMutableDictionary dictionary];
	return results;
}

qreal signalFromRssi(NSInteger rssi) {
	// -90 dBm is about unusable, -30 dBm is as good as it gets.
	return qBound(0.0, static_cast<qreal>(rssi + 90) / 60.0, 1.0);
}

WifiSecurityType::Enum securityOf(CWNetwork* network) {
	if ([network supportsSecurity:kCWSecurityWPA3Enterprise]) return WifiSecurityType::Wpa3SuiteB192;
	if ([network supportsSecurity:kCWSecurityWPA3Personal]) return WifiSecurityType::Sae;
	if ([network supportsSecurity:kCWSecurityWPA2Enterprise]) return WifiSecurityType::Wpa2Eap;
	if ([network supportsSecurity:kCWSecurityWPA2Personal]) return WifiSecurityType::Wpa2Psk;
	if ([network supportsSecurity:kCWSecurityWPAEnterprise]) return WifiSecurityType::WpaEap;
	if ([network supportsSecurity:kCWSecurityWPAPersonal]) return WifiSecurityType::WpaPsk;
	if ([network supportsSecurity:kCWSecurityDynamicWEP]) return WifiSecurityType::DynamicWep;
	if ([network supportsSecurity:kCWSecurityWEP]) return WifiSecurityType::StaticWep;
	if ([network supportsSecurity:kCWSecurityOWE]) return WifiSecurityType::Owe;
	if ([network supportsSecurity:kCWSecurityNone]) return WifiSecurityType::Open;
	return WifiSecurityType::Unknown;
}

WifiSecurityType::Enum securityOf(CWSecurity security) {
	switch (security) {
	case kCWSecurityNone: return WifiSecurityType::Open;
	case kCWSecurityWEP: return WifiSecurityType::StaticWep;
	case kCWSecurityDynamicWEP: return WifiSecurityType::DynamicWep;
	case kCWSecurityWPAPersonal:
	case kCWSecurityWPAPersonalMixed: return WifiSecurityType::WpaPsk;
	case kCWSecurityWPA2Personal:
	case kCWSecurityPersonal: return WifiSecurityType::Wpa2Psk;
	case kCWSecurityWPA3Personal:
	case kCWSecurityWPA3Transition: return WifiSecurityType::Sae;
	case kCWSecurityWPAEnterprise:
	case kCWSecurityWPAEnterpriseMixed: return WifiSecurityType::WpaEap;
	case kCWSecurityWPA2Enterprise:
	case kCWSecurityEnterprise: return WifiSecurityType::Wpa2Eap;
	case kCWSecurityWPA3Enterprise: return WifiSecurityType::Wpa3SuiteB192;
	case kCWSecurityOWE:
	case kCWSecurityOWETransition: return WifiSecurityType::Owe;
	default: return WifiSecurityType::Unknown;
	}
}

NSDictionary* storeValue(SCDynamicStoreRef store, NSString* key) {
	return static_cast<NSDictionary*>(CFBridgingRelease(SCDynamicStoreCopyValue(store, (__bridge CFStringRef) key)));
}

void onStoreChanged(SCDynamicStoreRef /*store*/, CFArrayRef /*keys*/, void* info) {
	static_cast<MacNetworkBackend*>(info)->updateInterfaces();
}

} // namespace

MacNetworkBackend::MacNetworkBackend(QObject* parent): NetworkBackend(parent) {
	@autoreleasepool {
		// Interface state from the dynamic store, which configd updates as links change.
		SCDynamicStoreContext context = {0, this, nullptr, nullptr, nullptr};
		auto store = SCDynamicStoreCreate(nullptr, CFSTR("quickshell"), &onStoreChanged, &context);
		if (store != nullptr) {
			NSArray* patterns = @[
				@"State:/Network/Interface/[^/]+/Link",
				@"State:/Network/Interface/[^/]+/IPv4",
				@"State:/Network/Interface/[^/]+/IPv6",
				@"State:/Network/Global/IPv4",
			];
			SCDynamicStoreSetNotificationKeys(store, nullptr, (__bridge CFArrayRef) patterns);
			auto source = SCDynamicStoreCreateRunLoopSource(nullptr, store, 0);
			CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
			CFRelease(source);
			this->mStore = const_cast<void*>(static_cast<const void*>(store)); // NOLINT
		}

		auto* interfaces = static_cast<NSArray*>(CFBridgingRelease(SCNetworkInterfaceCopyAll()));
		for (id item in interfaces) {
			auto interface = (__bridge SCNetworkInterfaceRef) item;
			auto* bsdName = (__bridge NSString*) SCNetworkInterfaceGetBSDName(interface);
			auto* type = (__bridge NSString*) SCNetworkInterfaceGetInterfaceType(interface);
			auto* displayName = (__bridge NSString*) SCNetworkInterfaceGetLocalizedDisplayName(interface);
			auto* hardware = (__bridge NSString*) SCNetworkInterfaceGetHardwareAddressString(interface);
			if (bsdName == nil) continue;

			auto name = QString::fromNSString(bsdName);
			auto address = QString::fromNSString(hardware ?: @"").toUpper();

			if ([type isEqualToString:(__bridge NSString*) kSCNetworkInterfaceTypeIEEE80211]) {
				this->addWifi(name, address);
			} else if ([type isEqualToString:(__bridge NSString*) kSCNetworkInterfaceTypeEthernet]) {
				// Thunderbolt ports are bridge members and never carry a connection themselves.
				if ([displayName hasPrefix:@"Thunderbolt"]) continue;
				this->addWired(name, QString::fromNSString(displayName ?: bsdName), address);
			}
		}

		if (!this->mWifi.isEmpty()) {
			auto* delegate = [QSWiFiEventDelegate new];
			delegate.backend = this;
			auto* client = CWWiFiClient.sharedWiFiClient;
			client.delegate = delegate;
			for (auto type: {CWEventTypePowerDidChange, CWEventTypeSSIDDidChange, CWEventTypeLinkDidChange, CWEventTypeLinkQualityDidChange}) {
				[client startMonitoringEventWithType:type error:nil];
			}
			this->mDelegate = (__bridge_retained void*) delegate;
		}

		// Whether the internet is reachable at all, over any interface.
		auto monitor = nw_path_monitor_create();
		nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
		nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
			switch (nw_path_get_status(path)) {
			case nw_path_status_satisfied: this->setConnectivity(NetworkConnectivity::Full); break;
			case nw_path_status_satisfiable: this->setConnectivity(NetworkConnectivity::Limited); break;
			case nw_path_status_unsatisfied: this->setConnectivity(NetworkConnectivity::None); break;
			default: this->setConnectivity(NetworkConnectivity::Unknown); break;
			}
		});
		nw_path_monitor_start(monitor);
		this->mMonitor = (__bridge_retained void*) monitor;

		this->updateInterfaces();
		this->updateWifi();
	}
}

MacNetworkBackend::~MacNetworkBackend() {
	if (this->mMonitor) nw_path_monitor_cancel((__bridge_transfer nw_path_monitor_t) this->mMonitor);
	if (this->mDelegate) CFBridgingRelease(this->mDelegate);
	if (this->mStore) CFRelease(static_cast<SCDynamicStoreRef>(this->mStore));
}

void MacNetworkBackend::start() {
	if (this->mStarted) return;
	this->mStarted = true;
	for (auto& wired: this->mWired) emit this->deviceAdded(wired.device);
	for (auto& wifi: this->mWifi) emit this->deviceAdded(wifi.device);
}

void MacNetworkBackend::setWifiEnabled(bool enabled) {
	for (const auto& name: this->mWifi.keys()) {
		NSError* error = nil;
		auto* interface = [CWWiFiClient.sharedWiFiClient interfaceWithName:name.toNSString()];
		if (![interface setPower:enabled error:&error]) {
			qCWarning(logMacNetwork) << "Could not turn Wi-Fi" << (enabled ? "on:" : "off:")
			                         << QString::fromNSString(error.localizedDescription ?: @"unknown error");
		}
	}
	this->updateWifi();
}

void MacNetworkBackend::setConnectivity(NetworkConnectivity::Enum connectivity) {
	this->bConnectivity = connectivity;
}

void MacNetworkBackend::addWired(const QString& bsdName, const QString& displayName, const QString& hardwareAddress) {
	auto* device = new WiredDevice(this);
	device->bindableName().setValue(bsdName);
	device->bindableAddress().setValue(hardwareAddress);

	auto* network = new Network(displayName, device, device);
	QObject::connect(network, &Network::requestDisconnect, this, [] {
		qCWarning(logMacNetwork) << "Wired connections cannot be disconnected on macOS.";
	});
	QObject::connect(network, &Network::requestForget, this, [] {
		qCWarning(logMacNetwork) << "Wired connections cannot be forgotten on macOS.";
	});
	QObject::connect(device, &NetworkDevice::requestDisconnect, this, [] {
		qCWarning(logMacNetwork) << "Wired devices cannot be disconnected on macOS.";
	});

	this->mWired.insert(bsdName, {.device = device, .network = network});
}

void MacNetworkBackend::addWifi(const QString& bsdName, const QString& hardwareAddress) {
	auto* device = new WifiDevice(this);
	device->bindableName().setValue(bsdName);
	device->bindableAddress().setValue(hardwareAddress);
	device->bindableMode().setValue(WifiDeviceMode::Station);
	device->bindableAutoconnect().setValue(true);

	auto* timer = new QTimer(device);
	timer->setInterval(10000);
	QObject::connect(timer, &QTimer::timeout, this, [this, bsdName] { this->scan(bsdName); });
	QObject::connect(device, &WifiDevice::scannerEnabledChanged, this, [this, bsdName, timer](bool enabled) {
		if (enabled) {
			timer->start();
			this->scan(bsdName);
		} else {
			timer->stop();
		}
	});

	QObject::connect(device, &NetworkDevice::requestDisconnect, this, [bsdName] {
		[[CWWiFiClient.sharedWiFiClient interfaceWithName:bsdName.toNSString()] disassociate];
	});

	this->mWifi.insert(bsdName, {.device = device, .scanTimer = timer});
}

void MacNetworkBackend::updateInterfaces() {
	@autoreleasepool {
		auto store = static_cast<SCDynamicStoreRef>(this->mStore);
		if (store == nullptr) return;

		for (auto it = this->mWired.begin(); it != this->mWired.end(); ++it) {
			auto* prefix = [@"State:/Network/Interface/" stringByAppendingString:it.key().toNSString()];
			auto* link = storeValue(store, [prefix stringByAppendingString:@"/Link"]);
			auto* ipv4 = storeValue(store, [prefix stringByAppendingString:@"/IPv4"]);
			auto* ipv6 = storeValue(store, [prefix stringByAppendingString:@"/IPv6"]);

			auto hasLink = [link[@"Active"] boolValue];
			auto hasAddress = [ipv4[@"Addresses"] count] > 0 || [ipv6[@"Addresses"] count] > 0;
			auto connected = hasLink && hasAddress;
			auto state = connected ? ConnectionState::Connected
			           : hasLink   ? ConnectionState::Connecting
			                       : ConnectionState::Disconnected;

			auto* device = it->device;
			device->bindableHasLink().setValue(hasLink);
			device->bindableConnected().setValue(connected);
			device->bindableState().setValue(state);

			auto* network = it->network;
			network->bindableConnected().setValue(connected);
			network->bindableState().setValue(state);
			network->bindableKnown().setValue(true);

			auto listed = device->networks()->valueList().contains(network);
			if (connected && !listed) device->networkAdded(network);
			else if (!connected && listed) device->networkRemoved(network);
		}
	}

	// An address change on Wi-Fi follows (re)joining a network.
	this->updateWifi();
}

WifiNetwork* MacNetworkBackend::wifiNetwork(WifiState& state, const QString& ssid) {
	if (auto* existing = state.networks.value(ssid)) return existing;

	auto* network = new WifiNetwork(ssid, state.device, state.device);
	auto bsdName = state.device->name();

	QObject::connect(network, &Network::requestConnect, this, [this, bsdName, network] {
		this->connectWifi(bsdName, network, QString());
	});
	QObject::connect(network, &WifiNetwork::requestConnectWithPsk, this, [this, bsdName, network](const QString& psk) {
		this->connectWifi(bsdName, network, psk);
	});
	QObject::connect(network, &Network::requestDisconnect, this, [bsdName] {
		[[CWWiFiClient.sharedWiFiClient interfaceWithName:bsdName.toNSString()] disassociate];
	});
	QObject::connect(network, &Network::requestForget, this, [] {
		qCWarning(logMacNetwork) << "Forgetting a network needs administrator rights on macOS; "
		                            "remove it in System Settings → Wi-Fi.";
	});

	state.networks.insert(ssid, network);
	state.device->networkAdded(network);
	return network;
}

void MacNetworkBackend::updateWifi() {
	@autoreleasepool {
		auto anyPowered = false;

		for (auto it = this->mWifi.begin(); it != this->mWifi.end(); ++it) {
			auto& state = it.value();
			auto* interface = [CWWiFiClient.sharedWiFiClient interfaceWithName:it.key().toNSString()];
			auto powered = interface != nil && interface.powerOn;
			anyPowered |= powered;

			auto associated = powered && interface.interfaceMode == kCWInterfaceModeStation && interface.wlanChannel != nil;
			// Network names need Location Services; fall back to a generic name.
			auto ssid = associated ? QString::fromNSString(interface.ssid ?: @"Wi-Fi") : QString();

			auto known = QSet<QString>();
			for (CWNetworkProfile* profile in interface.configuration.networkProfiles) {
				if (profile.ssid) known.insert(QString::fromNSString(profile.ssid));
			}

			WifiNetwork* current = nullptr;
			if (associated) {
				current = this->wifiNetwork(state, ssid);
				current->bindableSignalStrength().setValue(signalFromRssi(interface.rssiValue));
				current->bindableSecurity().setValue(securityOf(interface.security));
			}

			for (auto* network: state.networks) {
				auto connected = network == current;
				network->bindableConnected().setValue(connected);
				network->bindableKnown().setValue(connected || known.contains(network->name()));
				if (!network->bindableStateChanging().value()) {
					network->bindableState().setValue(connected ? ConnectionState::Connected : ConnectionState::Disconnected);
				}
			}

			// Without a scanner, only the joined network is listed.
			if (!state.device->scannerEnabled()) {
				for (auto nit = state.networks.begin(); nit != state.networks.end();) {
					if (nit.value() != current && !nit.value()->bindableStateChanging().value()) {
						state.device->networkRemoved(nit.value());
						nit.value()->deleteLater();
						nit = state.networks.erase(nit);
					} else {
						++nit;
					}
				}
			}

			state.device->bindableConnected().setValue(associated);
			state.device->bindableState().setValue(associated ? ConnectionState::Connected : ConnectionState::Disconnected);
		}

		this->bWifiEnabled = anyPowered;
		this->bWifiHardwareEnabled = !this->mWifi.isEmpty();
	}
}

void MacNetworkBackend::scan(const QString& bsdName) {
	auto it = this->mWifi.find(bsdName);
	if (it == this->mWifi.end() || it->scanning) return;
	it->scanning = true;

	auto* name = bsdName.toNSString();
	auto guard = QPointer(this);

	// Scanning blocks for a few seconds.
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		NSError* error = nil;
		auto* results = [[CWWiFiClient.sharedWiFiClient interfaceWithName:name] scanForNetworksWithName:nil error:&error];
		if (error != nil) qCDebug(logMacNetwork) << "Wi-Fi scan failed:" << QString::fromNSString(error.localizedDescription);

		dispatch_async(dispatch_get_main_queue(), ^{
			if (guard) guard->applyScan(bsdName, (__bridge void*) results);
		});
	});
}

void MacNetworkBackend::applyScan(const QString& bsdName, void* results) {
	auto it = this->mWifi.find(bsdName);
	if (it == this->mWifi.end()) return;
	auto& state = it.value();
	state.scanning = false;
	if (!state.device->scannerEnabled()) return;

	// The strongest access point of each network.
	auto* best = [NSMutableDictionary<NSString*, CWNetwork*> dictionary];
	for (CWNetwork* network in (__bridge NSSet*) results) {
		if (network.ssid.length == 0) continue;
		auto* seen = best[network.ssid];
		if (seen == nil || network.rssiValue > seen.rssiValue) best[network.ssid] = network;
	}

	[scanResults() addEntriesFromDictionary:best];

	for (NSString* ssid in best) {
		auto* network = this->wifiNetwork(state, QString::fromNSString(ssid));
		if (!network->bindableConnected().value()) {
			network->bindableSignalStrength().setValue(signalFromRssi(best[ssid].rssiValue));
		}
		network->bindableSecurity().setValue(securityOf(best[ssid]));
	}

	for (auto nit = state.networks.begin(); nit != state.networks.end();) {
		auto* network = nit.value();
		auto gone = best[nit.key().toNSString()] == nil && !network->bindableConnected().value()
		         && !network->bindableStateChanging().value();
		if (gone) {
			state.device->networkRemoved(network);
			network->deleteLater();
			nit = state.networks.erase(nit);
		} else {
			++nit;
		}
	}

	this->updateWifi();
}

void MacNetworkBackend::connectWifi(const QString& bsdName, WifiNetwork* network, const QString& psk) {
	auto* name = bsdName.toNSString();
	auto* ssid = network->name().toNSString();
	auto* password = psk.isEmpty() ? nil : psk.toNSString();
	auto* scanned = scanResults()[ssid];
	auto needsSecret = network->bindableSecurity().value() != WifiSecurityType::Open
	                && !network->bindableKnown().value();

	if (password == nil && needsSecret) {
		emit network->connectionFailed(ConnectionFailReason::NoSecrets);
		return;
	}

	network->bindableStateChanging().setValue(true);
	network->bindableState().setValue(ConnectionState::Connecting);

	auto guard = QPointer(network);
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		auto* interface = [CWWiFiClient.sharedWiFiClient interfaceWithName:name];
		auto* target = scanned;
		NSError* error = nil;

		if (target == nil) {
			target = [[interface scanForNetworksWithName:ssid error:&error] anyObject];
		}

		// For known networks the password comes from the system keychain.
		auto joined = target != nil && [interface associateToNetwork:target password:password error:&error];

		dispatch_async(dispatch_get_main_queue(), ^{
			if (!guard) return;
			guard->bindableStateChanging().setValue(false);

			if (!joined) {
				qCInfo(logMacNetwork) << "Could not join" << guard->name() << ':'
				                      << QString::fromNSString(error.localizedDescription ?: @"network not found");
				// A failure after supplying a password is almost always a wrong password.
				auto reason = password != nil && target != nil ? ConnectionFailReason::NoSecrets
				                                               : ConnectionFailReason::WifiClientFailed;
				emit guard->connectionFailed(reason);
			}

			this->updateWifi();
		});
	});
}

} // namespace qs::network
