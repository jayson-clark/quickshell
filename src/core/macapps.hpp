#pragma once

#include <qlist.h>
#include <qpixmap.h>
#include <qsize.h>
#include <qstringlist.h>

struct ParsedDesktopEntryData;

// macOS application bundles presented as desktop entries.
namespace qs::macapps {

// Folders holding applications, including those installed by nix-darwin and home-manager.
const QStringList& applicationDirs();

// Reads every application bundle in applicationDirs() as a desktop entry.
// Safe to call from a worker thread.
void scan(QList<ParsedDesktopEntryData>& entries);

// The Finder icon of an application bundle (or any other file), or a null pixmap.
QPixmap fileIcon(const QString& path, QSize size);

} // namespace qs::macapps
