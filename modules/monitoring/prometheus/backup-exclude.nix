# What every backup leaves out of Prometheus' state. Imported by prometheus.nix and by the
# backup (modules/backup/common.nix), so the rule stays when Prometheus is removed but its
# files are not. stateDir is nixpkgs' option, defined whether Prometheus runs or not.
{
  config,
  globals,
  ...
}: {
  imports = [../backup/options.nix];

  # The metrics history, not worth restoring
  psychonaut.backup.exclude = ["${globals.persist.system}/var/lib/${config.services.prometheus.stateDir}"];
}
