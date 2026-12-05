#pragma once

#include <qnamespace.h>
#include <qobject.h>
#include <qpointer.h>
#include <qproperty.h>
#include <qqmlintegration.h>
#include <qscreen.h>
#include <qtclasshelpermacros.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/doc.hpp"
#include "../core/types.hpp"
#include "../core/util.hpp"
#include "../window/panelinterface.hpp"
#include "../window/proxywindow.hpp"

class EngineGeneration;

namespace qs::macos {

///! Stacking layer of a macOS panel.
/// See @@MacPanel.layer.
namespace MacPanelLayer { // NOLINT
Q_NAMESPACE;
QML_ELEMENT;

enum Enum : quint8 {
	/// On the desktop, below desktop icons and every window.
	Background = 0,
	/// Above the desktop, its icons and widgets; below normal windows.
	Bottom = 1,
	/// Above normal windows, below the menu bar.
	Top = 2,
	/// Above everything, including the menu bar and fullscreen windows.
	Overlay = 3,
};
Q_ENUM_NS(Enum);

} // namespace MacPanelLayer

///! Keyboard focus mode of a macOS panel.
/// See @@MacPanel.keyboardFocus.
namespace MacKeyboardFocus { // NOLINT
Q_NAMESPACE;
QML_ELEMENT;

enum Enum : quint8 {
	/// The panel never takes keyboard focus.
	None = 0,
	/// The panel takes keyboard focus when clicked.
	OnDemand = 1,
	/// The panel takes keyboard focus as soon as it is shown, and keeps it while visible.
	///
	/// The panel is non-activating: the frontmost application keeps its menu bar
	/// while the panel receives key events, like Spotlight.
	Exclusive = 2,
};
Q_ENUM_NS(Enum);

} // namespace MacKeyboardFocus

class MacPanelEventFilter: public QObject {
	Q_OBJECT;

public:
	explicit MacPanelEventFilter(QObject* parent = nullptr): QObject(parent) {}

signals:
	void surfaceCreated();

protected:
	bool eventFilter(QObject* watched, QEvent* event) override;
};

///! Decorationless macOS window attached to screen edges.
/// The macOS implementation of @@Quickshell.PanelWindow.
///
/// It can be used directly, or as an attached object of a @@Quickshell.PanelWindow
/// to set macOS specific options while staying portable.
///
/// ```qml
/// PanelWindow {
///   MacPanel.layer: MacPanelLayer.Overlay
///   MacPanel.keyboardFocus: MacKeyboardFocus.Exclusive
/// }
/// ```
///
/// > [!INFO] macOS has no way for one application to reserve screen space for itself.
/// > @@Quickshell.PanelWindow.exclusiveZone only offsets other Quickshell panels.
/// > Reserve space in your window manager (e.g. its outer gaps) to keep windows clear of bars.
class MacPanel: public ProxyWindowBase {
	QSDOC_BASECLASS(PanelWindowInterface);
	Q_OBJECT;
	// clang-format off
	/// The stacking layer of the panel. Defaults to `MacPanelLayer.Top`.
	Q_PROPERTY(qs::macos::MacPanelLayer::Enum layer READ layer WRITE setLayer NOTIFY layerChanged);
	/// The degree of keyboard focus taken. Defaults to `MacKeyboardFocus.None`.
	Q_PROPERTY(qs::macos::MacKeyboardFocus::Enum keyboardFocus READ keyboardFocus WRITE setKeyboardFocus NOTIFY keyboardFocusChanged);
	/// If the panel shows on every Space, and alongside fullscreen windows. Defaults to true.
	Q_PROPERTY(bool allSpaces READ allSpaces WRITE setAllSpaces NOTIFY allSpacesChanged);
	/// If the panel casts the standard window shadow. Defaults to false.
	Q_PROPERTY(bool shadow READ shadow WRITE setShadow NOTIFY shadowChanged);

