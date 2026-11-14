# Prometheus and the exporters it scrapes, all on localhost only. Grafana (grafana.nix)
# reads Prometheus from there.
{
  config,
  globals,
  ...
}: let
  inherit (config.services.prometheus) exporters stateDir;
  # The module has no user option: its unit names the user, the user its group
  user = config.systemd.services.prometheus.serviceConfig.User;
  inherit (config.users.users.${user}) group;
  scrape = job: port: {
    job_name = job;
    static_configs = [{targets = ["127.0.0.1:${toString port}"];}];
  };
in {
  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    inherit (globals.prometheus) port;
    retentionTime = "30d";
    extraFlags = ["--storage.tsdb.retention.size=1GB"];
    # grafana.nix passes it on to Grafana's data source
    globalConfig.scrape_interval = "30s";
    scrapeConfigs = [
      (scrape "node" exporters.node.port)
      (scrape "process" exporters.process.port)
    ];

    # Host metrics: CPU, memory, disks, network, ZFS ARC, systemd unit states
    exporters.node = {
      enable = true;
      listenAddress = "127.0.0.1";
      enabledCollectors = ["systemd"];
      # Persisted directories are bind mounts of the persist dataset and would each repeat
      # its size. Only real mountpoints are kept.
      # `$$` is a literal `$` for systemd.
      extraFlags = [
        "--collector.filesystem.mount-points-exclude=^/(dev|proc|run|sys|etc|var|nix/store)($$|/)"
        # How often systemd restarted each service by itself (Restart=). A service that
        # keeps crashing and coming back never shows up as failed.
        "--collector.systemd.enable-restarts-metrics"
      ];
    };

    # CPU, memory and swap per program. Runs unprivileged, so it can't read other users'
    # per-process I/O (that needs CAP_SYS_PTRACE); node_exporter has the disk totals.
    # Groups match the kernel's process name (comm, at most 15 characters). The first
    # match wins, the last group collects the rest. overview-dashboard.nix shows them by name.
    exporters.process = {
      enable = true;
      listenAddress = "127.0.0.1";
      settings.process_names = [
        {
          name = "DreamDaemon";
          comm = ["DreamDaemon"];
        }
        {
          name = "tgstation-server";
          comm = ["dotnet"];
        }
        {
          name = "MariaDB";
          comm = ["mysqld" "mariadbd"];
        }
        {
          # Deploys: compiling the game, its Rust libraries and tgui
          name = "build";
          comm = ["DreamMaker" "cargo" "rustc" "bun" "node"];
        }
        {
          name = "backup";
          comm = ["restic" "mariadb-dump" "mysqldump" "zstd"];
        }
        {
          name = "Cockpit";
          comm = ["cockpit-ws" "cockpit-bridge" ".cockpit-bridge" "cockpit-session"];
        }
        {
          name = "monitoring";
          comm = ["grafana" "prometheus" "node_exporter" "process-exporte"];
        }
        {
          name = "other";
          cmdline = [".+"];
        }
      ];
    };
  };

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = "/var/lib/${stateDir}";
      inherit user group;
      mode = "0700";
    }
  ];

  # Not worth restoring
  services.restic.backups.local.exclude = ["${globals.persist.system}/var/lib/${stateDir}"];
}
