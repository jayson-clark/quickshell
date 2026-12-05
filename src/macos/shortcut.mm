#include "shortcut.hpp"
#include <optional>

#include <Carbon/Carbon.h>
#include <qhash.h>
#include <qlogging.h>
#include <qloggingcategory.h>
#include <qstring.h>

#include "../core/logcat.hpp"

namespace qs::macos {

namespace {

QS_LOGGING_CATEGORY(logShortcut, "quickshell.macos.shortcut", QtWarningMsg);

constexpr OSType SIGNATURE = 'qsht';

// Shortcuts by hotkey id. Hotkey events arrive on the main thread.
// One system registration per key combination, shared by every GlobalShortcut using it.
// The system refuses a second registration of a combination even within one process,
// and on reload the new generation's shortcuts register before the old ones go away.
// Presses go to the most recent user, so the new generation takes over at once.
struct Binding {
	EventHotKeyRef ref = nullptr;
	quint32 id = 0;
	QList<GlobalShortcut*> users;
};

QHash<quint64, Binding>& bindings() {
	static QHash<quint64, Binding> bindings; // NOLINT
	return bindings;
}

// Binding id to combination.
QHash<quint32, quint64>& combos() {
	static QHash<quint32, quint64> combos; // NOLINT
	return combos;
}

quint64 comboKey(quint32 keyCode, quint32 modifiers) {
	return (static_cast<quint64>(modifiers) << 32) | keyCode;
}

OSStatus onHotKeyEvent(EventHandlerCallRef /*next*/, EventRef event, void* /*data*/) {
	EventHotKeyID hotKey {};
	auto status = GetEventParameter(
	    event,
	    kEventParamDirectObject,
	    typeEventHotKeyID,
	    nullptr,
	    sizeof(hotKey),
	    nullptr,
	    &hotKey
	);
	if (status != noErr || hotKey.signature != SIGNATURE) return eventNotHandledErr;

	auto combo = combos().find(hotKey.id);
	if (combo == combos().end()) return eventNotHandledErr;

	auto binding = bindings().find(*combo);
	if (binding != bindings().end() && !binding->users.isEmpty()) {
		binding->users.last()->dispatch(GetEventKind(event) == kEventHotKeyPressed);
		return noErr;
	}

	return eventNotHandledErr;
}

void ensureHandler() {
	static bool installed = false;
	if (installed) return;
	installed = true;

	const std::array<EventTypeSpec, 2> types = {{
	    {kEventClassKeyboard, kEventHotKeyPressed},
	    {kEventClassKeyboard, kEventHotKeyReleased},
	}};

	InstallApplicationEventHandler(&onHotKeyEvent, types.size(), types.data(), nullptr, nullptr);
}

std::optional<quint32> namedKeyCode(const QString& name) {
	static const QHash<QString, quint32> keys = {
	    {"space", kVK_Space},
	    {"return", kVK_Return},
	    {"enter", kVK_Return},
	    {"tab", kVK_Tab},
	    {"escape", kVK_Escape},
	    {"esc", kVK_Escape},
	    {"delete", kVK_Delete},
	    {"backspace", kVK_Delete},
	    {"forwarddelete", kVK_ForwardDelete},
	    {"up", kVK_UpArrow},
	    {"down", kVK_DownArrow},
	    {"left", kVK_LeftArrow},
	    {"right", kVK_RightArrow},
	    {"home", kVK_Home},
	    {"end", kVK_End},
	    {"pageup", kVK_PageUp},
	    {"pagedown", kVK_PageDown},
	    {"f1", kVK_F1},
	    {"f2", kVK_F2},
	    {"f3", kVK_F3},
	    {"f4", kVK_F4},
	    {"f5", kVK_F5},
	    {"f6", kVK_F6},
	    {"f7", kVK_F7},
	    {"f8", kVK_F8},
	    {"f9", kVK_F9},
	    {"f10", kVK_F10},
	    {"f11", kVK_F11},
	    {"f12", kVK_F12},
	    {"f13", kVK_F13},
	    {"f14", kVK_F14},
	    {"f15", kVK_F15},
	    {"f16", kVK_F16},
	    {"f17", kVK_F17},
	    {"f18", kVK_F18},
	    {"f19", kVK_F19},
	    {"f20", kVK_F20},
	};

	auto it = keys.find(name);
	if (it == keys.end()) return std::nullopt;
	return *it;
}

// Finds the key that types `character` without modifiers in the current keyboard layout.
// Uses the ASCII capable layout, so letter shortcuts keep working under e.g. Cyrillic layouts.
std::optional<quint32> layoutKeyCode(QChar character) {
	auto* source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource();
	if (source == nullptr) return std::nullopt;

	auto* data = static_cast<CFDataRef>(
	    TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
	);

	std::optional<quint32> found;

	if (data != nullptr) {
		const auto* layout = reinterpret_cast<const UCKeyboardLayout*>(CFDataGetBytePtr(data));
		auto target = character.toLower();

		for (UInt16 code = 0; code < 128 && !found; code++) {
			UInt32 deadKeys = 0;
			UniChar chars[4]; // NOLINT
			UniCharCount length = 0;

			auto status = UCKeyTranslate(
			    layout,
			    code,
			    kUCKeyActionDown,
			    0,
			    LMGetKbdType(),
			    kUCKeyTranslateNoDeadKeysBit,
			    &deadKeys,
			    4,
			    &length,
			    chars
			);

			if (status == noErr && length == 1 && QChar(chars[0]).toLower() == target) found = code;
		}
	}

	CFRelease(source);
	return found;
}

struct ParsedSequence {
	quint32 keyCode;
	quint32 modifiers;
};

std::optional<ParsedSequence> parseSequence(const QString& sequence) {
	// Split on '+' while allowing '+' itself as the final key ("Cmd++").
	QStringList parts;
	QString current;
	for (auto i = 0; i < sequence.length(); i++) {
		auto c = sequence.at(i);
		if (c == '+' && !current.isEmpty()) {
			parts.append(current.trimmed());
			current.clear();
		} else {
			current.append(c);
		}
	}
	if (!current.trimmed().isEmpty()) parts.append(current.trimmed());
	if (parts.isEmpty()) return std::nullopt;

	quint32 modifiers = 0;
	for (auto i = 0; i < parts.size() - 1; i++) {
		auto mod = parts.at(i).toLower();
		if (mod == "cmd" || mod == "command" || mod == "super" || mod == "meta") modifiers |= cmdKey;
		else if (mod == "ctrl" || mod == "control") modifiers |= controlKey;
		else if (mod == "opt" || mod == "option" || mod == "alt") modifiers |= optionKey;
		else if (mod == "shift") modifiers |= shiftKey;
		else return std::nullopt;
	}

	auto key = parts.last();
	std::optional<quint32> code;
	if (key.length() == 1) code = layoutKeyCode(key.at(0));
	else code = namedKeyCode(key.toLower());

	if (!code) return std::nullopt;
	return ParsedSequence {.keyCode = *code, .modifiers = modifiers};
}

} // namespace

GlobalShortcut::~GlobalShortcut() { this->unregister(); }

void GlobalShortcut::componentComplete() {
	this->mComplete = true;
	this->update();
}

void GlobalShortcut::setSequence(const QString& sequence) {
	if (sequence == this->mSequence) return;
	this->mSequence = sequence;
	emit this->sequenceChanged();
	this->update();
}

void GlobalShortcut::setEnabled(bool enabled) {
	if (enabled == this->mEnabled) return;
	this->mEnabled = enabled;
	emit this->enabledChanged();
	this->update();
}

void GlobalShortcut::dispatch(bool pressed) {
	if (pressed == this->mPressed) return;
	this->mPressed = pressed;
	emit this->pressedChanged();
	if (pressed) emit this->GlobalShortcut::pressed();
	else emit this->released();
}

void GlobalShortcut::unregister() {
	if (this->mId == 0) return;

	auto binding = bindings().find(this->mCombo);
	if (binding != bindings().end()) {
		binding->users.removeOne(this);
		if (binding->users.isEmpty()) {
			UnregisterEventHotKey(binding->ref);
			combos().remove(binding->id);
			bindings().erase(binding);
		}
	}
	this->mId = 0;
	this->mCombo = 0;

	if (this->mPressed) this->dispatch(false);
	emit this->activeChanged();
}

void GlobalShortcut::update() {
	if (!this->mComplete) return;
	this->unregister();
	if (!this->mEnabled || this->mSequence.isEmpty()) return;

	auto parsed = parseSequence(this->mSequence);
	if (!parsed) {
		qCWarning(logShortcut) << "Invalid shortcut sequence" << this->mSequence;
		return;
	}

	auto combo = comboKey(parsed->keyCode, parsed->modifiers);
	auto binding = bindings().find(combo);

	if (binding == bindings().end()) {
		ensureHandler();

		static quint32 nextId = 1;
		auto id = nextId++;

		EventHotKeyRef ref = nullptr;
		auto status = RegisterEventHotKey(
		    parsed->keyCode,
		    parsed->modifiers,
		    EventHotKeyID {.signature = SIGNATURE, .id = id},
		    GetApplicationEventTarget(),
		    0,
		    &ref
		);

		if (status != noErr) {
			qCWarning(logShortcut) << "Could not register shortcut" << this->mSequence
			                       << "(it may be taken by another application), status" << status;
			return;
		}

		binding = bindings().insert(combo, Binding {.ref = ref, .id = id, .users = {}});
		combos().insert(id, combo);
	} else if (!binding->users.isEmpty() && binding->users.last()->isPressed()) {
		// The previous receiver would never see the release.
		binding->users.last()->dispatch(false);
	}

	binding->users.append(this);
	this->mId = binding->id;
	this->mCombo = combo;
	emit this->activeChanged();
}

} // namespace qs::macos
