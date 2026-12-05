Public OpenPAM headers, as shipped in the macOS SDK (BSD licensed, see each file).

Some SDKs (notably the one in nixpkgs) leave out the PAM headers and libpam stub, so on
macOS Quickshell builds against these and loads the system libpam at runtime
(see `libpam.cpp`).
