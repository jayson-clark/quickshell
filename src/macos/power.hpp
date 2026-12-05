#pragma once

#include <qobject.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qtmetamacros.h>
#include <qtypes.h>

namespace qs::macos {

///! Battery and power source state.
/// Updates as the system reports changes; nothing is polled.
///
/// ```qml
/// Text {
///   visible: MacPower.hasBattery
///   text: Math.round(MacPower.percentage * 100) + "%" + (MacPower.charging ? " ⚡" : "")
/// }
/// ```
class MacPower: public QObject {
	Q_OBJECT;
	/// If the machine has an internal battery.
	Q_PROPERTY(bool hasBattery READ hasBattery NOTIFY changed);
	/// If the machine is running on battery power.
	Q_PROPERTY(bool onBattery READ onBattery NOTIFY changed);
	/// Battery charge from 0 to 1.
	Q_PROPERTY(qreal percentage READ percentage NOTIFY changed);
	/// If the battery is charging.
	Q_PROPERTY(bool charging READ charging NOTIFY changed);
	/// If the battery is full and connected to power.
	Q_PROPERTY(bool charged READ charged NOTIFY changed);
	/// Seconds until empty while discharging, or -1 if unknown (e.g. still being estimated).
	Q_PROPERTY(qint32 timeToEmpty READ timeToEmpty NOTIFY changed);
	/// Seconds until full while charging, or -1 if unknown.
	Q_PROPERTY(qint32 timeToFull READ timeToFull NOTIFY changed);
	/// If Low Power Mode is on.
	Q_PROPERTY(bool lowPowerMode READ lowPowerMode NOTIFY changed);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacPower* instance();
	static MacPower* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] bool hasBattery() const { return this->mHasBattery; }
	[[nodiscard]] bool onBattery() const { return this->mOnBattery; }
	[[nodiscard]] qreal percentage() const { return this->mPercentage; }
	[[nodiscard]] bool charging() const { return this->mCharging; }
	[[nodiscard]] bool charged() const { return this->mCharged; }
	[[nodiscard]] qint32 timeToEmpty() const { return this->mTimeToEmpty; }
	[[nodiscard]] qint32 timeToFull() const { return this->mTimeToFull; }
	[[nodiscard]] bool lowPowerMode() const { return this->mLowPowerMode; }

	void update();

signals:
	void changed();

private:
	explicit MacPower(QObject* parent = nullptr);

	bool mHasBattery = false;
	bool mOnBattery = false;
	qreal mPercentage = 0;
	bool mCharging = false;
	bool mCharged = false;
	qint32 mTimeToEmpty = -1;
	qint32 mTimeToFull = -1;
	bool mLowPowerMode = false;
};

} // namespace qs::macos
