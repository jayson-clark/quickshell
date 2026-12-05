#include "macapps.hpp"

#include <AppKit/AppKit.h>
#include <qdir.h>
#include <qimage.h>
#include <qset.h>

#include "desktopentry.hpp"

namespace qs::macapps {

namespace {

QString str(id value) {
	return [value isKindOfClass:[NSString class]] ? QString::fromNSString(value) : QString();
}

bool truthy(id value) {
	if ([value isKindOfClass:[NSNumber class]]) return [value boolValue];
	if ([value isKindOfClass:[NSString class]]) return [value boolValue];
	return false;
}

void readBundle(const QString& path, QList<ParsedDesktopEntryData>& entries) {
	@autoreleasepool {
		auto* bundle = [NSBundle bundleWithPath:path.toNSString()];
		if (bundle == nil) return;

		NSDictionary* info = bundle.infoDictionary;
		NSDictionary* localized = bundle.localizedInfoDictionary;

		auto data = ParsedDesktopEntryData();
		data.id = str(bundle.bundleIdentifier);
		if (data.id.isEmpty()) data.id = path;

		// The name Finder shows, which follows the system language ("System Settings").
		auto displayName = QString::fromNSString([NSFileManager.defaultManager displayNameAtPath:path.toNSString()]);
		if (displayName.endsWith(".app")) displayName.chop(4);
		data.name = displayName;

		// Other names the app is known by help searching (e.g. a renamed or localized app).
		auto aliases = QSet<QString>();
		for (NSString* key in @[@"CFBundleDisplayName", @"CFBundleName"]) {
			aliases.insert(str(localized[key]));
			aliases.insert(str(info[key]));
		}
		aliases.insert(QFileInfo(path).completeBaseName());
		aliases.remove(QString());
		aliases.remove(data.name);
		data.keywords = aliases.values();

		data.startupClass = data.id;
		data.icon = path;
		data.noDisplay = truthy(info[@"LSUIElement"]) || truthy(info[@"LSBackgroundOnly"]);

		auto category = str(info[@"LSApplicationCategoryType"]);
		if (!category.isEmpty()) {
			// "public.app-category.developer-tools" -> "developer-tools"
			data.categories.append(category.section('.', -1));
		}

		data.command = {"/usr/bin/open", "-a", path};
		data.execString = "open -a \"" + path + '"';
		entries.append(std::move(data));
	}
}

void scanDir(const QString& path, int depth, QList<ParsedDesktopEntryData>& entries) {
	auto dir = QDir(path);
	// Some system apps (e.g. Safari) are symlinks into a cryptex that carry the hidden flag.
	auto children = dir.entryInfoList(QDir::Dirs | QDir::Hidden | QDir::NoDotAndDotDot);

	for (const auto& child: children) {
		if (child.fileName().startsWith('.')) continue;
		if (child.suffix() == "app") readBundle(child.absoluteFilePath(), entries);
		// Vendor folders such as "/Applications/Utilities" or "Microsoft Office".
		else if (depth > 0) scanDir(child.absoluteFilePath(), depth - 1, entries);
	}
}

} // namespace

const QStringList& applicationDirs() {
	static const auto dirs = [] {
		auto home = QDir::homePath();
		auto candidates = QStringList {
		    "/System/Applications",
		    "/Applications",
		    "/Applications/Nix Apps",
		    home + "/Applications",
		    home + "/Applications/Home Manager Apps",
		};

		QStringList existing;
		for (const auto& dir: candidates)
			if (QFileInfo(dir).isDir()) existing.append(QFileInfo(dir).canonicalFilePath());
		existing.removeDuplicates();
		return existing;
	}();

	return dirs;
}

void scan(QList<ParsedDesktopEntryData>& entries) {
	// Later entries replace earlier ones with the same bundle id, so user installs win.
	for (const auto& dir: applicationDirs()) scanDir(dir, 1, entries);

	// Finder lives outside the application folders.
	readBundle("/System/Library/CoreServices/Finder.app", entries);
}

QPixmap fileIcon(const QString& path, QSize size) {
	@autoreleasepool {
		if (!QFileInfo::exists(path)) return QPixmap();

		auto* image = [NSWorkspace.sharedWorkspace iconForFile:path.toNSString()];
		if (image == nil) return QPixmap();

		// Rendered at 2x so icons stay sharp on Retina screens.
		auto scale = 2;
		auto pixelSize = size * scale;
		auto qimage = QImage(pixelSize, QImage::Format_ARGB32_Premultiplied);
		qimage.fill(Qt::transparent);

		auto* colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
		auto* context = CGBitmapContextCreate(
		    qimage.bits(),
		    pixelSize.width(),
		    pixelSize.height(),
		    8,
		    qimage.bytesPerLine(),
		    colorSpace,
		    static_cast<uint32_t>(kCGImageAlphaPremultipliedFirst) | static_cast<uint32_t>(kCGBitmapByteOrder32Little)
		);
		CGColorSpaceRelease(colorSpace);
		if (context == nullptr) return QPixmap();

		auto* graphics = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
		[NSGraphicsContext saveGraphicsState];
		NSGraphicsContext.currentContext = graphics;
		[image drawInRect:NSMakeRect(0, 0, pixelSize.width(), pixelSize.height())
		         fromRect:NSZeroRect
		        operation:NSCompositingOperationCopy
		         fraction:1.0];
		[NSGraphicsContext restoreGraphicsState];
		CGContextRelease(context);

		auto pixmap = QPixmap::fromImage(std::move(qimage));
		pixmap.setDevicePixelRatio(scale);
		return pixmap;
	}
}

} // namespace qs::macapps
