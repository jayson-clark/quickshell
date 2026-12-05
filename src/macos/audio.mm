#include "audio.hpp"
#include <vector>

#include <AudioToolbox/AudioServices.h>
#include <CoreAudio/CoreAudio.h>
#include <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <qjsengine.h>
#include <qlist.h>

namespace qs::macos {

namespace {

AudioObjectPropertyAddress address(
    AudioObjectPropertySelector selector,
    AudioObjectPropertyScope scope = kAudioObjectPropertyScopeGlobal,
    AudioObjectPropertyElement element = kAudioObjectPropertyElementMain
) {
	return {selector, scope, element};
}

template <typename T>
bool get(AudioObjectID object, const AudioObjectPropertyAddress& addr, T& out) {
	if (!AudioObjectHasProperty(object, &addr)) return false;
	UInt32 size = sizeof(T);
	return AudioObjectGetPropertyData(object, &addr, 0, nullptr, &size, &out) == noErr;
}

template <typename T>
bool set(AudioObjectID object, const AudioObjectPropertyAddress& addr, const T& value) {
	Boolean settable = false;
	if (!AudioObjectHasProperty(object, &addr)) return false;
	if (AudioObjectIsPropertySettable(object, &addr, &settable) != noErr || !settable) return false;
	return AudioObjectSetPropertyData(object, &addr, 0, nullptr, sizeof(T), &value) == noErr;
}

bool settable(AudioObjectID object, const AudioObjectPropertyAddress& addr) {
	Boolean result = false;
	return AudioObjectHasProperty(object, &addr)
	    && AudioObjectIsPropertySettable(object, &addr, &result) == noErr && result;
}

QString getString(AudioObjectID object, const AudioObjectPropertyAddress& addr) {
	CFStringRef value = nullptr;
	if (!get(object, addr, value) || value == nullptr) return QString();
	auto result = QString::fromCFString(value);
	CFRelease(value);
	return result;
}

bool hasChannels(AudioObjectID device, AudioObjectPropertyScope scope) {
	auto addr = address(kAudioDevicePropertyStreamConfiguration, scope);
	UInt32 size = 0;
	if (AudioObjectGetPropertyDataSize(device, &addr, 0, nullptr, &size) != noErr || size == 0) return false;

	auto buffer = std::vector<char>(size);
	auto* list = reinterpret_cast<AudioBufferList*>(buffer.data());
	if (AudioObjectGetPropertyData(device, &addr, 0, nullptr, &size, list) != noErr) return false;

	for (UInt32 i = 0; i < list->mNumberBuffers; i++)
		if (list->mBuffers[i].mNumberChannels > 0) return true; // NOLINT
	return false;
}

struct Listener {
	AudioObjectID object;
	AudioObjectPropertyAddress addr;
	AudioObjectPropertyListenerBlock block;
};

void listen(std::vector<Listener>& listeners, AudioObjectID object, AudioObjectPropertyAddress addr, void (^handler)()) {
	if (!AudioObjectHasProperty(object, &addr)) return;
	AudioObjectPropertyListenerBlock block = ^(UInt32 /*count*/, const AudioObjectPropertyAddress* /*addrs*/) {
		handler();
	};
	if (AudioObjectAddPropertyListenerBlock(object, &addr, dispatch_get_main_queue(), block) == noErr) {
		listeners.push_back({object, addr, block});
	}
}

std::vector<Listener>& listenersOf(void* ptr) { return *static_cast<std::vector<Listener>*>(ptr); }

} // namespace

MacAudioDevice::MacAudioDevice(QObject* parent, quint32 deviceId, bool output)
    : QObject(parent)
    , mDeviceId(deviceId)
    , mOutput(output)
    , mListeners(new std::vector<Listener>()) {
	this->mUid = getString(deviceId, address(kAudioDevicePropertyDeviceUID));

	auto scope = output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
	auto& listeners = listenersOf(this->mListeners);

	listen(listeners, deviceId, address(kAudioObjectPropertyName), ^{ this->readName(); });
	listen(listeners, deviceId, address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope), ^{
		this->readVolume();
	});
	for (UInt32 element: {0U, 1U, 2U}) {
		listen(listeners, deviceId, address(kAudioDevicePropertyVolumeScalar, scope, element), ^{
			this->readVolume();
		});
	}
	listen(listeners, deviceId, address(kAudioDevicePropertyMute, scope), ^{ this->readMute(); });

	this->readName();
	this->readVolume();
	this->readMute();
}

MacAudioDevice::~MacAudioDevice() {
	auto* listeners = static_cast<std::vector<Listener>*>(this->mListeners);
	for (auto& l: *listeners) {
		AudioObjectRemovePropertyListenerBlock(l.object, &l.addr, dispatch_get_main_queue(), l.block);
	}
	delete listeners;
}

void MacAudioDevice::readName() {
	auto name = getString(this->mDeviceId, address(kAudioObjectPropertyName));
	if (name == this->mName) return;
	this->mName = name;
	emit this->nameChanged();
}

