{
  description = "psychonaut infrastructure";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";
    colmena = {
      url = "github:zhaofengli/colmena";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
      # Only its tests use home-manager, don't fetch it
      inputs.home-manager.follows = "";
    };
    # Rust toolchain for building the game's libraries in PreCompile. Pin its rev if a
    # newer Rust can no longer build the crates the codebase pins.
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Only bumped on a TGS major update, regular updates go through TGS's own system.
    # Pinned to a master commit after v6.19.2 for the Nix module fixes. The Host Console and
    # watchdog code are the same as in v6.19.2. Go back to a release tag once one includes these commits.
    tgstation-server = {
      url = "github:tgstation/tgstation-server/e4ca54dd6ac94aede9fc1b605b955b76a5d5ccd8?dir=build/package/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The API's source, built on the host (modules/psychonaut/api).
    # Deployed with `nix flake update psychonaut-api` and a deploy.
    psychonaut-api = {
      url = "github:psychonaut-station/api";
      flake = false;
    };
    # The Discord bot's flake (its package and NixOS module, modules/psychonaut/bot).
    # Deployed with `nix flake update psychonaut-bot` and a deploy.
    psychonaut-bot = {
      url = "github:psychonaut-station/bot?dir=nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The website's flake (its package and NixOS module, modules/psychonaut/website).
    # Deployed with `nix flake update psychonaut-website` and a deploy.
    psychonaut-website = {
      url = "github:psychonaut-station/website?dir=nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs @ {
    self,
    agenix,
    nixpkgs,
    colmena,
    ...
  }: let
    inherit (nixpkgs) lib;
    pkgs = nixpkgs.legacyPackages.x86_64-linux;

    systems = ["x86_64-linux" "aarch64-linux"];
    forAllSystems = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});

    hosts = import ./systems;
    globals = lib.genAttrs hosts (import ./globals.nix);

    specialArgs = {inherit inputs nixpkgs;};
    nodeSpecialArgs = lib.mapAttrs (_: g: {globals = g;}) globals;
    sharedModules = [inputs.agenix.nixosModules.default];

    meta = {
      nixpkgs = pkgs;
      inherit specialArgs nodeSpecialArgs;
    };
    defaults = {
      imports = sharedModules;
      deployment.targetUser = "deploy";
    };
    nodes = lib.genAttrs hosts (host: {
      deployment.targetHost = globals.${host}.deploy-address;
      imports = [./systems/${host}];
    });
  in {
    colmenaHive = colmena.lib.makeHive ({inherit meta defaults;} // nodes);

    nixosConfigurations = self.colmenaHive.nodes;

    # agenix with the owner's post-quantum age identities, every *.txt in ~/.config/age. On its own
    # it tries only ~/.ssh/id_rsa and id_ed25519, which can't decrypt files for post-quantum
    # recipients (keys.nix). Any -i given is added to them. In the dev shell, or outside it with
    # `nix profile add .#agenix`.
    packages = forAllSystems (pkgs: {
      agenix = pkgs.writeShellScriptBin "agenix" ''
        mapfile -d ''' ids < <(find "''${XDG_CONFIG_HOME:-$HOME/.config}/age" -type f -name '*.txt' -printf '-i\0%p\0')
        if [ -n "$ids" ]; then set -- "''${ids[@]}" "$@"; fi
        exec ${lib.getExe' agenix.packages.${pkgs.stdenv.hostPlatform.system}.default "agenix"} "$@"
      '';
    });

    devShells = forAllSystems (pkgs: let
      system = pkgs.stdenv.hostPlatform.system;
    in {
      default = pkgs.mkShell {
        packages = with pkgs; [
          colmena.packages.${system}.colmena
          self.packages.${system}.agenix
          age
          nil
          just
          just-lsp
          statix
          deadnix
          alejandra
          actionlint
          shellcheck
          zizmor
          mkpasswd
          backblaze-b2
          restic
          attic-client
        ];
        NIX_CONFIG = "experimental-features = nix-command flakes";
      };
    });

    formatter = forAllSystems (pkgs: pkgs.alejandra);

    checks = forAllSystems (pkgs: import ./checks {inherit pkgs self;});

    # VM tests, not in `nix flake check`: `nix build .#tests.<name>` or `just test`
    legacyPackages.x86_64-linux.tests = import ./tests {inherit pkgs specialArgs sharedModules;};
  };
}
