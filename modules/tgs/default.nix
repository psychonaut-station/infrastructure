{
  config,
  pkgs,
  lib,
  inputs,
  fenix,
  globals,
  ...
}: let
  database = "tgstation_server";
  # MariaDB's unix_socket auth matches it against the system user's name
  user = config.services.tgstation-server.username;
  appsettings = import ./appsettings.nix {inherit globals database user;};
  cc32 = pkgs.pkgsi686Linux.stdenv.cc;
in {
  imports = [inputs.tgstation-server.nixosModules.default];

  services.tgstation-server = {
    enable = true;
    production-appsettings = pkgs.writeText "appsettings.Production.yml" (lib.generators.toYAML {} appsettings);
    home-directory = globals.tgs.root-path;
    extra-path = lib.makeBinPath (
      with pkgs; [
        (with fenix.packages.x86_64-linux;
          combine [
            stable.minimalToolchain
            targets.i686-unknown-linux-gnu.stable.rust-std
          ])
        clangMultiStdenv.cc
        llvmPackages.libclang
        pkg-config
        which
        git
        gnutar
        gzip
        p7zip
        coreutils
        nodejs_22
        bun
      ]
    );
  };

  services.mysql = {
    ensureDatabases = [database];
    ensureUsers = [
      {
        name = user;
        ensurePermissions."${database}.*" = "ALL PRIVILEGES";
      }
    ];
  };

  environment.persistence.${globals.persist.system}.directories = [
    (with config.services.tgstation-server; {
      directory = home-directory;
      user = username;
      group = groupname;
      mode = "0700";
    })
  ];

  # Cross-compiling the game's Rust libraries for i686 in PreCompile
  systemd.services.tgstation-server.environment = {
    CC_i686_unknown_linux_gnu = "${cc32}/bin/cc";
    CXX_i686_unknown_linux_gnu = "${cc32}/bin/c++";
    CARGO_TARGET_I686_UNKNOWN_LINUX_GNU_LINKER = "${cc32}/bin/cc";
    TARGET_CC = "${cc32}/bin/cc";
    TARGET_CXX = "${cc32}/bin/c++";
    PKG_CONFIG_PATH_i686_unknown_linux_gnu = lib.makeSearchPath "lib/pkgconfig" (with pkgs.pkgsi686Linux; [
      openssl.dev
      zlib.dev
    ]);
    LIBCLANG_PATH = "${pkgs.llvmPackages.libclang.lib}/lib";
    BINDGEN_EXTRA_CLANG_ARGS_i686_unknown_linux_gnu = "--target=i686-unknown-linux-gnu";
  };

  # The tgui build runs prebuilt binaries from npm (sass-embedded's Dart Sass compiler)
  # that expect /lib64/ld-linux-x86-64.so.2, which NixOS lacks. nix-ld provides it.
  programs.nix-ld.enable = true;

  # Event scripts for every instance. The official module passes this directory to TGS as
  # General:AdditionalEventScriptsDirectories. They replace the codebase's tools/tgs_scripts
  # (Debian only: #!/bin/bash, apt, rustup), which must not be in the instance's own
  # Configuration/EventScripts, or TGS runs both.
  environment.etc."tgstation-server.d/EventScripts/PreCompile.sh" = {
    source = ./EventScripts/PreCompile.sh;
    group = config.services.tgstation-server.groupname;
    mode = "0750";
  };

  # The packaged Host Console is built with the watchdog version (1.6.0) as its assembly
  # version, so the default bootstrap fetches tgstation-server-v1.6.0 and gets a 404.
  # Seed the core version instead. TGS rewrites this file on every launch, so it is only
  # created when missing. TgsVersion is the latest release at or before the pinned
  # tgstation-server flake input (Version.props on master already names the unreleased next).
  # The watchdog looks for it in $HOME/.tgstation-server, not in the home directory itself.
  systemd.tmpfiles.settings."10-tgstation-server" = let
    tgs = config.services.tgstation-server;
    dir = "${globals.tgs.root-path}/.tgstation-server";
  in {
    # Fixes the owner on every boot, impermanence sets it only on creation
    ${globals.tgs.root-path}.d = {
      user = tgs.username;
      group = tgs.groupname;
      mode = "0700";
    };
    ${dir}.d = {
      user = tgs.username;
      group = tgs.groupname;
      mode = "0750";
    };
    "${dir}/bootstrap.json".f = {
      user = tgs.username;
      group = tgs.groupname;
      mode = "0640";
      argument = builtins.toJSON {
        FileVersion = "1.0.0";
        TgsVersion = "6.19.2";
        ServerUpdatePackageUrlFormatter = "https://github.com/tgstation/tgstation-server/releases/download/tgstation-server-v\${version}/ServerUpdatePackage.zip";
      };
    };
  };

  # For the Prometheus in modules/monitoring, unused without it.
  # TGS's own metrics: game status, deployments, sessions, jobs.
  services.prometheus.scrapeConfigs = [
    {
      job_name = "tgstation-server";
      static_configs = [{targets = ["127.0.0.1:${toString globals.tgs.prometheus-port}"];}];
    }
  ];
  # Program groups for the process exporter
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "DreamDaemon";
      comm = ["DreamDaemon"];
    }
    {
      # The host console and the server
      name = "tgstation-server";
      comm = ["dotnet"];
    }
    {
      # Deploys: compiling the game, its Rust libraries and tgui
      name = "build";
      comm = ["DreamMaker" "cargo" "rustc" "bun" "node"];
    }
  ];
  # A Grafana dashboard for TGS's metrics
  services.grafana.provision.dashboards.settings.providers = [
    {
      name = "tgstation-server";
      options.path = pkgs.writeTextDir "tgstation-server.json" (builtins.toJSON (import ./dashboard.nix));
    }
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.tgs.port];

  # DreamDaemon, game traffic is TCP only. Must match the port set on the TGS instance.
  networking.firewall.allowedTCPPorts = [globals.tgs.game-port];
}
