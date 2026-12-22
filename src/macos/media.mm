#include "media.hpp"
#include <array>
#include <climits>

#include <AppKit/AppKit.h>
#include <mach-o/dyld.h>
#include <qdatetime.h>
#include <qdir.h>
#include <qfileinfo.h>
#include <qjsondocument.h>
#include <qjsonobject.h>
#include <qjsengine.h>
#include <qlogging.h>
#include <qloggingcategory.h>

#include "../core/logcat.hpp"

namespace qs::macos {

namespace {

QS_LOGGING_CATEGORY(logMedia, "quickshell.macos.media", QtWarningMsg);

constexpr auto HELPER_NAME = "libquickshell-mediaremote.dylib";

// Loads the helper library into perl and runs its entry point, which never returns.
constexpr auto PERL_LOADER =
    "use DynaLoader;"
    "my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();"
    "my $sym = DynaLoader::dl_find_symbol($lib, 'qs_mediaremote_main') or die DynaLoader::dl_error();"
    "DynaLoader::dl_install_xsub('main::run', $sym);"
    "main::run();";

QString findHelper() {
	if (auto path = qEnvironmentVariable("QS_MEDIAREMOTE_HELPER"); !path.isEmpty()) return path;

	std::array<char, PATH_MAX> exe {};
	uint32_t size = exe.size();
	if (_NSGetExecutablePath(exe.data(), &size) != 0) return QString();
	auto dir = QFileInfo(QString::fromLocal8Bit(exe.data())).canonicalFilePath();
	dir = QFileInfo(dir).absolutePath();

	for (const auto& candidate: {
	         dir + "/../lib/quickshell/" + HELPER_NAME, // installed prefix
	         dir + "/../Frameworks/" + HELPER_NAME,     // app bundle
	         dir + '/' + HELPER_NAME,                   // build tree
	     })
	{
		if (QFileInfo::exists(candidate)) return QDir::cleanPath(candidate);
	}

	return QString();
}

QString jsonString(const QJsonValue& value) { return value.isString() ? value.toString() : QString(); }

} // namespace

QImage MacMediaArtwork::requestImage(const QString& /*id*/, QSize* size, const QSize& requestedSize) {
	auto image = this->image;
	if (requestedSize.isValid() && !image.isNull()) {
		image = image.scaled(requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
	}
	if (size != nullptr) *size = image.size();
	return image;
}

MacMedia* MacMedia::instance() {
	static auto* media = [] {
		auto* media = new MacMedia();
		QJSEngine::setObjectOwnership(media, QJSEngine::CppOwnership);
		return media;
	}();

	return media;
}

MacMedia::MacMedia(QObject* parent): QObject(parent) {
	this->mHelperPath = findHelper();

	this->mProcess.setProgram("/usr/bin/perl");
	this->mProcess.setProcessChannelMode(QProcess::ForwardedErrorChannel);
	QObject::connect(&this->mProcess, &QProcess::readyReadStandardOutput, this, &MacMedia::onReadyRead);
	QObject::connect(&this->mProcess, &QProcess::finished, this, &MacMedia::onFinished);
	QObject::connect(&this->mProcess, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
		if (error == QProcess::FailedToStart) this->onFinished();
	});

	this->mRestart.setSingleShot(true);
	QObject::connect(&this->mRestart, &QTimer::timeout, this, &MacMedia::start);

	// The position moves on its own while playing; nothing reports each step.
	this->mTick.setInterval(1000);
	QObject::connect(&this->mTick, &QTimer::timeout, this, &MacMedia::positionChanged);

	this->start();
}

void MacMedia::start() {
	if (this->mHelperPath.isEmpty()) {
		qCWarning(logMedia) << "Cannot find" << HELPER_NAME << "; Now Playing is unavailable."
		                    << "Set QS_MEDIAREMOTE_HELPER to its path.";
		return;
	}

	this->mProcess.setArguments({"-e", PERL_LOADER, this->mHelperPath});
	this->mProcess.start();
}

void MacMedia::onFinished() {
	if (this->mAvailable) {
		this->mAvailable = false;
		emit this->availableChanged();
	}

	// Back off if the helper keeps failing, e.g. when Apple closes this path.
	this->mFailures++;
	auto delay = this->mFailures < 5 ? 1000 : 30000;
	qCInfo(logMedia) << "Now Playing helper exited; restarting in" << delay << "ms";
	this->mRestart.start(delay);
}

void MacMedia::send(const QByteArray& command) {
	if (this->mProcess.state() != QProcess::Running) return;
	this->mProcess.write(command + '\n');
}

void MacMedia::onReadyRead() {
	while (this->mProcess.canReadLine()) {
		auto line = this->mProcess.readLine().trimmed();
		if (!line.isEmpty()) this->handleLine(line);
	}
}

void MacMedia::handleLine(const QByteArray& line) {
	auto object = QJsonDocument::fromJson(line).object();
	auto type = object.value("type").toString();

	if (!this->mAvailable) {
		this->mAvailable = true;
		this->mFailures = 0;
		emit this->availableChanged();
	}

	if (type == "artwork") {
		auto image = QImage::fromData(QByteArray::fromBase64(object.value("data").toString().toLatin1()));
		this->mArtwork.image = image;
		this->mArtwork.imageChanged();

		// Artwork that can't be decoded (e.g. a format without an image plugin) counts as none,
		// so artUrl doesn't point at an image the provider can't serve.
		if (image.isNull()) {
			qCWarning(logMedia) << "Could not decode Now Playing artwork; is qtimageformats installed?";
			this->mArtworkId.clear();
			if (this->mHasArt) {
				this->mHasArt = false;
				emit this->artUrlChanged();
			}
			return;
		}

		this->mArtworkId = object.value("id").toString();
		if (this->mHasArt) emit this->artUrlChanged();
		return;
	}

	if (type != "state") return;

	this->mActive = object.value("active").toBool();
	this->mPlaying = object.value("playing").toBool();
	this->mTitle = jsonString(object.value("title"));
	this->mArtist = jsonString(object.value("artist"));
	this->mAlbum = jsonString(object.value("album"));
	this->mDuration = object.value("duration").toDouble();
	this->mElapsed = object.value("elapsed").toDouble();
	this->mRate = object.value("rate").toDouble();
	this->mTimestamp = object.value("timestamp").toDouble(
	    static_cast<double>(QDateTime::currentMSecsSinceEpoch()) / 1000.0
	);

	auto appId = jsonString(object.value("bundleId"));
	if (appId != this->mAppId) {
		this->mAppId = appId;
		this->mAppName.clear();
		this->mAppIcon.clear();
		@autoreleasepool {
			if (auto* url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:appId.toNSString()]) {
				this->mAppIcon = QString::fromNSString(url.path);
				auto name = QString::fromNSString([NSFileManager.defaultManager displayNameAtPath:url.path]);
				if (name.endsWith(".app")) name.chop(4);
				this->mAppName = name;
			}
		}
		if (this->mAppName.isEmpty()) this->mAppName = appId;
	}

	// Artwork data arrives before the state that refers to it.
	auto hasArt = this->mActive && object.value("artworkId").toString() == this->mArtworkId
	           && !this->mArtworkId.isEmpty();
	if (hasArt != this->mHasArt) {
		this->mHasArt = hasArt;
		emit this->artUrlChanged();
	}

	if (this->mPlaying) {
		this->mTick.start();
	} else {
		this->mTick.stop();
	}

	emit this->stateChanged();
	emit this->positionChanged();
}

qreal MacMedia::position() const {
	if (!this->mActive) return 0;
	auto now = static_cast<double>(QDateTime::currentMSecsSinceEpoch()) / 1000.0;
	auto position = this->mElapsed + (this->mPlaying ? (now - this->mTimestamp) * this->mRate : 0);
	return this->mDuration > 0 ? qBound(0.0, position, this->mDuration) : qMax(0.0, position);
}

void MacMedia::setPosition(qreal position) {
	this->send("seek " + QByteArray::number(qMax(0.0, position), 'f', 3));
}

QString MacMedia::artUrl() const { return this->mHasArt ? this->mArtwork.url() : QString(); }

} // namespace qs::macos
