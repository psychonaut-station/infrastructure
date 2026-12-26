{
  config,
  pkgs,
  lib,
  inputs,
  globals,
  ...
}: let
  # MariaDB's unix_socket auth matches it against the system user's name
  user = config.services.tgstation-server.username;
  appsettings = import ./appsettings.nix {inherit globals database user;};
  cc32 = pkgs.pkgsi686Linux.stdenv.cc;
  prometheus-job = "tgstation-server";

  database = "tgstation_server";
  # Instances who use a database
  game-databases = builtins.filter (instance: instance.database.password != null) config.psychonaut.tgs.instances;
  database-passwords = builtins.listToAttrs (map (instance: lib.nameValuePair "game-database-password-${instance.name}" {file = instance.database.password;}) game-databases);

  secrets = {
    # The GitHub OAuth app's secret
    tgs-oauth-github.file = globals.secrets.tgs-oauth-github;
    # A GitHub personal access token, so TGS's GitHub API calls get the authenticated rate limit
    tgs-github-pat.file = globals.secrets.tgs-github-pat;
  };
  # The secrets' placeholders in appsettings.Production.yml, which preStart fills in. In a file TGS's
  # user reads, not its environment, which DreamDaemon inherit.
  secret-settings = {
    "@GITHUB_OAUTH_SECRET@" = {
      credential = "tgs-oauth-github";
      setting.Security.OAuth.GitHub.ClientSecret = "@GITHUB_OAUTH_SECRET@";
    };
    "@GITHUB_PAT@" = {
      credential = "tgs-github-pat";
      setting.General.GitHubAccessToken = "@GITHUB_PAT@";
    };
  };
  runtime-appsettings = "/run/tgstation-server/appsettings.Production.yml";
