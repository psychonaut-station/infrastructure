# Database dumps before each backup, on a host that runs MariaDB. Imported by common.nix.
{
  config,
  lib,
  ...
}: let
  inherit (config.services.mysql) enable;
in {
  options.services.restic.backups = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      paths = lib.mkIf enable [config.services.mysqlBackup.location];
    });
  };

  config = lib.mkIf enable {
    # A dump is consistent, while copying MariaDB's files during writes can give a copy that does
    # not start. InnoDB dumps in one transaction without locking the tables. The dumps are not
    # persisted, since every backup makes new ones first.
    services.mysqlBackup = {
      enable = true;
      # Every database a module declares
      databases = config.services.mysql.ensureDatabases;
      singleTransaction = true;
      compressionAlg = "zstd";
    };
    # Dumps run right before each restic backup (below), not on their own timer.
    systemd.timers.mysql-backup.enable = false;

    systemd.services.mysql-backup = {
      # A missed backup runs on boot, and would dump before MariaDB is up. Not "requires" because if
      # MariaDB doesn't start, the dump must run and fail, so an alert fires.
      after = ["mysql.service"];
      serviceConfig = {
        # Stay out of the way of the game
        Nice = 19;
        IOSchedulingClass = "idle";
        TimeoutStartSec = "1h";
      };
    };
    psychonaut.backup.after = ["mysql-backup.service"];

    services.prometheus.exporters.process.settings.process_names = [
      {
        name = "backup";
        comm = ["mariadb-dump" "mysqldump" "zstd"];
      }
    ];
  };
}
