{
  lib,
  nix-gitignore,
  pkgs,
  stdenv,
  keepDebugInfo,

  pkg-config,
  cmake,
  ninja,
  spirv-tools,
  qt6,
  cpptrace ? null,
  libunwind,
  libdwarf,
  jemalloc,
  cli11,
  wayland,
  wayland-protocols,
  wayland-scanner,
  xorg,
  libxcb ? xorg.libxcb,
  libdrm,
  libgbm ? null,
  vulkan-headers,
  pipewire,
  pam,
  polkit,
  glib,
  makeWrapper,
  apple-sdk_15 ? null,

  gitRev ? (let
    headExists = builtins.pathExists ./.git/HEAD;
    headContent = builtins.readFile ./.git/HEAD;
  in if headExists
     then (let
       matches = builtins.match "ref: refs/heads/(.*)\n" headContent;
     in if matches != null
        then builtins.readFile ./.git/refs/heads/${builtins.elemAt matches 0}
        else headContent)
     else "unknown"),

  debug ? false,
  withCrashReporter ? true,
  withJemalloc ? true, # masks heap fragmentation
  withQtSvg ? true,
  # WebP/TIFF/... decoders. macOS Now Playing artwork from browsers is usually WebP.
  withQtImageFormats ? stdenv.hostPlatform.isDarwin,
  withWayland ? true,
  withX11 ? true,
  withPipewire ? true,
  withPam ? true,
  withHyprland ? true,
  withI3 ? true,
  withPolkit ? true,
  withNetworkManager ? true,
}: let
  isDarwin = stdenv.hostPlatform.isDarwin;
  linuxOnly = feature: feature && !isDarwin;

  withCrashHandler = linuxOnly withCrashReporter && cpptrace != null && lib.strings.compareVersions cpptrace.version "0.7.2" >= 0;
  useJemalloc = linuxOnly withJemalloc;
  useWayland = linuxOnly withWayland;
  useX11 = linuxOnly withX11;
  usePipewire = linuxOnly withPipewire;
  usePolkit = linuxOnly withPolkit;
  useHyprland = linuxOnly withHyprland;
  useI3 = linuxOnly withI3;
  useNetworkManager = linuxOnly withNetworkManager;

  qtModules = [ qt6.qtbase qt6.qtdeclarative ]
    ++ lib.optional withQtSvg qt6.qtsvg
    ++ lib.optional withQtImageFormats qt6.qtimageformats;

  unwrapped = stdenv.mkDerivation {
    pname = "quickshell${lib.optionalString debug "-debug"}";
    version = "0.3.2";
    src = nix-gitignore.gitignoreSource "/default.nix\n" ./.;

    dontWrapQtApps = true; # see wrappers

    nativeBuildInputs = [
      cmake
      ninja
      spirv-tools
      pkg-config
    ]
    ++ lib.optional (useWayland && lib.strings.compareVersions qt6.qtbase.version "6.10.0" == -1) qt6.qtwayland
    ++ lib.optionals useWayland [
      qt6.qtwayland # qtwaylandscanner required at build time
      wayland-scanner
    ];

    buildInputs = qtModules ++ [ cli11 ]
    ++ lib.optional (!isDarwin) libdrm
    # Newer than the default SDK, for the macOS APIs the native backends use.
    ++ lib.optional (isDarwin && apple-sdk_15 != null) apple-sdk_15
    ++ lib.optional withCrashHandler (cpptrace.overrideAttrs (prev: {
      cmakeFlags = prev.cmakeFlags ++ [
        "-DCPPTRACE_UNWIND_WITH_LIBUNWIND=TRUE"
      ];
      buildInputs = prev.buildInputs ++ [ libunwind ];
    }))
    ++ lib.optional useJemalloc jemalloc
    ++ lib.optional (useWayland && lib.strings.compareVersions qt6.qtbase.version "6.10.0" == -1) qt6.qtwayland
    ++ lib.optionals useWayland [ wayland wayland-protocols ]
    ++ lib.optionals (useWayland && libgbm != null) [ libgbm vulkan-headers ]
    ++ lib.optional useX11 libxcb
    # macOS has its own (Open)PAM in the SDK.
    ++ lib.optional (withPam && !isDarwin) pam
    ++ lib.optional usePipewire pipewire
    ++ lib.optionals usePolkit [ polkit glib ];

    cmakeBuildType = if debug then "Debug" else "RelWithDebInfo";

    cmakeFlags = [
      (lib.cmakeFeature "DISTRIBUTOR" "Official-Nix-Flake")
      (lib.cmakeFeature "INSTALL_QML_PREFIX" qt6.qtbase.qtQmlPrefix)
      (lib.cmakeBool "DISTRIBUTOR_DEBUGINFO_AVAILABLE" true)
      (lib.cmakeFeature "GIT_REVISION" gitRev)
      (lib.cmakeBool "CRASH_HANDLER" withCrashHandler)
      (lib.cmakeBool "USE_JEMALLOC" useJemalloc)
      (lib.cmakeBool "WAYLAND" useWayland)
      (lib.cmakeBool "SCREENCOPY" (libgbm != null))
      (lib.cmakeBool "SERVICE_PIPEWIRE" usePipewire)
      (lib.cmakeBool "SERVICE_PAM" withPam)
      (lib.cmakeBool "SERVICE_NETWORKMANAGER" useNetworkManager)
      (lib.cmakeBool "SERVICE_POLKIT" usePolkit)
      (lib.cmakeBool "HYPRLAND" useHyprland)
      (lib.cmakeBool "I3" useI3)
      (lib.cmakeBool "X11" useX11)
    ]
    ++ lib.optionals isDarwin [
      # DBus based services have no macOS counterpart; Quickshell.Macos provides them.
      (lib.cmakeBool "SERVICE_STATUS_NOTIFIER" false)
      (lib.cmakeBool "SERVICE_MPRIS" false)
      (lib.cmakeBool "SERVICE_UPOWER" false)
      (lib.cmakeBool "SERVICE_NOTIFICATIONS" false)
      (lib.cmakeBool "SERVICE_GREETD" false)
      (lib.cmakeBool "BLUETOOTH" false)
      # No codesign in the build sandbox. Sign the installed app with a stable identity
      # instead (see the nix-darwin module), so permission grants survive updates.
      (lib.cmakeFeature "QS_CODESIGN_IDENTITY" "")
    ];

    # How to get debuginfo in gdb from a release build:
    # 1. build `quickshell.debug`
    # 2. set NIX_DEBUG_INFO_DIRS="<quickshell.debug store path>/lib/debug"
    # 3. launch gdb / coredumpctl and debuginfo will work
    separateDebugInfo = !debug && !isDarwin;
    dontStrip = debug;

    meta = with lib; {
      homepage = "https://quickshell.org";
      description = "Flexbile QtQuick based desktop shell toolkit";
      license = licenses.lgpl3Only;
      platforms = platforms.linux ++ platforms.darwin;
      mainProgram = "quickshell";
    };
  };

  # What a Qt wrapper would set: where the Qt plugins and QML modules are.
  # Whatever starts Quickshell.app directly (e.g. a launchd agent) must set these.
  qtEnvironment = modules: {
    QT_PLUGIN_PATH = lib.makeSearchPath qt6.qtbase.qtPluginPrefix modules;
    QML_IMPORT_PATH = lib.makeSearchPath qt6.qtbase.qtQmlPrefix ([ unwrapped ] ++ modules);
  };

  # A wrapper script in place of the app executable would change the code identity macOS
  # grants permissions to, so the bundle stays untouched and only bin/ is wrapped.
  darwinWrapper = modules: stdenv.mkDerivation {
    inherit (unwrapped) version meta;
    pname = "${unwrapped.pname}-wrapped";

    nativeBuildInputs = [ makeWrapper ];
    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;

    installPhase = let env = qtEnvironment modules; in ''
      mkdir -p $out/bin
      cp -R ${unwrapped}/Applications $out/
      ln -s ${unwrapped}/lib $out/lib
      makeWrapper $out/Applications/Quickshell.app/Contents/MacOS/quickshell $out/bin/quickshell \
        --prefix QT_PLUGIN_PATH : ${env.QT_PLUGIN_PATH} \
        --prefix QML_IMPORT_PATH : ${env.QML_IMPORT_PATH}
      ln -s quickshell $out/bin/qs
    '';

    passthru = {
      inherit unwrapped;
      environment = qtEnvironment modules;
      withModules = extra: darwinWrapper (modules ++ extra);
    };
  };

  wrapper = if isDarwin then darwinWrapper qtModules else unwrapped.stdenv.mkDerivation {
    inherit (unwrapped) version meta buildInputs;
    pname = "${unwrapped.pname}-wrapped";

    nativeBuildInputs = unwrapped.nativeBuildInputs ++ [ qt6.wrapQtAppsHook ];

    dontUnpack = true;
    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      mkdir -p $out
      cp -r ${unwrapped}/* $out
    '';

    passthru = {
      unwrapped = unwrapped;
      withModules = modules: wrapper.overrideAttrs (prev: {
        buildInputs = prev.buildInputs ++ modules;
      });
    };
  };
in wrapper