	QSDOC_HIDE Q_PROPERTY(Anchors anchors READ anchors WRITE setAnchors NOTIFY anchorsChanged);
	QSDOC_HIDE Q_PROPERTY(qint32 exclusiveZone READ exclusiveZone WRITE setExclusiveZone NOTIFY exclusiveZoneChanged);
	QSDOC_HIDE Q_PROPERTY(ExclusionMode::Enum exclusionMode READ exclusionMode WRITE setExclusionMode NOTIFY exclusionModeChanged);
	QSDOC_HIDE Q_PROPERTY(Margins margins READ margins WRITE setMargins NOTIFY marginsChanged);
	QSDOC_HIDE Q_PROPERTY(bool aboveWindows READ aboveWindows WRITE setAboveWindows NOTIFY layerChanged);
	QSDOC_HIDE Q_PROPERTY(bool focusable READ focusable WRITE setFocusable NOTIFY keyboardFocusChanged);
	// clang-format on
	QML_ATTACHED(MacPanel);
	QML_ELEMENT;

public:
	explicit MacPanel(QObject* parent = nullptr);
	~MacPanel() override;
	Q_DISABLE_COPY_MOVE(MacPanel);

	void connectWindow() override;
	void trySetWidth(qint32 implicitWidth) override;
	void trySetHeight(qint32 implicitHeight) override;
	void setScreen(QuickshellScreenInfo* screen) override;
	void onPolished() override;

	[[nodiscard]] MacPanelLayer::Enum layer() const { return this->bLayer; }
	void setLayer(MacPanelLayer::Enum layer) { this->bLayer = layer; }

	[[nodiscard]] MacKeyboardFocus::Enum keyboardFocus() const { return this->bKeyboardFocus; }
	void setKeyboardFocus(MacKeyboardFocus::Enum focus) { this->bKeyboardFocus = focus; }

	[[nodiscard]] bool allSpaces() const { return this->bAllSpaces; }
	void setAllSpaces(bool allSpaces) { this->bAllSpaces = allSpaces; }

	[[nodiscard]] bool shadow() const { return this->bShadow; }
	void setShadow(bool shadow) { this->bShadow = shadow; }

	[[nodiscard]] Anchors anchors() const { return this->bAnchors; }
	void setAnchors(Anchors anchors) { this->bAnchors = anchors; }

	[[nodiscard]] qint32 exclusiveZone() const { return this->bExclusiveZone; }
	void setExclusiveZone(qint32 exclusiveZone) {
		Qt::beginPropertyUpdateGroup();
		this->bExclusiveZone = exclusiveZone;
		this->bExclusionMode = ExclusionMode::Normal;
		Qt::endPropertyUpdateGroup();
	}

	[[nodiscard]] ExclusionMode::Enum exclusionMode() const { return this->bExclusionMode; }
	void setExclusionMode(ExclusionMode::Enum mode) { this->bExclusionMode = mode; }

	[[nodiscard]] Margins margins() const { return this->bMargins; }
	void setMargins(Margins margins) { this->bMargins = margins; }

	[[nodiscard]] bool aboveWindows() const;
	void setAboveWindows(bool aboveWindows);

	[[nodiscard]] bool focusable() const;
	void setFocusable(bool focusable);

	static MacPanel* qmlAttachedProperties(QObject* object);

signals:
	void layerChanged();
	void keyboardFocusChanged();
	void allSpacesChanged();
	void shadowChanged();
	QSDOC_HIDE void anchorsChanged();
	QSDOC_HIDE void exclusiveZoneChanged();
	QSDOC_HIDE void exclusionModeChanged();
	QSDOC_HIDE void marginsChanged();

private slots:
	void onSurfaceCreated();
	void onWindowVisibleChanged();
	void updateDimensionsSlot() { this->updateDimensions(); }

private:
	void updateScreen();
	void updateDimensions(bool propagate = true);
	void updateDimensionsCb() { this->updateDimensions(); }
	void updateFlags();
	void applyNative();
	void applyNativeCb() { this->applyNative(); }
	void updatePanelStack();

