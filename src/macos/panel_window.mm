#include "panel_window.hpp"
#include <map>

#include <AppKit/AppKit.h>
#include <CoreGraphics/CoreGraphics.h>
#include <qevent.h>
#include <qlist.h>
#include <qqmlengine.h>
#include <qquickwindow.h>
#include <qscreen.h>

#include "../core/generation.hpp"
#include "../core/qmlscreen.hpp"
#include "../window/proxywindow.hpp"
#include "nativewindow.hpp"

namespace qs::macos {

namespace {

NSWindow* nativeWindow(QWindow* window) {
	if (window == nullptr || window->handle() == nullptr) return nil;
	auto* view = (__bridge NSView*) reinterpret_cast<void*>(window->winId()); // NOLINT
	return view.window;
}

NSWindowLevel levelFor(MacPanelLayer::Enum layer) {
	switch (layer) {
	case MacPanelLayer::Background: return CGWindowLevelForKey(kCGDesktopWindowLevelKey);
	// Just below normal windows, so above desktop icons and widgets whatever level they use.
	case MacPanelLayer::Bottom: return NSNormalWindowLevel - 1;
	case MacPanelLayer::Top: return NSFloatingWindowLevel;
	case MacPanelLayer::Overlay: return NSScreenSaverWindowLevel;
	}
	return NSFloatingWindowLevel;
}

} // namespace

// Panels of a generation, in creation order. Each panel is offset by the exclusive zones
// of the panels before it on the same screen and layer, as macOS has no way to reserve space.
class MacPanelStack {
public:
	static MacPanelStack* instance() {
		static auto* stack = new MacPanelStack(); // NOLINT
		return stack;
	}

	[[nodiscard]] const QList<MacPanel*>& panels(MacPanel* panel) {
		return this->mPanels[panel->stackGeneration];
	}

	void addPanel(MacPanel* panel) {
		panel->stackGeneration = EngineGeneration::findObjectGeneration(panel);
		auto& panels = this->mPanels[panel->stackGeneration];
		if (!panels.contains(panel)) panels.push_back(panel);
	}

	void removePanel(MacPanel* panel) {
		if (!panel->stackGeneration) return;
		auto it = this->mPanels.find(panel->stackGeneration);
		if (it == this->mPanels.end()) return;

		if (it->second.removeOne(panel)) {
			if (it->second.isEmpty()) {
				this->mPanels.erase(it);
				return;
			}

			for (auto* other: it->second) other->updateDimensions(false);
		}
	}

