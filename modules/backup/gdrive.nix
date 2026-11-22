# Nightly backup into an off-site restic repository on Google Drive. The OAuth client may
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
}: {
  imports = [./common.nix];

  # Root writes renewed access tokens into the decrypted copy, lost on activation, which
  # is fine because the refresh token stays the same.
  age.secrets.rclone-gdrive.file = globals.secrets "rclone-gdrive.age";

  services.restic.backups.gdrive = {
    repository = "rclone:gdrive:${config.networking.hostName}/restic";
    rcloneConfigFile = config.age.secrets.rclone-gdrive.path;
    timerConfig = {
      OnCalendar = "06:30";
      Persistent = true;
    };
  };

  systemd.services.restic-backups-gdrive = {
    # Not at the same time, if the host has the local backup too
    after = ["restic-backups-local.service"];
    # A oneshot has no limit by default and a stuck upload would never fail, so no alert
    serviceConfig.TimeoutStartSec = "6h";
  };

  # restic runs rclone. Adds to the group common.nix declares.
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "backup";
      comm = [".rclone-wrapped"];
    }
  ];
}
