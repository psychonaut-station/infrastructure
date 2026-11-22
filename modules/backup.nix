# Nightly backup into a restic repository on this host. The repository is not a backup
# by itself (same disk): the owner's desktop pulls it over the VPN with
# scripts/pull-backup.sh. Pointing `repository` at a remote (B2, a storage box) later
# needs no other change.
#
# Restore on another machine (the password is in secrets/<host>/restic-password.age):
#   restic -r <repo> snapshots
#   restic -r <repo> restore latest --target <dir> [--include <path>]
{
  config,
  pkgs,
  globals,
  ...
}: let
  # Where impermanence keeps a persisted path
  persisted = path: "${globals.persist.system}${path}";
  tgs-root = persisted globals.tgs.root-path;
  tgs-instances = persisted globals.tgs.instances-path;
in {
  age.secrets.restic-password.file = globals.secrets "restic-password.age";

  # A dump is consistent, while copying MariaDB's files during writes can give a copy
  # that does not start. InnoDB dumps in one transaction without locking the tables.
  services.mysqlBackup = {
    enable = true;
    # Every database a module declares
    databases = config.services.mysql.ensureDatabases;
    singleTransaction = true;
    compressionAlg = "zstd";
    location = "${globals.backup.root}/mysql";
  };
  # Dumps run right before each restic backup (below), not on their own timer.
  systemd.timers.mysql-backup.enable = false;

  services.restic.backups.local = {
    repository = globals.backup.repo;
    passwordFile = config.age.secrets.restic-password.path;
    initialize = true;
    # Everything the host keeps across reboots.
    paths = [
      globals.persist.root
      config.services.mysqlBackup.location
    ];
    exclude = [
      # The dumps above cover it
      (persisted config.services.mysql.dataDir)
      # TGS downloads or rebuilds these. To restore, clone from the panel, then deploy.
      "${tgs-root}/.tgstation-server/lib" # TGS itself
      "${tgs-root}/.bun"
      "${tgs-root}/.cargo"
      "${tgs-instances}/*/Game" # compiled deployments
      "${tgs-instances}/*/Repository" # the cloned codebase
      "${tgs-instances}/*/Configuration/EventScriptsScratch" # Rust checkouts and build caches
    ];
    timerConfig = {
      OnCalendar = "06:00";
      Persistent = true;
    };
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 6"
    ];
    # Structure check after each run (does not read the data back)
    runCheck = true;
  };

  systemd.services = let
    # Stay out of the way of the game: DreamDaemon runs at a higher priority.
    background = {
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  in {
    restic-backups-local = {
      # A failed dump fails the backup, rather than saving last night's dump again.
      requires = ["mysql-backup.service"];
      after = ["mysql-backup.service"];
      serviceConfig = background;
    };
    mysql-backup.serviceConfig = background;
  };

  # The desktop pulls the repository with rsync, which must exist on both ends.
  environment.systemPackages = [pkgs.rsync];

  # Program group for the process exporter (modules/monitoring), unused without it
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "backup";
      comm = ["restic" "mariadb-dump" "mysqldump" "zstd"];
    }
  ];
}
