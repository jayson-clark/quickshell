#include <AppKit/AppKit.h>
#include <qevent.h>
#include <qguiapplication.h>
#include <qtimer.h>
#include <qwindow.h>
#include <qlist.h>
#include <qqml.h>
#include <qstring.h>
#include <qtenvironmentvariables.h>

#include "../core/plugin.hpp"
#include "../window/proxywindow.hpp"
#include "inputmask.hpp"
#include "panel_window.hpp"

namespace {

// Brings normal windows (FloatingWindow) forward when shown. An accessory application is
// never active on its own, so without this they would open behind the frontmost app.
class WindowRaiser: public QObject {
public:
	bool eventFilter(QObject* watched, QEvent* event) override {
		if (event->type() == QEvent::Show) {
			auto* window = qobject_cast<QWindow*>(watched);
			if (window != nullptr && window->isTopLevel() && window->type() == Qt::Window) {
				QTimer::singleShot(0, window, [window] {
					if (window->handle() == nullptr) return;
					auto* view = (__bridge NSView*) reinterpret_cast<void*>(window->winId()); // NOLINT
					[NSApp activateIgnoringOtherApps:YES];
					[view.window makeKeyAndOrderFront:nil];
				});
			}
		}

		return false;
	}
};

class MacosPlugin: public QsEnginePlugin {
	QString name() override { return "macos"; }
	QList<QString> dependencies() override { return {"window"}; }

	bool applies() override { return QGuiApplication::platformName() == "cocoa"; }

	void init() override {
		// A shell is not an app the user switches to: no Dock icon, no menu bar of its own.
		// QS_MACOS_DOCK_ICON=1 keeps both, which can help when debugging.
		if (!qEnvironmentVariableIntValue("QS_MACOS_DOCK_ICON")) {
			[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
		}

		ProxyWindowBase::setInputMaskHandler(&qs::macos::applyInputMask);

		static WindowRaiser raiser;
		QGuiApplication::instance()->installEventFilter(&raiser);
	}

	void registerTypes() override {
		qmlRegisterType<qs::macos::MacPanelInterface>("Quickshell._MacOverlay", 1, 0, "PanelWindow");

		qmlRegisterModuleImport(
		    "Quickshell",
		    QQmlModuleImportModuleAny,
		    "Quickshell._MacOverlay",
		    QQmlModuleImportLatest
		);
	}
};

QS_REGISTER_PLUGIN(MacosPlugin);

} // namespace
