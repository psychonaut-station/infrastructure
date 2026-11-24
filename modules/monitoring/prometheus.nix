# Prometheus and the exporters it scrapes, all on localhost only. Grafana (grafana/)
# reads Prometheus from there.
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (config.services.prometheus) exporters stateDir;

  user = config.systemd.services.prometheus.serviceConfig.User;
  inherit (config.users.users.${user}) group;

  scrape = job: port: {
    job_name = job;
    static_configs = [{targets = ["127.0.0.1:${toString port}"];}];
  };
in {
  imports = [../backup/options.nix];

  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    inherit (globals.prometheus) port;
    retentionTime = "30d";
    extraFlags = ["--storage.tsdb.retention.size=1GB"];
    # grafana/ passes it on to Grafana's data source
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
        # The default also leaves out .mount units, which would hide a failed one from
        # the Failed unit alert (impermanence's bind mounts are mount units).
        "--collector.systemd.unit-exclude=.+[.](automount|device|scope|slice)"
      ];
    };

    # CPU, memory and swap per program group. Modules add groups for their programs,
    # matched by process name (comm, max 15 chars). First match wins, catch-all last.
    exporters.process = {
      enable = true;
      listenAddress = "127.0.0.1";
      settings.process_names = lib.mkMerge [
        [
          {
            name = "monitoring";
            comm = ["grafana" "prometheus" "node_exporter" "process-exporte"];
          }
        ]
        (lib.mkAfter [
          {
            name = "other";
            cmdline = [".+"];
          }
        ])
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
  # The metrics history, which changes all the time and would grow every backup
  psychonaut.backup.skip = ["${globals.persist.system}/var/lib/${stateDir}"];
}
