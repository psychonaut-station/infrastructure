# Nightly backup into a restic repository on this host. The repository is not a backup
# by itself (same disk): the owner's desktop pulls it over the VPN with
# scripts/pull-backup.sh.
{
  pkgs,
  globals,
  ...
}: {
  imports = [./common.nix];

  services.restic.backups.local = {
    repository = globals.backup.repo;
    timerConfig = {
      OnCalendar = "06:00";
      Persistent = true;
    };
  };

  # The desktop pulls the repository with rsync, which must exist on both ends.
  environment.systemPackages = [pkgs.rsync];
}
