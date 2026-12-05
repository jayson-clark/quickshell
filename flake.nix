{
  inputs = {
    nixpkgs.url = "nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }: let
    overlayPkgs = p: p.appendOverlays [ self.overlays.default ];

    forEachSystem = fn:
      nixpkgs.lib.genAttrs
        (nixpkgs.lib.platforms.linux ++ [ "aarch64-darwin" "x86_64-darwin" ])
        (system: fn system (overlayPkgs nixpkgs.legacyPackages.${system}));
  in {
    # Runs Quickshell at login on macOS. Use from home-manager (also inside nix-darwin).
    homeManagerModules.darwin = import ./nix/home-manager-darwin.nix self;

    overlays.default = import ./overlay.nix {
      rev = self.rev or self.dirtyRev;
    };

    packages = forEachSystem (system: pkgs: rec {
      quickshell = pkgs.quickshell;
      default = quickshell;
    });

    devShells = forEachSystem (system: pkgs: rec {
      default = import ./shell.nix {
        inherit pkgs;
        quickshell = self.packages.${system}.quickshell.override {
          stdenv = pkgs.clangStdenv;
        };
      };
    });
  };
}
