#include "nativewindow.hpp"

#include <AppKit/AppKit.h>
#include <objc/runtime.h>
#include <qwindow.h>

namespace qs::macos {

namespace {

// Associated object keys. Only their addresses matter.
char kConfigured = 0; // NOLINT
char kLevel = 0;      // NOLINT
char kCanBecomeKey = 0; // NOLINT
char kConstrain = 0;  // NOLINT

NSWindow* nativeWindow(QWindow* window) {
	if (window == nullptr || window->handle() == nullptr) return nil;
	auto* view = (__bridge NSView*) reinterpret_cast<void*>(window->winId()); // NOLINT
	return view.window;
}

bool flag(id object, const void* key) {
	return [static_cast<NSNumber*>(objc_getAssociatedObject(object, key)) boolValue];
}

// Installs the methods Quickshell owns on `cls` itself, once per class. Each override
// falls through to the previous implementation for windows that were never configured.
//
// Windows are not moved to a subclass with object_setClass: Cocoa's key-value
// observing swaps the class of observed windows too, and replacing its class
// breaks observer removal, which then throws while Qt destroys the window.
void installOverrides(Class cls) {
	static NSMutableSet<Class>* patched = [NSMutableSet set];
	if ([patched containsObject:cls]) return;
	[patched addObject:cls];

	auto install = [cls](SEL sel, id block) {
		const char* types = method_getTypeEncoding(class_getInstanceMethod(cls, sel));
		class_replaceMethod(cls, sel, imp_implementationWithBlock(block), types);
	};

	{
		SEL sel = @selector(setLevel:);
		auto* baseImp = reinterpret_cast<void (*)(id, SEL, NSWindowLevel)>(
		    class_getMethodImplementation(cls, sel)
		);
		install(sel, ^(id self, NSWindowLevel level) {
			if (auto* pinned = static_cast<NSNumber*>(objc_getAssociatedObject(self, &kLevel))) {
				level = pinned.integerValue;
			}
			baseImp(self, sel, level);
		});
	}

	{
		SEL sel = @selector(constrainFrameRect:toScreen:);
		auto* baseImp = reinterpret_cast<NSRect (*)(id, SEL, NSRect, NSScreen*)>(
		    class_getMethodImplementation(cls, sel)
		);
		install(sel, ^NSRect(id self, NSRect rect, NSScreen* screen) {
			if (flag(self, &kConfigured) && !flag(self, &kConstrain)) return rect;
			return baseImp(self, sel, rect, screen);
		});
	}

	{
		SEL sel = @selector(canBecomeKeyWindow);
		auto* baseImp =
		    reinterpret_cast<BOOL (*)(id, SEL)>(class_getMethodImplementation(cls, sel));
		install(sel, ^BOOL(id self) {
			if (flag(self, &kConfigured)) return flag(self, &kCanBecomeKey);
			return baseImp(self, sel);
		});
	}

	{
		// Shell surfaces are never the main window, which would make them part of app activation.
		SEL sel = @selector(canBecomeMainWindow);
		auto* baseImp =
		    reinterpret_cast<BOOL (*)(id, SEL)>(class_getMethodImplementation(cls, sel));
		install(sel, ^BOOL(id self) {
			if (flag(self, &kConfigured)) return NO;
			return baseImp(self, sel);
		});
	}
}

} // namespace

bool configureNativeWindow(QWindow* window, const NativeWindowConfig& config) {
	auto* nswindow = nativeWindow(window);
	if (nswindow == nil) return false;

	// -class, unlike object_getClass, sees through key-value observing's subclass.
	installOverrides([nswindow class]);

	auto policy = OBJC_ASSOCIATION_RETAIN_NONATOMIC;
	objc_setAssociatedObject(nswindow, &kConfigured, @YES, policy);
	objc_setAssociatedObject(nswindow, &kLevel, @(config.level), policy);
	objc_setAssociatedObject(nswindow, &kCanBecomeKey, @(config.canBecomeKey), policy);
	objc_setAssociatedObject(nswindow, &kConstrain, @(config.constrainToScreen), policy);

	// Goes through the override, which applies the pinned level.
	nswindow.level = config.level;
	return true;
}

void makeKeyWindow(QWindow* window) {
	auto* nswindow = nativeWindow(window);
	if (nswindow == nil) return;
	[nswindow makeKeyWindow];
}

} // namespace qs::macos