void MacAudioDevice::readVolume() {
	auto scope = this->mOutput ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
	Float32 volume = 0;
	bool has = false;

	// The virtual main volume is what the menu bar shows, and balances stereo channels.
	auto virtualMain = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope);
	if (settable(this->mDeviceId, virtualMain) && get(this->mDeviceId, virtualMain, volume)) {
		has = true;
	} else if (auto main = address(kAudioDevicePropertyVolumeScalar, scope, 0); settable(this->mDeviceId, main)) {
		has = get(this->mDeviceId, main, volume);
	} else {
		// Average of the per-channel controls.
		Float32 sum = 0;
		int count = 0;
		for (UInt32 element: {1U, 2U}) {
			Float32 channel = 0;
			if (get(this->mDeviceId, address(kAudioDevicePropertyVolumeScalar, scope, element), channel)) {
				sum += channel;
				count++;
			}
		}
		has = count > 0;
		volume = has ? sum / static_cast<Float32>(count) : 0;
	}

	if (has == this->mHasVolume && qFuzzyCompare(static_cast<qreal>(volume) + 1, this->mVolume + 1)) return;
	this->mHasVolume = has;
	this->mVolume = volume;
	emit this->volumeChanged();
}

void MacAudioDevice::setVolume(qreal volume) {
	auto scope = this->mOutput ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
	auto value = static_cast<Float32>(qBound(0.0, volume, 1.0));

	if (!set(this->mDeviceId, address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope), value)
	    && !set(this->mDeviceId, address(kAudioDevicePropertyVolumeScalar, scope, 0), value))
	{
		for (UInt32 element: {1U, 2U}) {
			set(this->mDeviceId, address(kAudioDevicePropertyVolumeScalar, scope, element), value);
		}
	}

	// Changing the volume unmutes, as the volume keys do.
	if (this->mMuted && value > 0) this->setMuted(false);
	this->readVolume();
}

void MacAudioDevice::readMute() {
	auto scope = this->mOutput ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
	auto addr = address(kAudioDevicePropertyMute, scope);
	UInt32 muted = 0;
	auto has = settable(this->mDeviceId, addr) && get(this->mDeviceId, addr, muted);

	if (has == this->mHasMute && (muted != 0) == this->mMuted) return;
	this->mHasMute = has;
	this->mMuted = muted != 0;
	emit this->mutedChanged();
}

void MacAudioDevice::setMuted(bool muted) {
	auto scope = this->mOutput ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
	set(this->mDeviceId, address(kAudioDevicePropertyMute, scope), static_cast<UInt32>(muted));
	this->readMute();
}

MacAudio* MacAudio::instance() {
	static auto* audio = [] {
		auto* audio = new MacAudio();
		QJSEngine::setObjectOwnership(audio, QJSEngine::CppOwnership);
		return audio;
	}();

	return audio;
}

MacAudio::MacAudio(QObject* parent): QObject(parent) {
	static std::vector<Listener> listeners;
	listen(listeners, kAudioObjectSystemObject, address(kAudioHardwarePropertyDevices), ^{ this->syncDevices(); });
	listen(listeners, kAudioObjectSystemObject, address(kAudioHardwarePropertyDefaultOutputDevice), ^{
		this->syncDefaults();
	});
	listen(listeners, kAudioObjectSystemObject, address(kAudioHardwarePropertyDefaultInputDevice), ^{
		this->syncDefaults();
	});

	this->syncDevices();
}

void MacAudio::syncDevices() {
	auto addr = address(kAudioHardwarePropertyDevices);
	UInt32 size = 0;
	AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, nullptr, &size);
	auto ids = std::vector<AudioObjectID>(size / sizeof(AudioObjectID));
	AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &size, ids.data());

	auto sync = [&](ObjectModel<MacAudioDevice>& model, QHash<quint32, MacAudioDevice*>& byId, bool output) {
		auto scope = output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput;
		auto alive = QHash<quint32, MacAudioDevice*>();
		auto list = QList<MacAudioDevice*>();

		for (auto id: ids) {
			if (!hasChannels(id, scope)) continue;
			// Hidden devices (e.g. aggregate helpers of other apps) are not for users.
			UInt32 hidden = 0;
			if (get(id, address(kAudioDevicePropertyIsHidden), hidden) && hidden != 0) continue;

			auto* device = byId.value(id);
			if (device == nullptr) device = new MacAudioDevice(this, id, output);
			alive.insert(id, device);
			list.append(device);
		}

		model.diffUpdate(list);
		for (auto it = byId.begin(); it != byId.end(); ++it)
			if (!alive.contains(it.key())) it.value()->deleteLater();
		byId = alive;
	};

	sync(this->mOutputs, this->mOutputById, true);
	sync(this->mInputs, this->mInputById, false);
	this->syncDefaults();
}

void MacAudio::syncDefaults() {
	AudioObjectID output = 0;
	AudioObjectID input = 0;
	get(kAudioObjectSystemObject, address(kAudioHardwarePropertyDefaultOutputDevice), output);
	get(kAudioObjectSystemObject, address(kAudioHardwarePropertyDefaultInputDevice), input);

	if (auto* device = this->mOutputById.value(output); device != this->mDefaultOutput) {
		this->mDefaultOutput = device;
		emit this->defaultOutputChanged();
	}

	if (auto* device = this->mInputById.value(input); device != this->mDefaultInput) {
		this->mDefaultInput = device;
		emit this->defaultInputChanged();
	}
}

void MacAudio::setDefault(MacAudioDevice* device) {
	if (device == nullptr) return;
	AudioObjectID id = device->deviceId();
	auto selector = device->isOutput() ? kAudioHardwarePropertyDefaultOutputDevice
	                                   : kAudioHardwarePropertyDefaultInputDevice;
	set(kAudioObjectSystemObject, address(selector), id);
	if (device->isOutput()) {
		// System sounds follow the output, as when choosing it in Control Center.
		set(kAudioObjectSystemObject, address(kAudioHardwarePropertyDefaultSystemOutputDevice), id);
	}
}

} // namespace qs::macos
