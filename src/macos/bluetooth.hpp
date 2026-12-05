#pragma once

#include <qhash.h>
#include <qobject.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qtimer.h>
#include <qtmetamacros.h>

#include "../core/doc.hpp"
#include "../core/model.hpp"

namespace qs::macos {

///! A paired Bluetooth device.
/// See @@MacBluetooth.
class MacBluetoothDevice: public QObject {
	Q_OBJECT;
	/// The device address, e.g. `a4-83-e7-12-34-56`.
	Q_PROPERTY(QString address READ address CONSTANT);
	Q_PROPERTY(QString name READ name NOTIFY nameChanged);
	Q_PROPERTY(bool connected READ connected NOTIFY connectedChanged);
	QML_ELEMENT;
	QML_UNCREATABLE("MacBluetoothDevices can only be obtained from MacBluetooth");

public:
	MacBluetoothDevice(QObject* parent, void* device);
	~MacBluetoothDevice() override;
	Q_DISABLE_COPY_MOVE(MacBluetoothDevice);

	[[nodiscard]] QString address() const { return this->mAddress; }
	[[nodiscard]] QString name() const { return this->mName; }
	[[nodiscard]] bool connected() const { return this->mConnected; }

	/// Connects to the device.
	Q_INVOKABLE void connect();
	/// Disconnects from the device.
	Q_INVOKABLE void disconnect();

	void refresh();

signals:
	void nameChanged();
	void connectedChanged();

private:
	void* mDevice; // retained IOBluetoothDevice
	void* mDisconnectNotification = nullptr;
	QString mAddress;
	QString mName;
	bool mConnected = false;
};

///! Bluetooth state and paired devices.
/// Connection changes are reported as they happen.
///
/// ```qml
/// Text {
///   visible: MacBluetooth.enabled
///   text: MacBluetooth.devices.values.filter(d => d.connected).map(d => d.name).join(", ")
/// }
/// ```
class MacBluetooth: public QObject {
	Q_OBJECT;
	/// If the machine has a Bluetooth controller.
	Q_PROPERTY(bool available READ available CONSTANT);
	/// If Bluetooth is turned on. Writable.
	Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged);
	/// Paired devices.
	QSDOC_TYPE_OVERRIDE(ObjectModel<qs::macos::MacBluetoothDevice>*);
	Q_PROPERTY(UntypedObjectModel* devices READ devices CONSTANT);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacBluetooth* instance();
	static MacBluetooth* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] bool available() const { return this->mAvailable; }
	[[nodiscard]] bool enabled() const { return this->mEnabled; }
	void setEnabled(bool enabled);
	[[nodiscard]] ObjectModel<MacBluetoothDevice>* devices() { return &this->mDevices; }

	void syncDevices();
	void updatePower();

signals:
	void enabledChanged();

private:
	explicit MacBluetooth(QObject* parent = nullptr);

	bool mAvailable = false;
	bool mEnabled = false;
	ObjectModel<MacBluetoothDevice> mDevices {this};
	QHash<QString, MacBluetoothDevice*> mByAddress;
	QTimer mPowerPoll;
};

} // namespace qs::macos
