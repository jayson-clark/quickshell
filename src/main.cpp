#include <cstring>

#include "launch/main.hpp"

#if defined(__APPLE__) && defined(QS_SERVICE_PAM)
#include "services/pam/subprocess.hpp"
#endif

int main(int argc, char** argv) {
#if defined(__APPLE__) && defined(QS_SERVICE_PAM)
	// Must run before anything else, as the helper must not initialize Qt or Cocoa.
	if (argc > 1 && std::strcmp(argv[1], PAM_HELPER_FLAG) == 0) return pamHelperMain(argc, argv);
#endif

	return qs::launch::main(argc, argv);
}
