#pragma once

#include <qobject.h>
#include <qqmlintegration.h>
#include <qqmlparserstatus.h>
#include <qtmetamacros.h>
#include <qtypes.h>

namespace qs::macos {

///! A system-wide keyboard shortcut.
/// Triggers while any application is focused. Registered with the system hotkey service,
/// so no permissions are required, and the key press is consumed rather than delivered
/// to the focused application.
///
/// ```qml
/// GlobalShortcut {
///   sequence: "Cmd+Space"
///   onPressed: launcher.visible = !launcher.visible
/// }
/// ```
///
/// > [!INFO] Shortcuts already claimed by macOS (e.g. Cmd+Space for Spotlight) take
/// > precedence. Disable them in System Settings → Keyboard → Keyboard Shortcuts.
class GlobalShortcut
    : public QObject
    , public QQmlParserStatus {
	Q_OBJECT;
	Q_INTERFACES(QQmlParserStatus);
	// clang-format off
	/// The key combination, as modifiers and a key joined by `+`.
	///
	/// Modifiers: `Cmd`, `Ctrl`, `Opt` (or `Alt`), `Shift`.
	/// Keys: a character of the current keyboard layout (`A`, `1`, `/`, `` ` ``),
	/// or one of `Space`, `Return`, `Tab`, `Escape`, `Delete`, `ForwardDelete`, `Up`, `Down`,
	/// `Left`, `Right`, `Home`, `End`, `PageUp`, `PageDown`, `F1`-`F20`.
	Q_PROPERTY(QString sequence READ sequence WRITE setSequence NOTIFY sequenceChanged);
	/// If the shortcut is registered. Defaults to true.
	Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged);
	/// If the shortcut is currently held down.
	Q_PROPERTY(bool pressed READ isPressed NOTIFY pressedChanged);
	/// If the shortcut is registered and active. False if the sequence is invalid,
	/// or already taken by another application.
	Q_PROPERTY(bool active READ isActive NOTIFY activeChanged);
	// clang-format on
	QML_ELEMENT;

public:
	explicit GlobalShortcut(QObject* parent = nullptr): QObject(parent) {}
	~GlobalShortcut() override;
	Q_DISABLE_COPY_MOVE(GlobalShortcut);

	void classBegin() override {}
	void componentComplete() override;

	[[nodiscard]] QString sequence() const { return this->mSequence; }
	void setSequence(const QString& sequence);

	[[nodiscard]] bool enabled() const { return this->mEnabled; }
	void setEnabled(bool enabled);

	[[nodiscard]] bool isPressed() const { return this->mPressed; }
	[[nodiscard]] bool isActive() const { return this->mId != 0; }

	// Called by the hotkey dispatcher.
	void dispatch(bool pressed);

signals:
	void pressed();
	void released();
	void sequenceChanged();
	void enabledChanged();
	void pressedChanged();
	void activeChanged();

private:
	void update();
	void unregister();

	QString mSequence;
	bool mEnabled = true;
	bool mPressed = false;
	bool mComplete = false;
	quint32 mId = 0;
	void* mRef = nullptr;
};

} // namespace qs::macos
