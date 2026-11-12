# Nightly backup into a restic repository on this host. The repository is not a backup
# by itself (same disk): the owner's desktop pulls it over the VPN with
# scripts/pull-backup.sh. Pointing `repository` at a remote (B2, a storage box) later
# needs no other change.
#
# Restore on another machine (the password is in secrets/restic-password.age):
#   restic -r <repo> snapshots
#   restic -r <repo> restore latest --target <dir> [--include <path>]
{
  config,
  pkgs,
  globals,
  ...
}: let
  root = "/var/backup";
  tgs = globals.tgs.root-path;
in {
  age.secrets.restic-password.file = ../secrets/restic-password.age;

  # A dump is consistent, while copying MariaDB's files during writes can give a copy
  # that does not start. InnoDB dumps in one transaction without locking the tables.
  services.mysqlBackup = {
    enable = true;
    databases = ["tgstation_server"];
    singleTransaction = true;
    compressionAlg = "zstd";
    location = "${root}/mysql";
  };
  # Dumps run right before each restic backup (below), not on their own timer.
  systemd.timers.mysql-backup.enable = false;

  services.restic.backups.local = {
    repository = "${root}/restic";
    passwordFile = config.age.secrets.restic-password.path;
    initialize = true;
    paths = [
      tgs
      config.services.mysqlBackup.location
      # Hand-made until it moves to agenix
      config.services.tgstation-server.environmentFile
      # Host identity: agenix decrypts with the host key, the VPN peers know the
      # WireGuard key. Keeping both lets a reinstall come back unchanged.
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_ed25519_key.pub"
      "/var/lib/wireguard"
      # UID/GID map, so restored files keep their owners
      "/var/lib/nixos"
    ];
    # Caches that rebuild themselves. Without EventScriptsScratch the first compile
    # after a restore rebuilds the Rust libraries (~20 min). The repository clone and
    # the compiled game stay: re-cloning takes ~20 min and GitHub can stall.
    exclude = [
      "${globals.tgs.instances-path}/*/Configuration/EventScriptsScratch"
      "${tgs}/.bun"
      "${tgs}/.cargo"
    ];
    timerConfig = {
      OnCalendar = "06:00";
      Persistent = true;
    };
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 6"
    ];
    # Structure check after each run (does not read the data back)
    runCheck = true;
  };

  systemd.services = let
    # Stay out of the way of the game: DreamDaemon runs at a higher priority.
    background = {
      Nice = 19;
      IOSchedulingClass = "idle";
    };
  in {
    restic-backups-local = {
      # A failed dump fails the backup, rather than saving last night's dump again.
      requires = ["mysql-backup.service"];
      after = ["mysql-backup.service"];
      serviceConfig = background;
    };
    mysql-backup.serviceConfig = background;
  };

  # The desktop pulls the repository with rsync, which must exist on both ends.
  environment.systemPackages = [pkgs.rsync];
}
