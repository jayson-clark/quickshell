#pragma once

#include <qhash.h>
#include <qobject.h>
#include <qproperty.h>
#include <qtimer.h>
#include <qtmetamacros.h>

#include "../device.hpp"
#include "../enums.hpp"
#include "../qml.hpp"
#include "../wifi.hpp"
#include "../wired.hpp"

namespace qs::network {

// Network backend using the native macOS network stack:
// CoreWLAN for Wi-Fi, SystemConfiguration for interface state and Network.framework
// for connectivity. Everything is event driven, except scanning while a scanner is enabled.
//
// macOS only reveals Wi-Fi network names to applications allowed to use Location Services.
// Without that, the joined network is named "Wi-Fi" and scans return no names.
class MacNetworkBackend: public NetworkBackend {
	Q_OBJECT;

public:
	explicit MacNetworkBackend(QObject* parent = nullptr);
	~MacNetworkBackend() override;
	Q_DISABLE_COPY_MOVE(MacNetworkBackend);

	[[nodiscard]] bool isAvailable() const override { return true; }

	// Announces the devices found at construction. Call after connecting deviceAdded.
	void start();

	void setWifiEnabled(bool enabled);

	// Called from native callbacks on the main thread.
	void updateInterfaces();
	void updateWifi();
	void setConnectivity(NetworkConnectivity::Enum connectivity);

	Q_OBJECT_BINDABLE_PROPERTY(MacNetworkBackend, bool, bWifiEnabled);
	Q_OBJECT_BINDABLE_PROPERTY(MacNetworkBackend, bool, bWifiHardwareEnabled);
	Q_OBJECT_BINDABLE_PROPERTY_WITH_ARGS(MacNetworkBackend, NetworkConnectivity::Enum, bConnectivity, NetworkConnectivity::Unknown);

signals:
	void deviceAdded(NetworkDevice* device);
	void deviceRemoved(NetworkDevice* device);

private:
	struct WifiState {
		WifiDevice* device = nullptr;
		QHash<QString, WifiNetwork*> networks;
		QTimer* scanTimer = nullptr;
		bool scanning = false;
	};

	struct WiredState {
		WiredDevice* device = nullptr;
		Network* network = nullptr;
	};

	void addWifi(const QString& bsdName, const QString& hardwareAddress);
	void addWired(const QString& bsdName, const QString& displayName, const QString& hardwareAddress);
	void scan(const QString& bsdName);
	void applyScan(const QString& bsdName, void* results);
	WifiNetwork* wifiNetwork(WifiState& state, const QString& ssid);
	void connectWifi(const QString& bsdName, WifiNetwork* network, const QString& psk);

	QHash<QString, WifiState> mWifi;
	QHash<QString, WiredState> mWired;
	void* mStore = nullptr;    // SCDynamicStoreRef
	void* mMonitor = nullptr;  // nw_path_monitor_t
	void* mDelegate = nullptr; // CoreWLAN event delegate
	bool mStarted = false;
};

} // namespace qs::network
