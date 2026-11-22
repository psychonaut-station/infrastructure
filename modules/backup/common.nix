# What every backup shares, whatever its repository: the database dumps, what is backed
# up, the password, the retention. Imported by local.nix and gdrive.nix, which don't
# depend on each other, a host imports either or both.
#
# Restore on another machine (the password is in secrets/<host>/restic-password.age):
#   restic -r <repo> snapshots
#   restic -r <repo> restore latest --target <dir> [--include <path>]
{
  config,
  lib,
  globals,
  ...
}: let
  # Stay out of the way of the game, DreamDaemon runs at a higher priority.
  background = {
    Nice = 19;
    IOSchedulingClass = "idle";
  };
in {
  imports = [./options.nix];

  # Defaults of each backup, one can set its own
  options.services.restic.backups = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule (backup: {
      passwordFile = lib.mkDefault config.age.secrets.restic-password.path;
      initialize = lib.mkDefault true;
      # Everything the host keeps across reboots.
      paths = [
        globals.persist.root
        config.services.mysqlBackup.location
      ];
      inherit (config.psychonaut.backup) exclude;
      pruneOpts = lib.mkDefault [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
      # Structure check after each run (does not read the data back)
      runCheck = lib.mkDefault true;
      # A killed prune or check leaves its lock behind, which would fail every later run.
      # Removes stale locks only. Fails while there is no repository yet.
      backupPrepareCommand = lib.mkDefault "${lib.getExe backup.config.package} unlock || true";
    }));
  };

  config = {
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

    # The dumps above cover it
    psychonaut.backup.exclude = ["${globals.persist.system}${config.services.mysql.dataDir}"];

    systemd.services =
      lib.mapAttrs' (name: _:
        lib.nameValuePair "restic-backups-${name}" {
          # A failed dump fails the backup, rather than saving last night's dump again.
          requires = ["mysql-backup.service"];
          after = ["mysql-backup.service"];
          serviceConfig = background;
        })
      config.services.restic.backups
      // {
        mysql-backup = {
          # A missed backup runs on boot, and would dump before MariaDB is up
          requires = ["mysql.service"];
          after = ["mysql.service"];
          serviceConfig = background;
        };
      };

    # Program group for the process exporter (modules/monitoring), unused without it
    services.prometheus.exporters.process.settings.process_names = [
      {
        name = "backup";
        comm = [".restic-wrapped" "mariadb-dump" "mysqldump" "zstd"];
      }
    ];
  };
}
