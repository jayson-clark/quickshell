# Runs Quickshell on macOS: installs Quickshell.app into ~/Applications, signs it with a
# stable local identity and starts it with a launchd agent.
#
# macOS remembers the permissions it granted (accessibility, screen recording, …) by code
# signature. Signed ad-hoc, every rebuild would be a new app that has to be allowed again,
# so the app is signed with a self-signed certificate kept in a keychain of its own.
self:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.quickshell;
  app = "${config.home.homeDirectory}/Applications/Quickshell.app";
  signing = "${config.xdg.stateHome}/quickshell/signing";

  certificate = pkgs.writeText "quickshell-certificate.conf" ''
    [req]
    distinguished_name = subject
    x509_extensions = extensions
    prompt = no
    [subject]
    CN = ${cfg.signingIdentity}
    [extensions]
    basicConstraints = critical,CA:false
    keyUsage = critical,digitalSignature
    extendedKeyUsage = critical,codeSigning
  '';

  install = pkgs.writeShellScript "install-quickshell-app" ''
    set -eu
    keychain=${lib.escapeShellArg signing}/quickshell.keychain-db
    password=${lib.escapeShellArg signing}/password
    installed=${lib.escapeShellArg signing}/installed
    source=${cfg.package}/Applications/Quickshell.app

    if [ -x ${lib.escapeShellArg app}/Contents/MacOS/quickshell ] && [ "$(cat "$installed" 2>/dev/null)" = "$source" ]; then
      exit 0
    fi

    # Made once. The password only guards the ability to sign as this identity.
    if [ ! -f "$keychain" ] || [ ! -f "$password" ]; then
      mkdir -p ${lib.escapeShellArg signing}
      chmod 700 ${lib.escapeShellArg signing}
      rm -f "$keychain" "$password"
      (umask 077 && /usr/bin/openssl rand -hex 24 >"$password")
      scratch=$(mktemp -d)
      /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config ${certificate} \
        -keyout "$scratch/key.pem" -out "$scratch/certificate.pem" 2>/dev/null
      /usr/bin/openssl pkcs12 -export -name ${lib.escapeShellArg cfg.signingIdentity} \
        -inkey "$scratch/key.pem" -in "$scratch/certificate.pem" \
        -out "$scratch/identity.p12" -passout pass:transfer
      /usr/bin/security create-keychain -p "$(cat "$password")" "$keychain"
      /usr/bin/security set-keychain-settings "$keychain"
      /usr/bin/security unlock-keychain -p "$(cat "$password")" "$keychain"
      /usr/bin/security import "$scratch/identity.p12" -k "$keychain" -P transfer -T /usr/bin/codesign >/dev/null
      /usr/bin/security set-key-partition-list -S apple-tool:,apple: -s -k "$(cat "$password")" "$keychain" >/dev/null
      rm -rf "$scratch"
    fi
    /usr/bin/security unlock-keychain -p "$(cat "$password")" "$keychain"

    mkdir -p "$(dirname ${lib.escapeShellArg app})"
    rm -rf ${lib.escapeShellArg app}
    cp -R "$source" ${lib.escapeShellArg app}
    chmod -R u+w ${lib.escapeShellArg app}
    /usr/bin/codesign --force --deep --keychain "$keychain" --sign ${lib.escapeShellArg cfg.signingIdentity} \
      --identifier org.quickshell ${lib.escapeShellArg app}
    printf '%s\n' "$source" >"$installed"
  '';
in
{
  options.services.quickshell = {
    enable = lib.mkEnableOption "Quickshell, started at login";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.quickshell;
      description = "The Quickshell package.";
    };

    config = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "bar";
      description = ''
        The configuration to run: a folder name under ~/.config/quickshell, or a path.
        Null runs the default configuration.
      '';
    };

    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = { QS_ICON_THEME = "Papirus"; };
      description = "Extra environment variables for the Quickshell agent.";
    };

    signingIdentity = lib.mkOption {
      type = lib.types.str;
      default = "Quickshell Local Signing";
      description = "Name of the self-signed certificate Quickshell.app is signed with.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [ (lib.hm.assertions.assertPlatform "services.quickshell" pkgs lib.platforms.darwin) ];

    # The `qs` command, for IPC and running other configurations.
    home.packages = [ cfg.package ];

    # Before the agents start, so a rebuild restarts into the new app.
    home.activation.quickshellApp = lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
      run ${install}
    '';

    launchd.agents.quickshell = {
      enable = true;
      config = {
        ProgramArguments =
          [ "${app}/Contents/MacOS/quickshell" ]
          ++ lib.optionals (cfg.config != null) [ "--config" cfg.config ]
          ++ [ "--no-duplicate" ];
        EnvironmentVariables = {
          # launchd starts agents with almost nothing on the PATH; configurations run tools.
          PATH = lib.concatStringsSep ":" [
            "${config.home.homeDirectory}/.local/bin"
            "/etc/profiles/per-user/${config.home.username}/bin"
            "/run/current-system/sw/bin"
            "/nix/var/nix/profiles/default/bin"
            "/opt/homebrew/bin"
            "/usr/local/bin"
            "/usr/bin"
            "/bin"
            "/usr/sbin"
            "/sbin"
          ];
        }
        // cfg.package.environment
        // cfg.environment;
        RunAtLoad = true;
        KeepAlive = {
          Crashed = true;
          SuccessfulExit = false;
        };
        ProcessType = "Interactive";
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/quickshell.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/quickshell.log";
      };
    };
  };
}
