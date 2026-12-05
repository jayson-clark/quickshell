#include <AppKit/AppKit.h>
#include <qguiapplication.h>
#include <qlist.h>
#include <qqml.h>
#include <qstring.h>
#include <qtenvironmentvariables.h>

#include "../core/plugin.hpp"
#include "panel_window.hpp"

namespace {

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
