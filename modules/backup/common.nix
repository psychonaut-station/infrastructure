# What every backup shares, whatever its repository: what is backed up, the password,
# the retention, the database dumps (mysql.nix). Imported by local.nix and gdrive.nix,
# which don't depend on each other, a host imports either or both.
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
  # Each module's paths to leave out, imported here too because a module removed from a host or
  # turned off leaves its data in /persist, which would otherwise enter the backups.
  # MariaDB's rule stays in mysql.nix, only while it runs because its files are consistent when it
  # is stopped, and then there is no dump to replace them.
  excludes = [
    ../podman/backup-exclude.nix
    ../monitoring/prometheus-backup-exclude.nix
    ../psychonaut/cdn-backup-exclude.nix
    ../psychonaut/wiki/backup-exclude.nix
    ../tgs/backup-exclude.nix
  ];
  # Every such file in modules/, to catch one missing from the list above
  found = lib.filter (file: builtins.match "(.*-)?backup-exclude\\.nix" (baseNameOf file) != null) (
    lib.filesystem.listFilesRecursive ./..
  );
  missing = lib.subtractLists (map toString excludes) (map toString found);
in {
  imports = [./options.nix ./mysql.nix] ++ excludes;

  # Defaults of each backup. One can set its own, paths and exclude are added to these.
  options.services.restic.backups = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule (backup: {
      passwordFile = lib.mkDefault config.age.secrets.restic-password.path;
      initialize = lib.mkDefault true;
      # Everything the host keeps across reboots.
      paths = [globals.persist.root];
      inherit (config.psychonaut.backup) exclude;
      pruneOpts = lib.mkDefault [
        # Also prunes snapshots taken while the paths were different
        "--group-by host"
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
      ];
      # Structure check after each run (does not read the data back)
      runCheck = lib.mkDefault true;
      # A killed prune or check leaves its lock behind, which would fail every later run.
      # Removes stale locks only. Fails while there is no repository yet.
      backupPrepareCommand = let
        options = lib.concatMapStrings (option: " -o ${option}") backup.config.extraOptions;
      in
        lib.mkDefault "${lib.getExe backup.config.package}${options} unlock || true";
    }));
  };

  config = {
    assertions = [
      {
        assertion = missing == [];
        message = "Add to `excludes` in modules/backup/common.nix: ${toString (map (lib.removePrefix "${toString ./..}/") missing)}";
      }
    ];

    age.secrets.restic-password.file = globals.secrets "restic-password.age";

    # Stay out of the way of the game, DreamDaemon runs at a higher priority.
    systemd.services = lib.mapAttrs' (name: _:
      lib.nameValuePair "restic-backups-${name}" {
        serviceConfig = {
          Nice = 19;
          IOSchedulingClass = "idle";
          # A oneshot has no limit by default and a stuck one would never fail, so no alert
          TimeoutStartSec = lib.mkDefault "6h";
        };
      })
    config.services.restic.backups;

    # Program group for the process exporter (modules/monitoring), unused without it
    services.prometheus.exporters.process.settings.process_names = [
      {
        name = "backup";
        comm = [".restic-wrapped"];
      }
    ];
  };
}
