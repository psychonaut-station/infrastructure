{
  # / is rolled back to empty on every boot (modules/impermanence.nix).
  # State survives only on the persistent dataset mounted at `root`.
  # persist.root and backup.root are dataset mountpoints, written into the ZFS pool at
  # install (systems/<host>/disko.nix). Don't change them on an installed host.
  persist = rec {
    root = "/persist";
    # Where environment.persistence keeps the directories it bind-mounts back into place
    system = "${root}/system";
  };

  backup = rec {
    # The restic repository and the database dumps (modules/backup.nix), on their own
    # dataset outside /persist so the backup does not back up itself
    root = "/backup";
    # scripts/pull-backup.sh has the same path hard-coded
    repo = "${root}/restic";
  };

  cockpit.port = 9090;

  # Metrics history (modules/monitoring).
  grafana.port = 3000;
  prometheus.port = 9091;

  mariadb.port = 3306;

  ssh = {
    port = 22;
    openFirewall = true; # false
  };

  tgs = rec {
    port = 5000;
    game-port = 3131;
    # TGS's Prometheus metrics, scraped on localhost, not opened in the firewall
    prometheus-port = 5001;
    root-path = "/var/lib/tgstation-server";
    instances-path = "${root-path}/instances";
  };

  vpn = {
    interface = "wg0";
    port = 51820;
    address = "10.248.0.1";
    peers = [
      {
        name = "sefa";
        address = "10.248.0.2";
        public-key = "ZEl5AlYsFAw/mjOzxjo5QY/zqs9SwJpB4jVTUWDf+0U=";
      }
    ];
  };
}
