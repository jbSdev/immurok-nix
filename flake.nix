{
  description = "NixOS and home-manager integration for the immurok BLE fingerprint key";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Only used by `checks`; consumers can point it at their own copy with
    # `inputs.home-manager.follows`.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      overlays.default = final: _prev: {
        immurok = final.callPackage ./pkgs/immurok { };
      };

      packages = forAllSystems (pkgs: rec {
        immurok = pkgs.callPackage ./pkgs/immurok { };
        default = immurok;
      });

      nixosModules = {
        immurok = ./modules/nixos.nix;
        default = self.nixosModules.immurok;
      };

      homeModules = {
        immurok = ./modules/home-manager.nix;
        default = self.homeModules.immurok;
      };

      checks = forAllSystems (
        pkgs:
        let
          args = { inherit self pkgs home-manager; };
        in
        {
          package = self.packages.${pkgs.stdenv.hostPlatform.system}.immurok;
          base = import ./tests/base.nix args;
          fallback = import ./tests/fallback.nix args;
          luks = import ./tests/luks.nix args;
          home-manager = import ./tests/home-manager.nix args;
          formatting = pkgs.runCommand "immurok-formatting" { nativeBuildInputs = [ pkgs.nixfmt ]; } ''
            find ${self} -name '*.nix' -exec nixfmt --check {} +
            touch $out
          '';
        }
      );

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
