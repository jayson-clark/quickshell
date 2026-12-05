#include "desktopentrymonitor.hpp"

#include <qdir.h>
#include <qfileinfo.h>
#include <qfilesystemwatcher.h>
#include <qobject.h>
#include <qstring.h>
#include <qtmetamacros.h>

#include "desktopentry.hpp"
#ifdef __APPLE__
#include "macapps.hpp"
#endif

namespace {
void addPathAndParents(QFileSystemWatcher& watcher, const QString& path) {
	watcher.addPath(path);

	auto p = QFileInfo(path).absolutePath();
	while (!p.isEmpty()) {
		watcher.addPath(p);
		const auto parent = QFileInfo(p).dir().absolutePath();
		if (parent == p) break;
		p = parent;
	}
}
} // namespace

DesktopEntryMonitor::DesktopEntryMonitor(QObject* parent): QObject(parent) {
	this->debounceTimer.setSingleShot(true);
	this->debounceTimer.setInterval(100);

	QObject::connect(
	    &this->watcher,
	    &QFileSystemWatcher::directoryChanged,
	    this,
	    &DesktopEntryMonitor::onDirectoryChanged
	);
	QObject::connect(
	    &this->debounceTimer,
	    &QTimer::timeout,
	    this,
	    &DesktopEntryMonitor::processChanges
	);

	this->startMonitoring();
}

void DesktopEntryMonitor::startMonitoring() {
	for (const auto& path: DesktopEntryManager::desktopPaths()) {
		if (!QDir(path).exists()) continue;
		addPathAndParents(this->watcher, path);
		this->scanAndWatch(path);
	}

#ifdef __APPLE__
	// Application folders are watched without descending into the bundles themselves.
	for (const auto& path: qs::macapps::applicationDirs()) {
		this->watcher.addPath(path);
		for (const auto& sub: QDir(path).entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot)) {
			if (sub.suffix() != "app") this->watcher.addPath(sub.absoluteFilePath());
		}
	}
#endif
}

void DesktopEntryMonitor::scanAndWatch(const QString& dirPath) {
	auto dir = QDir(dirPath);
	if (!dir.exists()) return;

	this->watcher.addPath(dirPath);

	auto subdirs = dir.entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks);
	for (const auto& subdir: subdirs) this->watcher.addPath(subdir.absoluteFilePath());
}

void DesktopEntryMonitor::onDirectoryChanged(const QString& /*path*/) {
	this->debounceTimer.start();
}

void DesktopEntryMonitor::processChanges() { emit this->desktopEntriesChanged(); }