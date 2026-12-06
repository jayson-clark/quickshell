#pragma once

#include <qobject.h>
#include <qpointer.h>
#include <qqmlintegration.h>
#include <qrect.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/qmlscreen.hpp"

namespace qs::macos {

///! macOS specific information about a screen.
/// All rects are in logical pixels, relative to the top left of the screen.
///
/// ```qml
/// PanelWindow {
///   id: bar
///   MacScreen { id: info; screen: bar.screen }
///   // keep content out from under the notch
///   Row { x: info.hasNotch ? info.notch.x + info.notch.width : 0 }
/// }
/// ```
class MacScreen: public QObject {
	Q_OBJECT;
	// clang-format off
	/// The screen to get information about.
	Q_PROPERTY(QuickshellScreenInfo* screen READ screen WRITE setScreen NOTIFY screenChanged);
	/// The display's persistent UUID, as used by window managers such as yabai, AeroSpace or Rift.
	Q_PROPERTY(QString uuid READ uuid NOTIFY infoChanged);
	/// The CoreGraphics display id. Not stable across reboots or reconnects.
	Q_PROPERTY(quint32 displayId READ displayId NOTIFY infoChanged);
	/// If the screen is the built-in display.
	Q_PROPERTY(bool builtin READ builtin NOTIFY infoChanged);
	/// If the screen has a camera housing cut into its top edge.
	Q_PROPERTY(bool hasNotch READ hasNotch NOTIFY infoChanged);
	/// The area of the camera housing. Empty when @@hasNotch is false.
	Q_PROPERTY(QRectF notch READ notch NOTIFY infoChanged);
	/// The height of the menu bar on this screen (including the notch height on notched screens),
	/// whether or not it is currently shown.
	Q_PROPERTY(qreal menuBarHeight READ menuBarHeight NOTIFY infoChanged);
	/// The area not covered by the menu bar and Dock, as used for standard windows.
	Q_PROPERTY(QRectF visibleArea READ visibleArea NOTIFY infoChanged);
	/// If the menu bar is on this screen right now, even partly while it slides in or out.
	/// Always true when the menu bar does not auto-hide.
	///
	/// macOS does not announce the menu bar showing, so while any MacScreen exists its
	/// position is checked a few times a second.
	Q_PROPERTY(bool menuBarShown READ menuBarShown NOTIFY menuBarShownChanged);
	// clang-format on
	QML_ELEMENT;

public:
	explicit MacScreen(QObject* parent = nullptr);
	~MacScreen() override;
	Q_DISABLE_COPY_MOVE(MacScreen);

	[[nodiscard]] QuickshellScreenInfo* screen() const { return this->mScreen; }
	void setScreen(QuickshellScreenInfo* screen);

	[[nodiscard]] QString uuid() const { return this->mUuid; }
	[[nodiscard]] quint32 displayId() const { return this->mDisplayId; }
	[[nodiscard]] bool builtin() const { return this->mBuiltin; }
	[[nodiscard]] bool hasNotch() const { return !this->mNotch.isEmpty(); }
	[[nodiscard]] QRectF notch() const { return this->mNotch; }
	[[nodiscard]] qreal menuBarHeight() const { return this->mMenuBarHeight; }
	[[nodiscard]] QRectF visibleArea() const { return this->mVisibleArea; }
	[[nodiscard]] bool menuBarShown() const { return this->mMenuBarShown; }

signals:
	void screenChanged();
	void infoChanged();
	void menuBarShownChanged();

private slots:
	void update();
	void updateMenuBar();

private:
	QPointer<QuickshellScreenInfo> mScreen;
	QString mUuid;
	quint32 mDisplayId = 0;
	bool mBuiltin = false;
	QRectF mNotch;
	qreal mMenuBarHeight = 0;
	QRectF mVisibleArea;
	bool mMenuBarShown = false;
};

} // namespace qs::macos
