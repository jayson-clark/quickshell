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

// Returns (creating once) a subclass of `base` overriding the methods Quickshell owns.
// Overrides fall through to `base` for windows that were never configured.
Class shellSubclass(Class base) {
	static NSMutableDictionary<NSString*, Class>* cache = [NSMutableDictionary dictionary];

	auto* baseName = NSStringFromClass(base);
	if ([baseName hasPrefix:@"QSShell_"]) return base;
	if (Class cached = cache[baseName]) return cached;

	auto* name = [@"QSShell_" stringByAppendingString:baseName];
	Class cls = objc_allocateClassPair(base, name.UTF8String, 0);

	{
		SEL sel = @selector(setLevel:);
		auto* baseImp = reinterpret_cast<void (*)(id, SEL, NSWindowLevel)>(
		    class_getMethodImplementation(base, sel)
		);
		auto imp = imp_implementationWithBlock(^(id self, NSWindowLevel level) {
			if (auto* pinned = static_cast<NSNumber*>(objc_getAssociatedObject(self, &kLevel))) {
				level = pinned.integerValue;
			}
			baseImp(self, sel, level);
		});
		class_addMethod(cls, sel, imp, method_getTypeEncoding(class_getInstanceMethod(base, sel)));
	}

	{
		SEL sel = @selector(constrainFrameRect:toScreen:);
		auto* baseImp = reinterpret_cast<NSRect (*)(id, SEL, NSRect, NSScreen*)>(
		    class_getMethodImplementation(base, sel)
		);
		auto imp = imp_implementationWithBlock(^NSRect(id self, NSRect rect, NSScreen* screen) {
			if (flag(self, &kConfigured) && !flag(self, &kConstrain)) return rect;
			return baseImp(self, sel, rect, screen);
		});
		class_addMethod(cls, sel, imp, method_getTypeEncoding(class_getInstanceMethod(base, sel)));
	}

	{
		SEL sel = @selector(canBecomeKeyWindow);
		auto* baseImp =
		    reinterpret_cast<BOOL (*)(id, SEL)>(class_getMethodImplementation(base, sel));
		auto imp = imp_implementationWithBlock(^BOOL(id self) {
			if (flag(self, &kConfigured)) return flag(self, &kCanBecomeKey);
			return baseImp(self, sel);
		});
		class_addMethod(cls, sel, imp, method_getTypeEncoding(class_getInstanceMethod(base, sel)));
	}

	{
		// Shell surfaces are never the main window, which would make them part of app activation.
		SEL sel = @selector(canBecomeMainWindow);
		auto* baseImp =
		    reinterpret_cast<BOOL (*)(id, SEL)>(class_getMethodImplementation(base, sel));
		auto imp = imp_implementationWithBlock(^BOOL(id self) {
			if (flag(self, &kConfigured)) return NO;
			return baseImp(self, sel);
		});
		class_addMethod(cls, sel, imp, method_getTypeEncoding(class_getInstanceMethod(base, sel)));
	}

	objc_registerClassPair(cls);
	cache[baseName] = cls;
	return cls;
}

} // namespace

bool configureNativeWindow(QWindow* window, const NativeWindowConfig& config) {
	auto* nswindow = nativeWindow(window);
	if (nswindow == nil) return false;

	Class cls = object_getClass(nswindow);
	Class target = shellSubclass(cls);
	if (target != cls) object_setClass(nswindow, target);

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
