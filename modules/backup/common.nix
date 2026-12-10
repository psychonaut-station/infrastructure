# What every backup shares, whatever its repository: what is backed up, the password, the retention,
# the database dumps (mysql.nix). Imported by modules which don't depend on each other, a host
# may import multiple of them.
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
  cfg = config.psychonaut.backup;
  # Every persisted directory and file must be under an include or a skip, so a module
  # that persists state can't forget its backup. `or`: a host without impermanence.
  # A user's entries (users.<name>) are kept apart from the root's lists.
  paths = entries:
    map (dir: dir.persistentStoragePath + dir.dirPath) entries.directories
    ++ map (file: file.persistentStoragePath + file.filePath) entries.files;
  persisted =
    lib.concatMap (root: paths root ++ lib.concatMap paths (lib.attrValues root.users))
    (lib.attrValues (config.environment.persistence or {}));
  declared = cfg.include ++ cfg.skip;
  undeclared = lib.filter (path: !lib.any (parent: path == parent || lib.hasPrefix "${parent}/" path) declared) persisted;
in {
  imports = [./options.nix ./mysql.nix];

  # Defaults of each backup. One can set its own, paths and exclude are added to these.
  options.services.restic.backups = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule (backup: {
      passwordFile = lib.mkDefault config.age.secrets.restic-password.path;
      initialize = lib.mkDefault true;
      # What the modules declare, not all of /persist
      paths = cfg.include;
      inherit (cfg) exclude;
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
        assertion = undeclared == [];
        message = "Persisted but in neither psychonaut.backup.include nor skip, add it next to its persistence entry: ${toString undeclared}";
      }
    ];

    age.secrets.restic-password.file = globals.secrets.restic-password;

    systemd.services = lib.mapAttrs' (name: _:
      lib.nameValuePair "restic-backups-${name}" {
        # A failed copy fails the backup, rather than saving last night's copy again.
        inherit (cfg) after;
        requires = cfg.after;
        serviceConfig = {
          # Stay out of the way of the game, DreamDaemon runs at a higher priority.
          Nice = 19;
          IOSchedulingClass = "idle";
          # A oneshot has no limit by default and a stuck one would never fail, so no alert
          TimeoutStartSec = lib.mkDefault "6h";
        };
      })
    config.services.restic.backups;

    services.prometheus.exporters.process.settings.process_names = [
      {
        name = "backup";
        comm = [".restic-wrapped"];
      }
    ];
  };
}
