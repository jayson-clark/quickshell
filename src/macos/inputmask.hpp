#pragma once

#include <qregion.h>

class QWindow;

namespace qs::macos {

// Input-only window masks.
//
// QWindow::setMask on macOS clips rendering as well as input, while Quickshell masks only
// affect input. macOS has no input-only window shape, so this tracks the pointer and makes
// a window ignore mouse events whenever the pointer is outside its mask.
bool applyInputMask(QWindow* window, const QRegion& region, bool masked);

} // namespace qs::macos
