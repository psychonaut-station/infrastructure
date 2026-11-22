# Imported by the modules that exclude something, so they work without a backup too.
{lib, ...}: {
  options.psychonaut.backup.exclude = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [];
    description = "Paths every backup of this host leaves out, as restic patterns.";
  };
}