	void updateLowerDimensions(MacPanel* from) {
		if (!from->stackGeneration) return;
		auto found = false;
		for (auto* panel: this->mPanels[from->stackGeneration]) {
			if (panel == from) found = true;
			else if (found) panel->updateDimensions(false);
		}
	}

private:
	std::map<EngineGeneration*, QList<MacPanel*>> mPanels;
};

bool MacPanelEventFilter::eventFilter(QObject* watched, QEvent* event) {
	if (event->type() == QEvent::PlatformSurface) {
		auto* surfaceEvent = static_cast<QPlatformSurfaceEvent*>(event); // NOLINT
		if (surfaceEvent->surfaceEventType() == QPlatformSurfaceEvent::SurfaceCreated) {
			emit this->surfaceCreated();
		}
	}

	return this->QObject::eventFilter(watched, event);
}

MacPanel::MacPanel(QObject* parent): ProxyWindowBase(parent) {
	QObject::connect(
	    &this->eventFilter,
	    &MacPanelEventFilter::surfaceCreated,
	    this,
	    &MacPanel::onSurfaceCreated
	);

	this->bcExclusiveZone.setBinding([this]() -> qint32 {
		switch (this->bExclusionMode.value()) {
		case ExclusionMode::Ignore: return 0;
		case ExclusionMode::Normal: return this->bExclusiveZone;
		case ExclusionMode::Auto: {
			auto edge = this->bcExclusionEdge.value();
			auto margins = this->bMargins.value();

			if (edge == Qt::TopEdge || edge == Qt::BottomEdge) {
				return this->bImplicitHeight + margins.top + margins.bottom;
			} else if (edge == Qt::LeftEdge || edge == Qt::RightEdge) {
				return this->bImplicitWidth + margins.left + margins.right;
			}
			return 0;
		}
		}
		return 0;
	});

	this->bcExclusionEdge.setBinding([this] { return this->bAnchors.value().exclusionEdge(); });
}

MacPanel::~MacPanel() { MacPanelStack::instance()->removePanel(this); }

MacPanel* MacPanel::qmlAttachedProperties(QObject* object) {
	if (auto* iface = qobject_cast<MacPanelInterface*>(object)) return iface->panel;
	return nullptr;
}

void MacPanel::connectWindow() {
	this->ProxyWindowBase::connectWindow();

	this->window->installEventFilter(&this->eventFilter);
	QObject::connect(
	    this->window,
	    &QWindow::visibleChanged,
	    this,
	    &MacPanel::onWindowVisibleChanged
	);

	this->updateFlags();
	this->updateScreen();

	if (this->window->handle() != nullptr) {
		this->onSurfaceCreated();
		this->updatePanelStack();
	}
}

void MacPanel::onSurfaceCreated() {
	this->updateDimensions();
	this->applyNative();
}

void MacPanel::onWindowVisibleChanged() {
	this->updatePanelStack();
	// Qt reapplies its own window level when a window is shown.
	this->applyNative();
}

void MacPanel::updateFlags() {
	if (this->window == nullptr) return;

	// Tool windows are backed by NSPanel, which can take keyboard focus without activating the app.
	auto flags = Qt::Tool | Qt::FramelessWindowHint | Qt::NoDropShadowWindowHint;

	// Changing flags may recreate the native window, which reapplies native state
	// through onSurfaceCreated.
	if (this->window->flags() != flags) this->window->setFlags(flags);
	this->applyNative();
}

void MacPanel::applyNative() {
	auto configured = configureNativeWindow(
	    this->window,
	    {
	        .level = levelFor(this->bLayer),
	        .canBecomeKey = this->bKeyboardFocus != MacKeyboardFocus::None,
	    }
	);
	if (!configured) return;

	auto* nswindow = nativeWindow(this->window);
	nswindow.hasShadow = this->bShadow;

	NSWindowCollectionBehavior behavior = NSWindowCollectionBehaviorIgnoresCycle;
	if (this->bAllSpaces) {
		behavior |= NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary
		          | NSWindowCollectionBehaviorFullScreenAuxiliary;
	} else {
		behavior |= NSWindowCollectionBehaviorFullScreenNone;
	}
	nswindow.collectionBehavior = behavior;

	if ([nswindow isKindOfClass:[NSPanel class]]) {
		auto* panel = (NSPanel*) nswindow; // NOLINT
		// Qt hides tool windows when the application deactivates; a shell never wants that.
		panel.hidesOnDeactivate = NO;
		// Taking keyboard focus must not steal activation (and the menu bar) from the frontmost app.
		panel.styleMask |= NSWindowStyleMaskNonactivatingPanel;
		panel.becomesKeyOnlyIfNeeded = this->bKeyboardFocus != MacKeyboardFocus::Exclusive;
	}

	if (this->bKeyboardFocus == MacKeyboardFocus::Exclusive && this->window->isVisible()) {
		[nswindow makeKeyWindow];
	}
}

void MacPanel::trySetWidth(qint32 implicitWidth) {
	if (!this->bAnchors.value().horizontalConstraint()) {
		this->ProxyWindowBase::trySetWidth(implicitWidth);
		this->updateDimensions();
	}
}

void MacPanel::trySetHeight(qint32 implicitHeight) {
	if (!this->bAnchors.value().verticalConstraint()) {
		this->ProxyWindowBase::trySetHeight(implicitHeight);
		this->updateDimensions();
	}
}

void MacPanel::setScreen(QuickshellScreenInfo* screen) {
	this->ProxyWindowBase::setScreen(screen);
	this->updateScreen();
}

void MacPanel::onPolished() { this->ProxyWindowBase::onPolished(); }

void MacPanel::updateScreen() {
	auto* screen = this->mScreen ? this->mScreen : (this->window ? this->window->screen() : nullptr);
	if (screen == this->mTrackedScreen) return;

	if (this->mTrackedScreen != nullptr) QObject::disconnect(this->mTrackedScreen, nullptr, this, nullptr);
	this->mTrackedScreen = screen;

	if (screen != nullptr) {
		QObject::connect(screen, &QScreen::geometryChanged, this, &MacPanel::updateDimensionsSlot);
	}

	this->updateDimensions();
}

void MacPanel::updatePanelStack() {
	if (this->window != nullptr && this->window->isVisible()) {
		MacPanelStack::instance()->addPanel(this);
	} else {
		MacPanelStack::instance()->removePanel(this);
	}
}

void MacPanel::updateDimensions(bool propagate) {
	if (this->window == nullptr || this->window->handle() == nullptr
	    || this->mTrackedScreen == nullptr)
		return;

	auto area = this->mTrackedScreen->geometry();

	if (this->bExclusionMode != ExclusionMode::Ignore) {
		for (auto* panel: MacPanelStack::instance()->panels(this)) {
			if (panel == this) break;
			if (panel->bLayer != this->bLayer) continue;
			if (panel->mTrackedScreen != this->mTrackedScreen) continue;

			auto edge = panel->bcExclusionEdge.value();
			auto zone = panel->bcExclusiveZone.value();

			area.adjust(
			    edge == Qt::LeftEdge ? zone : 0,
			    edge == Qt::TopEdge ? zone : 0,
			    edge == Qt::RightEdge ? -zone : 0,
			    edge == Qt::BottomEdge ? -zone : 0
			);
		}
	}

	auto anchors = this->bAnchors.value();
	auto margins = this->bMargins.value();
	auto geometry = QRect();

	if (anchors.horizontalConstraint()) {
		geometry.setX(area.x() + margins.left);
		geometry.setWidth(area.width() - margins.left - margins.right);
	} else {
		if (anchors.mLeft) geometry.setX(area.x() + margins.left);
		else if (anchors.mRight)
			geometry.setX(area.x() + area.width() - this->implicitWidth() - margins.right);
		else geometry.setX(area.x() + area.width() / 2 - this->implicitWidth() / 2);
		geometry.setWidth(this->implicitWidth());
	}

	if (anchors.verticalConstraint()) {
		geometry.setY(area.y() + margins.top);
		geometry.setHeight(area.height() - margins.top - margins.bottom);
	} else {
		if (anchors.mTop) geometry.setY(area.y() + margins.top);
		else if (anchors.mBottom)
			geometry.setY(area.y() + area.height() - this->implicitHeight() - margins.bottom);
		else geometry.setY(area.y() + area.height() / 2 - this->implicitHeight() / 2);
		geometry.setHeight(this->implicitHeight());
	}

	if (this->window->geometry() != geometry) this->window->setGeometry(geometry);
	if (propagate) MacPanelStack::instance()->updateLowerDimensions(this);
}

bool MacPanel::aboveWindows() const { return this->bLayer >= MacPanelLayer::Top; }

void MacPanel::setAboveWindows(bool aboveWindows) {
	this->bLayer = aboveWindows ? MacPanelLayer::Top : MacPanelLayer::Bottom;
}

bool MacPanel::focusable() const { return this->bKeyboardFocus != MacKeyboardFocus::None; }

void MacPanel::setFocusable(bool focusable) {
	this->bKeyboardFocus = focusable ? MacKeyboardFocus::OnDemand : MacKeyboardFocus::None;
}

// MacPanelInterface

MacPanelInterface::MacPanelInterface(QObject* parent)
    : PanelWindowInterface(parent)
    , panel(new MacPanel(this)) {
	this->connectSignals();

	// clang-format off
	QObject::connect(this->panel, &MacPanel::anchorsChanged, this, &MacPanelInterface::anchorsChanged);
	QObject::connect(this->panel, &MacPanel::marginsChanged, this, &MacPanelInterface::marginsChanged);
	QObject::connect(this->panel, &MacPanel::exclusiveZoneChanged, this, &MacPanelInterface::exclusiveZoneChanged);
	QObject::connect(this->panel, &MacPanel::exclusionModeChanged, this, &MacPanelInterface::exclusionModeChanged);
	QObject::connect(this->panel, &MacPanel::layerChanged, this, &MacPanelInterface::aboveWindowsChanged);
	QObject::connect(this->panel, &MacPanel::keyboardFocusChanged, this, &MacPanelInterface::focusableChanged);
	// clang-format on
}

void MacPanelInterface::onReload(QObject* oldInstance) {
	QQmlEngine::setContextForObject(this->panel, QQmlEngine::contextForObject(this));

	auto* old = qobject_cast<MacPanelInterface*>(oldInstance);
	this->panel->reload(old != nullptr ? old->panel : nullptr);
}

ProxyWindowBase* MacPanelInterface::proxyWindow() const { return this->panel; }

// NOLINTBEGIN
#define proxyPair(type, get, set)                                                                  \
	type MacPanelInterface::get() const { return this->panel->get(); }                               \
	void MacPanelInterface::set(type value) { this->panel->set(value); }

proxyPair(Anchors, anchors, setAnchors);
proxyPair(Margins, margins, setMargins);
proxyPair(qint32, exclusiveZone, setExclusiveZone);
proxyPair(ExclusionMode::Enum, exclusionMode, setExclusionMode);
proxyPair(bool, focusable, setFocusable);
proxyPair(bool, aboveWindows, setAboveWindows);

#undef proxyPair
// NOLINTEND

} // namespace qs::macos
