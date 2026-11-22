# Database dumps before each backup, on a host that runs MariaDB. Imported by common.nix.
{
  config,
  lib,
  globals,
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

    # The dumps cover it. Without MariaDB its files stay in the backup.
    psychonaut.backup.exclude = ["${globals.persist.system}${config.services.mysql.dataDir}"];

    systemd.services =
      lib.mapAttrs' (name: _:
        lib.nameValuePair "restic-backups-${name}" {
          # A failed dump fails the backup, rather than saving last night's dump again.
          requires = ["mysql-backup.service"];
          after = ["mysql-backup.service"];
        })
      config.services.restic.backups
      // {
        mysql-backup = {
          # A missed backup runs on boot, and would dump before MariaDB is up. Not "requires"
          # because if MariaDB doesn't start, the dump must run and fail, so an alert fires.
          after = ["mysql.service"];
          # Stay out of the way of the game, like the backups (common.nix)
          serviceConfig = {
            Nice = 19;
            IOSchedulingClass = "idle";
            TimeoutStartSec = "1h";
          };
        };
      };

    # Program group for the process exporter (modules/monitoring), unused without it
    services.prometheus.exporters.process.settings.process_names = [
      {
        name = "backup";
        comm = ["mariadb-dump" "mysqldump" "zstd"];
      }
    ];
  };
}
