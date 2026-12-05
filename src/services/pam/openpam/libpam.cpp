// The PAM functions Quickshell uses, resolved from the system libpam at runtime.
//
// Not every macOS SDK ships a libpam stub to link against (the nixpkgs one does not),
// while every macOS install has /usr/lib/libpam.2.dylib.

#include <cstdio>
#include <cstdlib>

#include <dlfcn.h>
#include <security/pam_appl.h>

namespace {

void* symbol(const char* name) {
	static void* lib = dlopen("/usr/lib/libpam.2.dylib", RTLD_NOW | RTLD_LOCAL);
	void* sym = lib != nullptr ? dlsym(lib, name) : nullptr;
	if (sym == nullptr) {
		fprintf(stderr, "quickshell: cannot load %s from libpam: %s\n", name, dlerror());
		abort();
	}
	return sym;
}

template <typename F>
F* resolve(const char* name) {
	return reinterpret_cast<F*>(symbol(name)); // NOLINT
}

} // namespace

extern "C" {

int pam_start(const char* service, const char* user, const struct pam_conv* conv, pam_handle_t** handle) {
	static auto* fn = resolve<decltype(pam_start)>("pam_start");
	return fn(service, user, conv, handle);
}

int pam_authenticate(pam_handle_t* handle, int flags) {
	static auto* fn = resolve<decltype(pam_authenticate)>("pam_authenticate");
	return fn(handle, flags);
}

int pam_end(pam_handle_t* handle, int status) {
	static auto* fn = resolve<decltype(pam_end)>("pam_end");
	return fn(handle, status);
}

const char* pam_strerror(const pam_handle_t* handle, int error) {
	static auto* fn = resolve<decltype(pam_strerror)>("pam_strerror");
	return fn(handle, error);
}

} // extern "C"
