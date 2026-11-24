# What every backup leaves out of podman's state. Imported by podman.nix and by the backup
# (modules/backup/common.nix), so the rule stays when podman is removed but its files are not.
{globals, ...}: {
  imports = [./backup/options.nix];

  # Containers are recreated on every start and keep nothing here.
  psychonaut.backup.exclude = ["${globals.persist.system}/var/lib/containers"];
}
