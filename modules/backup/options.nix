# What the backups save, declared by each module next to the state it persists. Imported by
# those modules, so they work without a backup too. Persisting a path doesn't back it up.
{lib, ...}: {
  options.psychonaut.backup = {
    include = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Paths every backup of this host saves.";
    };
    exclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Paths inside the included ones that every backup leaves out, as restic patterns.";
    };
  };
}