	QPointer<QScreen> mTrackedScreen;
	MacPanelEventFilter eventFilter;
	EngineGeneration* stackGeneration = nullptr;

	// clang-format off
	Q_OBJECT_BINDABLE_PROPERTY_WITH_ARGS(MacPanel, MacPanelLayer::Enum, bLayer, MacPanelLayer::Top, &MacPanel::layerChanged);
	Q_OBJECT_BINDABLE_PROPERTY_WITH_ARGS(MacPanel, MacKeyboardFocus::Enum, bKeyboardFocus, MacKeyboardFocus::None, &MacPanel::keyboardFocusChanged);
	Q_OBJECT_BINDABLE_PROPERTY_WITH_ARGS(MacPanel, bool, bAllSpaces, true, &MacPanel::allSpacesChanged);
	Q_OBJECT_BINDABLE_PROPERTY(MacPanel, bool, bShadow, &MacPanel::shadowChanged);
	Q_OBJECT_BINDABLE_PROPERTY(MacPanel, Anchors, bAnchors, &MacPanel::anchorsChanged);
	Q_OBJECT_BINDABLE_PROPERTY(MacPanel, Margins, bMargins, &MacPanel::marginsChanged);
	Q_OBJECT_BINDABLE_PROPERTY(MacPanel, qint32, bExclusiveZone, &MacPanel::exclusiveZoneChanged);
	Q_OBJECT_BINDABLE_PROPERTY_WITH_ARGS(MacPanel, ExclusionMode::Enum, bExclusionMode, ExclusionMode::Auto, &MacPanel::exclusionModeChanged);
	Q_OBJECT_BINDABLE_PROPERTY(MacPanel, qint32, bcExclusiveZone);
	Q_OBJECT_BINDABLE_PROPERTY(MacPanel, Qt::Edge, bcExclusionEdge);

	QS_BINDING_SUBSCRIBE_METHOD(MacPanel, bLayer, applyNativeCb, onValueChanged);
	QS_BINDING_SUBSCRIBE_METHOD(MacPanel, bAllSpaces, applyNativeCb, onValueChanged);
	QS_BINDING_SUBSCRIBE_METHOD(MacPanel, bShadow, applyNativeCb, onValueChanged);
	QS_BINDING_SUBSCRIBE_METHOD(MacPanel, bKeyboardFocus, updateFlags, onValueChanged);
	QS_BINDING_SUBSCRIBE_METHOD(MacPanel, bAnchors, updateDimensionsCb, onValueChanged);
	QS_BINDING_SUBSCRIBE_METHOD(MacPanel, bMargins, updateDimensionsCb, onValueChanged);
	QS_BINDING_SUBSCRIBE_METHOD(MacPanel, bcExclusiveZone, updateDimensionsCb, onValueChanged);
	// clang-format on

	friend class MacPanelStack;
};

class MacPanelInterface: public PanelWindowInterface {
	Q_OBJECT;

public:
	explicit MacPanelInterface(QObject* parent = nullptr);

	void onReload(QObject* oldInstance) override;

	[[nodiscard]] ProxyWindowBase* proxyWindow() const override;

	// NOLINTBEGIN
	[[nodiscard]] Anchors anchors() const override;
	void setAnchors(Anchors anchors) override;

	[[nodiscard]] Margins margins() const override;
	void setMargins(Margins margins) override;

	[[nodiscard]] qint32 exclusiveZone() const override;
	void setExclusiveZone(qint32 exclusiveZone) override;

	[[nodiscard]] ExclusionMode::Enum exclusionMode() const override;
	void setExclusionMode(ExclusionMode::Enum exclusionMode) override;

	[[nodiscard]] bool aboveWindows() const override;
	void setAboveWindows(bool aboveWindows) override;

	[[nodiscard]] bool focusable() const override;
	void setFocusable(bool focusable) override;
	// NOLINTEND

private:
	MacPanel* panel;

	friend class MacPanel;
};

} // namespace qs::macos
