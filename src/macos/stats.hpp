#pragma once

#include <qobject.h>
#include <qqmlintegration.h>
#include <qqmlparserstatus.h>
#include <qtimer.h>
#include <qtmetamacros.h>
#include <qtypes.h>

namespace qs::macos {

///! System load and resource usage.
/// Samples while @@running is true, so it costs nothing while nothing shows it.
///
/// ```qml
/// MacSystemStats {
///   id: stats
///   running: panel.visible
/// }
/// Text { text: Math.round(stats.cpu * 100) + "% cpu" }
/// ```
class MacSystemStats
    : public QObject
    , public QQmlParserStatus {
	Q_OBJECT;
	Q_INTERFACES(QQmlParserStatus);
	/// If samples are being taken. Defaults to true.
	Q_PROPERTY(bool running READ running WRITE setRunning NOTIFY runningChanged);
	/// Milliseconds between samples. Defaults to 2000.
	Q_PROPERTY(int interval READ interval WRITE setInterval NOTIFY intervalChanged);
	/// Share of all CPU cores busy over the last interval, from 0 to 1.
	Q_PROPERTY(qreal cpu READ cpu NOTIFY sampled);
	/// Logical CPU cores.
	Q_PROPERTY(int cores READ cores CONSTANT);
	/// Load averages over 1, 5 and 15 minutes.
	Q_PROPERTY(QList<qreal> load READ load NOTIFY sampled);
	/// Installed memory in bytes.
	Q_PROPERTY(qreal memoryTotal READ memoryTotal CONSTANT);
	/// Memory in use in bytes, counted as Activity Monitor does (app, wired and compressed).
	Q_PROPERTY(qreal memoryUsed READ memoryUsed NOTIFY sampled);
	/// Swap in use in bytes.
	Q_PROPERTY(qreal swapUsed READ swapUsed NOTIFY sampled);
	/// Size and used space of the startup volume in bytes.
	Q_PROPERTY(qreal diskTotal READ diskTotal NOTIFY sampled);
	Q_PROPERTY(qreal diskUsed READ diskUsed NOTIFY sampled);
	/// Network throughput over all interfaces, in bytes per second.
	Q_PROPERTY(qreal netIn READ netIn NOTIFY sampled);
	Q_PROPERTY(qreal netOut READ netOut NOTIFY sampled);
	/// Seconds since boot.
	Q_PROPERTY(qint64 uptime READ uptime NOTIFY sampled);
	/// Thermal state: 0 nominal, 1 fair, 2 serious, 3 critical.
	Q_PROPERTY(int thermal READ thermal NOTIFY sampled);
	QML_ELEMENT;

public:
	explicit MacSystemStats(QObject* parent = nullptr);

	void classBegin() override {}
	void componentComplete() override;

	[[nodiscard]] bool running() const { return this->mRunning; }
	void setRunning(bool running);
	[[nodiscard]] int interval() const { return this->mTimer.interval(); }
	void setInterval(int interval);

	[[nodiscard]] qreal cpu() const { return this->mCpu; }
	[[nodiscard]] int cores() const { return this->mCores; }
	[[nodiscard]] QList<qreal> load() const { return this->mLoad; }
	[[nodiscard]] qreal memoryTotal() const { return this->mMemoryTotal; }
	[[nodiscard]] qreal memoryUsed() const { return this->mMemoryUsed; }
	[[nodiscard]] qreal swapUsed() const { return this->mSwapUsed; }
	[[nodiscard]] qreal diskTotal() const { return this->mDiskTotal; }
	[[nodiscard]] qreal diskUsed() const { return this->mDiskUsed; }
	[[nodiscard]] qreal netIn() const { return this->mNetIn; }
	[[nodiscard]] qreal netOut() const { return this->mNetOut; }
	[[nodiscard]] qint64 uptime() const { return this->mUptime; }
	[[nodiscard]] int thermal() const { return this->mThermal; }

	/// Takes a sample now.
	Q_INVOKABLE void sample();

signals:
	void runningChanged();
	void intervalChanged();
	void sampled();

private:
	void update();

	QTimer mTimer;
	bool mRunning = true;
	bool mComplete = false;

	quint64 mLastBusy = 0;
	quint64 mLastTotal = 0;
	quint64 mLastIn = 0;
	quint64 mLastOut = 0;
	qint64 mLastNetSample = 0;

	qreal mCpu = 0;
	int mCores = 0;
	QList<qreal> mLoad {0, 0, 0};
	qreal mMemoryTotal = 0;
	qreal mMemoryUsed = 0;
	qreal mSwapUsed = 0;
	qreal mDiskTotal = 0;
	qreal mDiskUsed = 0;
	qreal mNetIn = 0;
	qreal mNetOut = 0;
	qint64 mUptime = 0;
	int mThermal = 0;
};

} // namespace qs::macos
