#pragma once

#include <qhash.h>
#include <qobject.h>
#include <qpointer.h>
#include <qqmlengine.h>
#include <qqmlintegration.h>
#include <qrect.h>
#include <qtimer.h>
#include <qtmetamacros.h>
#include <qtypes.h>

#include "../core/doc.hpp"
#include "../core/model.hpp"
#include "apps.hpp"

namespace qs::macos {

///! A window of another application.
/// See @@MacWindows.
class MacWindow: public QObject {
	Q_OBJECT;
	/// The window server id. Stable for the lifetime of the window, and the id window
	/// managers such as yabai, AeroSpace and Rift use.
	Q_PROPERTY(quint32 id READ id CONSTANT);
	/// The application owning the window.
	Q_PROPERTY(qs::macos::MacApp* app READ app CONSTANT);
	/// The window title. Empty unless @@MacPermissions.screenRecording is granted.
	Q_PROPERTY(QString title READ title NOTIFY titleChanged);
	/// The window frame in global logical coordinates, as used for screens.
	Q_PROPERTY(QRect geometry READ geometry NOTIFY geometryChanged);
	/// If the window is the focused window of the frontmost application.
	Q_PROPERTY(bool focused READ focused NOTIFY focusedChanged);
	QML_ELEMENT;
	QML_UNCREATABLE("MacWindows can only be obtained from MacWindows");

public:
	MacWindow(QObject* parent, quint32 id, MacApp* app): QObject(parent), mId(id), mApp(app) {}

	[[nodiscard]] quint32 id() const { return this->mId; }
	[[nodiscard]] MacApp* app() const { return this->mApp; }
	[[nodiscard]] QString title() const { return this->mTitle; }
	[[nodiscard]] QRect geometry() const { return this->mGeometry; }
	[[nodiscard]] bool focused() const { return this->mFocused; }

	/// Focuses the window, bringing its application to the front.
	/// Raising a specific window needs @@MacPermissions.accessibility; without it,
	/// the whole application is activated.
	Q_INVOKABLE void activate() const;

	void setTitle(const QString& title);
	void setGeometry(const QRect& geometry);
	void setFocused(bool focused);

signals:
	void titleChanged();
	void geometryChanged();
	void focusedChanged();

private:
	quint32 mId;
	QPointer<MacApp> mApp;
	QString mTitle;
	QRect mGeometry;
	bool mFocused = false;
};

///! Windows of other applications.
/// Normal windows on the current Space(s), front to back, of the applications in @@MacApps.
///
/// Updates as windows open, close, move and retitle. Changes are reported immediately when
/// @@MacPermissions.accessibility is granted, and noticed within a second otherwise.
class MacWindows: public QObject {
	Q_OBJECT;
	/// Windows from front to back.
	QSDOC_TYPE_OVERRIDE(ObjectModel<qs::macos::MacWindow>*);
	Q_PROPERTY(UntypedObjectModel* windows READ windows CONSTANT);
	/// The focused window, if it belongs to an application in @@MacApps.
	Q_PROPERTY(qs::macos::MacWindow* focused READ focused NOTIFY focusedChanged);
	QML_ELEMENT;
	QML_SINGLETON;

public:
	static MacWindows* instance();
	static MacWindows* create(QQmlEngine* /*engine*/, QJSEngine* /*jsEngine*/) { return instance(); }

	[[nodiscard]] ObjectModel<MacWindow>* windows() { return &this->mWindows; }
	[[nodiscard]] MacWindow* focused() const { return this->mFocused; }

	/// Reads the window list again right away. Useful after asking a window manager
	/// to move windows, to show the result without waiting for the next update.
	Q_INVOKABLE void refresh();

	// Coalesces bursts of change events into one refresh.
	void scheduleRefresh();

signals:
	void focusedChanged();

private:
	explicit MacWindows(QObject* parent = nullptr);
	void observeApps();

	ObjectModel<MacWindow> mWindows {this};
	QHash<quint32, MacWindow*> mById;
	QPointer<MacWindow> mFocused;
	QTimer mCoalesce;
	QTimer mPoll;
	void* mObservers = nullptr; // NSMutableDictionary<pid, AXObserver>
};

} // namespace qs::macos
