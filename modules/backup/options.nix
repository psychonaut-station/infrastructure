# What the backups save, declared by each module next to the state it persists. Imported by
# those modules, so they work without a backup too. Persisting a path doesn't back it up,
# common.nix fails evaluation for a persisted path that is in neither include nor skip.
{lib, ...}: let
  paths = description:
    lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      inherit description;
    };
in {
  options.psychonaut.backup = {
    include = paths "Paths every backup of this host saves.";
    exclude = paths "Paths inside the included ones that every backup leaves out, as restic patterns.";
    skip = paths "Persisted paths the backups leave out on purpose. Only read by the check in common.nix.";
    after = paths ''
      Units every backup runs after and requires, which write a consistent copy of a running
      service's data (a database dump) for it to save. One that fails fails the backup.
    '';
  };
}
