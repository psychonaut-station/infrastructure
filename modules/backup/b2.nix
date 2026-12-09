# Nightly backup into an off-site restic repository in a Backblaze B2 bucket, one bucket per host,
# through B2's S3-compatible API (restic's documentation recommends it over its b2 backend).
#
# The host's key is limited to its bucket with listBuckets (restic's bucket check), listFiles,
# readFiles and writeFiles (uploads, and deletes by name, which only hide). It must not have
# deleteFiles (removes a version), writeBuckets (changes the rule below) or any key capability.
# The web console's presets include deleteFiles, so it is made with the CLI:
#   backblaze-b2 key create --bucket <bucket> <name> listBuckets,listFiles,readFiles,writeFiles
#
# Whatever restic deletes (pruned packs, locks) is therefore only hidden. Hidden and overwritten
# versions stay until the bucket's lifecycle rule removes them, a setting made in B2, not here
# (daysFromHidingToDeleting, 30 on our buckets), which the key can't change. A compromised host
# can hide the backups but not destroy them, the owner's key gets them back until the rule
# removes them.
#
# Read it from another machine, from secrets/:
#   set -a; source <(agenix -d <host>/b2-env.age); set +a
#   RESTIC_PASSWORD_COMMAND="agenix -d <host>/restic-password.age" restic snapshots
{
  config,
  globals,
  ...
}: {
  imports = [./common.nix];

  # RESTIC_REPOSITORY, AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY, so the module needs no repository.
  age.secrets.b2-env.file = globals.secrets.b2-env;

  services.restic.backups.b2 = {
    environmentFile = config.age.secrets.b2-env.path;
    timerConfig = {
      OnCalendar = "06:30";
      Persistent = true;
    };
  };

  # Not at the same time, if the host has the local backup too
  systemd.services.restic-backups-b2.after = ["restic-backups-local.service"];
}
