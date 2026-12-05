#pragma once

#include <iostream> // NOLINT std::cout

#include <security/pam_appl.h>

#include "ipc.hpp"

// endls are intentional as it makes debugging much easier when the buffer actually flushes.
// NOLINTBEGIN
#define logIf(log)                                                                                 \
	if (log) std::cout << "quickshell.service.pam.subprocess: "
// NOLINTEND

#ifdef __APPLE__
// On macOS the pam subprocess is a fresh quickshell process started with this flag,
// talking over these file descriptors. See PamConversation::createSubprocess.
constexpr const char* PAM_HELPER_FLAG = "--internal-pam-helper";
constexpr int PAM_HELPER_FD_IN = 3;
constexpr int PAM_HELPER_FD_OUT = 4;

int pamHelperMain(int argc, char** argv);
#endif

class PamSubprocess {
public:
	explicit PamSubprocess(bool log, int fdIn, int fdOut): log(log), pipes(fdIn, fdOut) {}
	PamIpcExitCode exec(const char* configDir, const char* config, const char* user);
	void sendCode(PamIpcExitCode code);

private:
	static int conversation(
	    int msgCount,
	    const pam_message** msgArray,
	    pam_response** responseArray,
	    void* appdata
	);

	bool log;
	PamIpcPipes pipes;
};
