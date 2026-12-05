#include "stats.hpp"
#include <array>
#include <cstdlib>

#include <Foundation/Foundation.h>
#include <ifaddrs.h>
#include <mach/mach.h>
#include <net/if.h>
#include <net/if_var.h>
#include <qdatetime.h>
#include <sys/mount.h>
#include <sys/sysctl.h>

namespace qs::macos {

MacSystemStats::MacSystemStats(QObject* parent): QObject(parent) {
	this->mTimer.setInterval(2000);
	QObject::connect(&this->mTimer, &QTimer::timeout, this, &MacSystemStats::sample);

	int cores = 0;
	size_t size = sizeof(cores);
	sysctlbyname("hw.logicalcpu", &cores, &size, nullptr, 0);
	this->mCores = cores;

	quint64 memory = 0;
	size = sizeof(memory);
	sysctlbyname("hw.memsize", &memory, &size, nullptr, 0);
	this->mMemoryTotal = static_cast<qreal>(memory);
}

void MacSystemStats::componentComplete() {
	this->mComplete = true;
	this->update();
}

void MacSystemStats::setRunning(bool running) {
	if (running == this->mRunning) return;
	this->mRunning = running;
	emit this->runningChanged();
	this->update();
}

void MacSystemStats::setInterval(int interval) {
	if (interval == this->mTimer.interval()) return;
	this->mTimer.setInterval(qMax(250, interval));
	emit this->intervalChanged();
}

void MacSystemStats::update() {
	if (!this->mComplete) return;
	if (this->mRunning) {
		// Rates need a baseline, so a fresh start samples twice in quick succession.
		this->sample();
		QTimer::singleShot(400, this, &MacSystemStats::sample);
		this->mTimer.start();
	} else {
		this->mTimer.stop();
	}
}

void MacSystemStats::sample() {
	// CPU: busy ticks over total ticks across all cores since the last sample.
	host_cpu_load_info_data_t cpu {};
	mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
	if (host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, reinterpret_cast<host_info_t>(&cpu), &count) == KERN_SUCCESS) {
		quint64 busy = cpu.cpu_ticks[CPU_STATE_USER] + cpu.cpu_ticks[CPU_STATE_SYSTEM] + cpu.cpu_ticks[CPU_STATE_NICE];
		quint64 total = busy + cpu.cpu_ticks[CPU_STATE_IDLE];
		if (this->mLastTotal != 0 && total > this->mLastTotal) {
			this->mCpu = static_cast<qreal>(busy - this->mLastBusy) / static_cast<qreal>(total - this->mLastTotal);
		}
		this->mLastBusy = busy;
		this->mLastTotal = total;
	}

	std::array<double, 3> load {};
	if (getloadavg(load.data(), 3) == 3) this->mLoad = {load[0], load[1], load[2]};

	// Memory: what Activity Monitor calls "Memory Used".
	vm_statistics64_data_t vm {};
	count = HOST_VM_INFO64_COUNT;
	if (host_statistics64(mach_host_self(), HOST_VM_INFO64, reinterpret_cast<host_info64_t>(&vm), &count) == KERN_SUCCESS) {
		vm_size_t page = 0;
		host_page_size(mach_host_self(), &page);
		auto app = static_cast<qreal>(vm.internal_page_count) - static_cast<qreal>(vm.purgeable_count);
		this->mMemoryUsed = (app + vm.wire_count + vm.compressor_page_count) * static_cast<qreal>(page);
	}

	xsw_usage swap {};
	size_t size = sizeof(swap);
	if (sysctlbyname("vm.swapusage", &swap, &size, nullptr, 0) == 0) this->mSwapUsed = static_cast<qreal>(swap.xsu_used);

	// The data volume holds user files; the read-only system volume would read as full.
	struct statfs fs {};
	if (statfs("/System/Volumes/Data", &fs) == 0 || statfs("/", &fs) == 0) {
		this->mDiskTotal = static_cast<qreal>(fs.f_blocks) * fs.f_bsize;
		this->mDiskUsed = static_cast<qreal>(fs.f_blocks - fs.f_bavail) * fs.f_bsize;
	}

	// Network: bytes over physical and VPN interfaces, excluding loopback.
	ifaddrs* addrs = nullptr;
	if (getifaddrs(&addrs) == 0) {
		quint64 in = 0;
		quint64 out = 0;
		for (auto* a = addrs; a != nullptr; a = a->ifa_next) {
			if (a->ifa_addr == nullptr || a->ifa_addr->sa_family != AF_LINK) continue;
			if ((a->ifa_flags & IFF_LOOPBACK) != 0 || a->ifa_data == nullptr) continue;
			auto* data = static_cast<if_data*>(a->ifa_data);
			in += data->ifi_ibytes;
			out += data->ifi_obytes;
		}
		freeifaddrs(addrs);

		auto now = QDateTime::currentMSecsSinceEpoch();
		if (this->mLastNetSample != 0 && now > this->mLastNetSample && in >= this->mLastIn && out >= this->mLastOut) {
			auto seconds = static_cast<qreal>(now - this->mLastNetSample) / 1000.0;
			this->mNetIn = static_cast<qreal>(in - this->mLastIn) / seconds;
			this->mNetOut = static_cast<qreal>(out - this->mLastOut) / seconds;
		}
		this->mLastIn = in;
		this->mLastOut = out;
		this->mLastNetSample = now;
	}

	timeval boot {};
	size = sizeof(boot);
	if (sysctlbyname("kern.boottime", &boot, &size, nullptr, 0) == 0) {
		this->mUptime = QDateTime::currentSecsSinceEpoch() - boot.tv_sec;
	}

	this->mThermal = static_cast<int>(NSProcessInfo.processInfo.thermalState);

	emit this->sampled();
}

} // namespace qs::macos