in {
  imports = [
    inputs.tgstation-server.nixosModules.default
    ./options.nix
    ./event-scripts.nix
    ./byond-repatch.nix
    ../mariadb.nix
    ../caddy.nix
    ../backup/options.nix
    ../cloudflare-dns/options.nix
  ];

  services.tgstation-server = {
    enable = true;
    # The template, preStart writes the file TGS reads (runtime-appsettings)
    production-appsettings = pkgs.writeText "appsettings.Production.yml" (lib.generators.toYAML {} (
      lib.foldl' lib.recursiveUpdate appsettings (map (secret: secret.setting) (lib.attrValues secret-settings))
    ));
    home-directory = globals.tgs.root-path;
    # Appended to PATH by the module's wrapper script, not set on the unit, so it isn't in
    # `systemctl show -p Environment`, only in the running process's environment.
    extra-path = lib.makeBinPath (
      with pkgs; [
        (with inputs.fenix.packages.${pkgs.stdenv.hostPlatform.system};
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
    ensureUsers = [
      {
        name = user;
        ensurePermissions."${database}.*" = "ALL PRIVILEGES";
      }
    ];
    # TGS's own and the games'. Created empty, a game's schema comes from its codebase.
    ensureDatabases = [database] ++ config.psychonaut.tgs.databases;
  };

  age.secrets = database-passwords // secrets;

  systemd.services.tgs-game-database-users = lib.mkIf (game-databases != []) {
    description = "MariaDB users of the TGS instances' games";
    wantedBy = ["multi-user.target"];
    before = ["tgstation-server.service"];
    # ensureDatabases runs in MariaDB's postStart
    requires = ["mysql.service"];
    after = ["mysql.service"];
    path = [config.services.mysql.package pkgs.gnused];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    restartTriggers = map (instance: instance.database.password) game-databases;
    script =
      lib.concatMapStrings (instance: let
        user = "'${instance.database.user}'@'localhost'";
      in ''
        password=$(sed -e "s/[\\\\']/\\\\&/g" ${config.age.secrets."game-database-password-${instance.name}".path})
        {
          echo "CREATE USER IF NOT EXISTS ${user} IDENTIFIED BY '$password';"
          echo "ALTER USER ${user} IDENTIFIED BY '$password';"
          echo "GRANT ALL PRIVILEGES ON \`${instance.database.name}\`.* TO ${user};"
        } | mariadb
        echo "MariaDB user ${instance.database.user} on ${instance.database.name}"
      '')
      game-databases;
  };

  # Sandboxing with TGS's exceptions. Every child gets it too: DreamDaemon, PreCompile, cargo, tgui's npm scripts.
  systemd.services.tgstation-server.serviceConfig =
    import ../../lib/hardening.nix {
      # The official module also grants CAP_SYS_PTRACE, which with ptrace_scope 1 can attach to
      # root's processes. Likely for process dumps, which we don't use.
      AmbientCapabilities = lib.mkForce "CAP_SYS_NICE";
      CapabilityBoundingSet = "CAP_SYS_NICE";
      # In its own user namespace CAP_SYS_NICE wouldn't count on the host, and raising
      # DreamDaemon's priority would fail
      PrivateUsers = false;
      # Its home and the instances (under the home today, but set apart). Outside them only /tmp
      # (.NET diagnostics, node's compile cache).
      ReadWritePaths = [globals.tgs.root-path globals.tgs.instances-path "/tmp" "/var/tmp"];
      # systemd deletes it when TGS stops, and DreamDaemon outlives restarts
      PrivateTmp = false;
      # .NET reads /proc/meminfo and /proc/cpuinfo
      ProcSubset = "all";
      # .NET tells it runs under systemd from /proc/1/comm, which "invisible" hides (root's).
      # TGS then never reports ready and the start times out (tested).
      ProtectProc = "default";
      # .NET and bun use JITs
      MemoryDenyWriteExecute = false;
      # .NET lists network interfaces over netlink
      RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK"];
      # DreamDaemon is i686, native alone would block its system calls
      SystemCallArchitectures = "native x86";
      # SystemCallLog = "~@system-service" logged nothing over a DreamDaemon launch, a deploy with
      # PreCompile, reloads and restarts. Not the base's ~@resources: it holds setpriority, which
      # CAP_SYS_NICE is there for.
      SystemCallFilter = "@system-service";
      # No private range but yt-dlp and the VPN, which password logins come over
      IPAddressDeny = globals.private-ranges;
      # The VPN's peers only, not the host's own address
      IPAddressAllow = ["localhost" "${globals.ytdlp.container.address}/32"] ++ map (peer: "${peer.address}/32") globals.vpn.peers;
    }
    // {
      RuntimeDirectory = "tgstation-server";
      # agenix's files are root's, systemd hands the service a copy
      LoadCredential = map (name: "${name}:${config.age.secrets.${name}.path}") (lib.attrNames secrets);
      # Graceful shutdown. On SIGTERM, the default, the watchdog dies without waiting for the
      # server, the game's end isn't recorded and after boot TGS reattaches to a dead game.
      KillSignal = "SIGUSR1";
    };

  systemd.services.tgstation-server = {
    # A deploy that changes both restarts TGS while MariaDB is stopped, this starts it first
    wants = ["mysql.service"];
    preStart = ''
      install -m 0600 ${config.services.tgstation-server.production-appsettings} ${runtime-appsettings}
      ${lib.concatStrings (lib.mapAttrsToList (placeholder: secret: ''
          ${pkgs.replace-secret}/bin/replace-secret ${placeholder} "$CREDENTIALS_DIRECTORY/${secret.credential}" ${runtime-appsettings}
        '')
        secret-settings)}
    '';
    # Deploys restart TGS instead of upstream's reload. Both detach DreamDaemon with SIGUSR2
    # (RestartKillSignal, ReloadSignal), but on reload TGS exits by itself and Restart= brings it
    # back, which systemd counts like a crash (Service restarted alert).
    reloadIfChanged = lib.mkForce false;
    stopIfChanged = false;
    restartTriggers = map (secret: secret.file) (builtins.attrValues secrets);
  };

  # A link to the file preStart writes.
  environment.etc."tgstation-server.d/appsettings.Production.yml" = {
    source = lib.mkForce runtime-appsettings;
    mode = lib.mkForce "symlink";
  };

  # Owns persisted and backed-up files
  users.users.${user}.uid = globals.ids.tgstation-server;
  users.groups.${config.services.tgstation-server.groupname}.gid = globals.ids.tgstation-server;

  environment.persistence.${globals.persist.system}.directories = [
    (with config.services.tgstation-server; {
      directory = home-directory;
      user = username;
      group = groupname;
      mode = "0700";
    })
  ];
  psychonaut.backup.include = ["${globals.persist.system}${globals.tgs.root-path}"];
  # TGS downloads or rebuilds these. To restore, clone from the panel, then deploy.
  psychonaut.backup.exclude = let
    root = "${globals.persist.system}${globals.tgs.root-path}";
    instances = "${globals.persist.system}${globals.tgs.instances-path}";
  in [
    "${root}/.tgstation-server/lib" # TGS itself
    "${root}/.bun"
    "${root}/.cargo"
    "${root}/.cache"
    "${instances}/*/Game" # compiled deployments
    "${instances}/*/Repository" # the cloned codebase
    "${instances}/*/Configuration/EventScriptsScratch" # Rust checkouts and build caches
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

  # The tgui build runs prebuilt binaries from npm (sass-embedded's Dart Sass compiler) that expect
  # /lib64/ld-linux-x86-64.so.2, which NixOS lacks. nix-ld provides it.
  programs.nix-ld.enable = true;

  # For PostCompile-achievements.sh's tools/dmi. Under its own name, so whatever else looks for
  # python3 (DreamDaemon, cargo, tgui's scripts) still finds none.
  systemd.services.tgstation-server.path = [
    (pkgs.writeShellScriptBin "python3-pillow" ''
      exec ${pkgs.python3.withPackages (ps: [ps.pillow])}/bin/python3 "$@"
    '')
  ];

  # The packaged Host Console is built with the watchdog version (1.6.0) as its assembly version, so
  # the default bootstrap fetches tgstation-server-v1.6.0 and gets a 404. Seed the core version
  # instead. TGS rewrites this file on every launch, so it is only created when missing. TgsVersion
  # is the latest release at or before the pinned tgstation-server flake input (Version.props on
  # master already names the unreleased next). The watchdog looks for it in $HOME/.tgstation-server,
  # not in the home directory itself.
  systemd.tmpfiles.settings."10-tgstation-server" = let
    tgs = config.services.tgstation-server;
    dir = "${globals.tgs.root-path}/.tgstation-server";
  in {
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

  psychonaut.http.sites.${globals.tgs.domain} = {
    upstream = "127.0.0.1:${toString globals.tgs.port}";
    proxy-config = "header_up X-Forwarded-For {client_ip}";
    extra-config = ''
      # The game's channel to TGS (BridgeController), on localhost only
      @bridge path /bridge /bridge/* /api/bridge /api/bridge/*
      respond @bridge 404
      # Logins with a password (Basic) only over the VPN, on its own port. From the
      # internet only GitHub's (OAuth), so the default Admin and password guessing never reach TGS.
      @password header_regexp Authorization ^(?i)basic\s
      respond @password 403
    '';
    # GitHub's OAuth code, on the redirect back to the panel
    log-filters = {
      "request>uri query" = "delete code";
      "resp_headers>Location query" = "delete code";
    };
  };

  # TGS's own metrics: game status, deployments, sessions, jobs.
  services.prometheus.scrapeConfigs = [
    {
      job_name = prometheus-job;
      static_configs = [{targets = ["127.0.0.1:${toString globals.tgs.prometheus-port}"];}];
    }
  ];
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
  # Alert when the game is down (modules/monitoring/grafana/alerting.nix sends it)
  services.grafana.provision.alerting.rules.settings.groups = let
    inherit (import ../../lib/alert-rules.nix) group rule;
  in [
    (group "tgstation-server" [
      (rule {
        uid = "game-offline";
        title = "Game offline";
        # 0 Offline, 1 Restoring. 3 (delayed restart) still runs the game.
        # A game stopped on purpose fires too. An instance taken offline in the panel has no status
        # at all, so TGS answering without one counts as 0. TGS down is Metrics missing.
        expr = ''tgs_watchdog_status or on() (up{job="${prometheus-job}"} == 1) * 0'';
        below = 2;
        for = "15m";
        summary = "Fires when a TGS instance has no running game";
        description = "{{ with $labels.instance_name }}Instance {{ . }} has no running game{{ else }}TGS has no online instance{{ end }}";
      })
    ])
  ];
  # A Grafana dashboard for TGS's metrics
  services.grafana.provision.dashboards.settings.providers = [
    {
      name = "tgstation-server";
      options.path = pkgs.writeTextDir "tgstation-server.json" (builtins.toJSON (import ./dashboard.nix));
    }
  ];

  networking.firewall.interfaces.${globals.vpn.interface}.allowedTCPPorts = [globals.tgs.port];

  # DreamDaemon, game traffic is TCP only
  networking.firewall.allowedTCPPorts = map (instance: instance.port) config.psychonaut.tgs.instances;

  # Where players connect (the website's /connect, the API's connection-address), not through
  # Cloudflare's proxy, which passes only web traffic
  psychonaut.dns.records = lib.mkIf (config.psychonaut.tgs.instances != []) {
    "play.${globals.website.domain}" = {
      type = "A";
      content = globals.public-address;
    };
  };
}
