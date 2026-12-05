#pragma once

#include <qbytearray.h>
#include <qimage.h>
#include <qobject.h>
#include <qprocess.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qtimer.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/imageprovider.hpp"

namespace qs::macos {

class MacMediaArtwork: public QsIndexedImageHandle {
public:
	MacMediaArtwork(): QsIndexedImageHandle(QQuickImageProvider::Image) {}
	QImage requestImage(const QString& id, QSize* size, const QSize& requestedSize) override;
	QImage image;
};

///! What the system is playing.
/// The single Now Playing session macOS shows in Control Center, from any application
/// (Music, Spotify, browsers, …), with playback controls.
///
/// Since macOS 15.4 only Apple's own programs may read Now Playing, so the information
/// is relayed by a small helper running inside the system perl interpreter.
///
/// ```qml
/// Text { text: MacMedia.active ? MacMedia.artist + " — " + MacMedia.title : "" }
/// MouseArea { onClicked: MacMedia.togglePlaying() }
/// ```
class MacMedia: public QObject {
	Q_OBJECT;
	/// If the Now Playing helper is running.
	Q_PROPERTY(bool available READ available NOTIFY availableChanged);
	/// If anything is in Now Playing.
	Q_PROPERTY(bool active READ active NOTIFY stateChanged);
	Q_PROPERTY(bool playing READ playing NOTIFY stateChanged);
	Q_PROPERTY(QString title READ title NOTIFY stateChanged);
	Q_PROPERTY(QString artist READ artist NOTIFY stateChanged);
	Q_PROPERTY(QString album READ album NOTIFY stateChanged);
	/// Length of the track in seconds, or 0 if unknown (e.g. a live stream).
	Q_PROPERTY(qreal duration READ duration NOTIFY stateChanged);
	/// Playback position in seconds. Updated every second while playing.
	Q_PROPERTY(qreal position READ position WRITE setPosition NOTIFY positionChanged);
	/// Bundle identifier of the playing application.
	Q_PROPERTY(QString appId READ appId NOTIFY stateChanged);
	/// Display name of the playing application.
	Q_PROPERTY(QString appName READ appName NOTIFY stateChanged);
	/// Path to the playing application, usable with `Quickshell.iconPath()`.
	Q_PROPERTY(QString appIcon READ appIcon NOTIFY stateChanged);
	/// Image source for the artwork, or empty if there is none.
	Q_PROPERTY(QString artUrl READ artUrl NOTIFY artUrlChanged);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacMedia* instance();
	static MacMedia* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] bool available() const { return this->mAvailable; }
	[[nodiscard]] bool active() const { return this->mActive; }
	[[nodiscard]] bool playing() const { return this->mPlaying; }
	[[nodiscard]] QString title() const { return this->mTitle; }
	[[nodiscard]] QString artist() const { return this->mArtist; }
	[[nodiscard]] QString album() const { return this->mAlbum; }
	[[nodiscard]] qreal duration() const { return this->mDuration; }
	[[nodiscard]] qreal position() const;
	void setPosition(qreal position);
	[[nodiscard]] QString appId() const { return this->mAppId; }
	[[nodiscard]] QString appName() const { return this->mAppName; }
	[[nodiscard]] QString appIcon() const { return this->mAppIcon; }
	[[nodiscard]] QString artUrl() const;

	Q_INVOKABLE void play() { this->send("play"); }
	Q_INVOKABLE void pause() { this->send("pause"); }
	Q_INVOKABLE void togglePlaying() { this->send("toggle"); }
	Q_INVOKABLE void stop() { this->send("stop"); }
	Q_INVOKABLE void next() { this->send("next"); }
	Q_INVOKABLE void previous() { this->send("previous"); }

signals:
	void availableChanged();
	void stateChanged();
	void positionChanged();
	void artUrlChanged();

private slots:
	void start();
	void onReadyRead();
	void onFinished();

private:
	explicit MacMedia(QObject* parent = nullptr);
	void send(const QByteArray& command);
	void handleLine(const QByteArray& line);

	QProcess mProcess;
	QTimer mRestart;
	QTimer mTick;
	QString mHelperPath;
	int mFailures = 0;

	bool mAvailable = false;
	bool mActive = false;
	bool mPlaying = false;
	QString mTitle;
	QString mArtist;
	QString mAlbum;
	qreal mDuration = 0;
	qreal mElapsed = 0;
	qreal mRate = 0;
	qreal mTimestamp = 0; // seconds since epoch when mElapsed was sampled
	QString mAppId;
	QString mAppName;
	QString mAppIcon;
	QString mArtworkId;
	bool mHasArt = false;
	MacMediaArtwork mArtwork;
};

} // namespace qs::macos
