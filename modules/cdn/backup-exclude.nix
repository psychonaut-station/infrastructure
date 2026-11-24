# What every backup leaves out of the CDN. Imported by cdn.nix and by the backup
# (modules/backup/common.nix), so the rules stay when the CDN is removed but its files are not.
# They follow the host's TGS instances, an instance dropped from that list *loses its rule*.
{
  config,
  globals,
  ...
}: {
  imports = [../backup/options.nix ../tgs/options.nix];

  # Each instance's directory, built again on every deploy of the game.
  # Not the rest of /var/lib/cdn, which holds files copied by hand.
  psychonaut.backup.exclude = map (instance: "${globals.persist.system}/var/lib/cdn/${instance.name}") config.psychonaut.tgs.instances;
}
