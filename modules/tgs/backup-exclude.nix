# What every backup leaves out of TGS's home. Imported by the TGS module and by the backup
# (modules/backup/common.nix), so the rules stay when TGS is removed but its files are not.
{globals, ...}: {
  imports = [../backup/options.nix];

  # TGS downloads or rebuilds these. To restore, clone from the panel, then deploy.
  psychonaut.backup.exclude = let
    root = "${globals.persist.system}${globals.tgs.root-path}";
    instances = "${globals.persist.system}${globals.tgs.instances-path}";
  in [
    "${root}/.tgstation-server/lib" # TGS itself
    "${root}/.bun"
    "${root}/.cargo"
    "${instances}/*/Game" # compiled deployments
    "${instances}/*/Repository" # the cloned codebase
    "${instances}/*/Configuration/EventScriptsScratch" # Rust checkouts and build caches
  ];
}
