#pragma once

#include <qhash.h>
#include <qobject.h>
#include <qpointer.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/doc.hpp"
#include "../core/model.hpp"

namespace qs::macos {

///! An audio input or output device.
/// See @@MacAudio.
class MacAudioDevice: public QObject {
	Q_OBJECT;
	/// The persistent device UID.
	Q_PROPERTY(QString uid READ uid CONSTANT);
	/// The device name, e.g. "MacBook Pro Speakers".
	Q_PROPERTY(QString name READ name NOTIFY nameChanged);
	/// If the device is an output (otherwise an input).
	Q_PROPERTY(bool isOutput READ isOutput CONSTANT);
	/// If the device's volume can be changed. Many digital outputs (HDMI, some USB DACs) cannot.
	Q_PROPERTY(bool hasVolume READ hasVolume NOTIFY volumeChanged);
	/// Volume from 0 to 1, as the menu bar slider shows it.
	Q_PROPERTY(qreal volume READ volume WRITE setVolume NOTIFY volumeChanged);
	/// If the device can be muted.
	Q_PROPERTY(bool hasMute READ hasMute NOTIFY mutedChanged);
	Q_PROPERTY(bool muted READ muted WRITE setMuted NOTIFY mutedChanged);
	QML_ELEMENT;
	QML_UNCREATABLE("MacAudioDevices can only be obtained from MacAudio");

public:
	MacAudioDevice(QObject* parent, quint32 deviceId, bool output);
	~MacAudioDevice() override;
	Q_DISABLE_COPY_MOVE(MacAudioDevice);

	[[nodiscard]] quint32 deviceId() const { return this->mDeviceId; }
	[[nodiscard]] QString uid() const { return this->mUid; }
	[[nodiscard]] QString name() const { return this->mName; }
	[[nodiscard]] bool isOutput() const { return this->mOutput; }
	[[nodiscard]] bool hasVolume() const { return this->mHasVolume; }
	[[nodiscard]] qreal volume() const { return this->mVolume; }
	void setVolume(qreal volume);
	[[nodiscard]] bool hasMute() const { return this->mHasMute; }
	[[nodiscard]] bool muted() const { return this->mMuted; }
	void setMuted(bool muted);

signals:
	void nameChanged();
	void volumeChanged();
	void mutedChanged();

private:
	void readName();
	void readVolume();
	void readMute();

	quint32 mDeviceId;
	bool mOutput;
	QString mUid;
	QString mName;
	bool mHasVolume = false;
	qreal mVolume = 0;
	bool mHasMute = false;
	bool mMuted = false;
	void* mListeners = nullptr; // NSMutableArray of listener registrations
};

///! Audio devices and volume.
/// Updates as devices are plugged in, the default device changes, or volume changes
/// anywhere (keyboard keys, Control Center, other apps). Needs no permissions.
///
/// ```qml
/// Slider {
///   value: MacAudio.defaultOutput?.volume ?? 0
///   onMoved: MacAudio.defaultOutput.volume = value
/// }
/// ```
class MacAudio: public QObject {
	Q_OBJECT;
	QSDOC_TYPE_OVERRIDE(ObjectModel<qs::macos::MacAudioDevice>*);
	Q_PROPERTY(UntypedObjectModel* outputs READ outputs CONSTANT);
	QSDOC_TYPE_OVERRIDE(ObjectModel<qs::macos::MacAudioDevice>*);
	Q_PROPERTY(UntypedObjectModel* inputs READ inputs CONSTANT);
	/// The device sound plays through.
	Q_PROPERTY(qs::macos::MacAudioDevice* defaultOutput READ defaultOutput NOTIFY defaultOutputChanged);
	/// The device sound is recorded from.
	Q_PROPERTY(qs::macos::MacAudioDevice* defaultInput READ defaultInput NOTIFY defaultInputChanged);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacAudio* instance();
	static MacAudio* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] ObjectModel<MacAudioDevice>* outputs() { return &this->mOutputs; }
	[[nodiscard]] ObjectModel<MacAudioDevice>* inputs() { return &this->mInputs; }
	[[nodiscard]] MacAudioDevice* defaultOutput() const { return this->mDefaultOutput; }
	[[nodiscard]] MacAudioDevice* defaultInput() const { return this->mDefaultInput; }

	/// Makes the device the default output or input, matching its direction.
	Q_INVOKABLE void setDefault(qs::macos::MacAudioDevice* device);

signals:
	void defaultOutputChanged();
	void defaultInputChanged();

private:
	explicit MacAudio(QObject* parent = nullptr);
	void syncDevices();
	void syncDefaults();

	ObjectModel<MacAudioDevice> mOutputs {this};
	ObjectModel<MacAudioDevice> mInputs {this};
	QHash<quint32, MacAudioDevice*> mOutputById;
	QHash<quint32, MacAudioDevice*> mInputById;
	QPointer<MacAudioDevice> mDefaultOutput;
	QPointer<MacAudioDevice> mDefaultInput;
};

} // namespace qs::macos
