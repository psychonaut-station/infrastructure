# A second restic repository, off-site on Google Drive, independent of the one on this
# host (modules/backup.nix): damage to one doesn't reach the other. The OAuth client may
# only touch files it created (scope drive.file), but that includes this repository, so
# it doesn't protect against a compromised host. Files pruned here stay in Drive's trash
# for 30 days and use quota until then.
#
# Restore on another machine: rclone's config is in secrets/<host>/rclone-gdrive.age,
#   RCLONE_CONFIG=<file> restic -r rclone:gdrive:<hostname>/restic snapshots
{
  config,
  globals,
  ...
}: let
  inherit (config.services.restic.backups) local;
in {
  # Root writes renewed access tokens into the decrypted copy, lost on activation, which
  # is fine because the refresh token stays the same.
  age.secrets.rclone-gdrive.file = globals.secrets "rclone-gdrive.age";

  services.restic.backups.gdrive = {
    # Other modules add their excludes to the local backup
    inherit (local) passwordFile paths exclude pruneOpts runCheck;
    repository = "rclone:gdrive:${config.networking.hostName}/restic";
    rcloneConfigFile = config.age.secrets.rclone-gdrive.path;
    initialize = true;
    timerConfig = {
      OnCalendar = "06:30";
      Persistent = true;
    };
  };

  systemd.services.restic-backups-gdrive = {
    # A failed dump fails the backup, rather than saving last night's dump again.
    requires = ["mysql-backup.service"];
    after = ["mysql-backup.service" "restic-backups-local.service"];
    serviceConfig = {
      Nice = 19;
      IOSchedulingClass = "idle";
      # A oneshot has no limit by default and a stuck upload would never fail, so no alert
      TimeoutStartSec = "6h";
    };
  };
}
