# Impermanence: every boot starts from an empty /, so all state the host keeps must be declared.
# Expects the ZFS layout of systems/<host>/disko.nix: pool zroot, dataset zroot/root with its @blank
# snapshot, and the persistent dataset at globals.persist.root.
#
# Each module persists its own state next to its service:
#   environment.persistence.${globals.persist.system}.directories = [...];
#
# Anything not listed is gone after a reboot. Persisting is not backing up: each module also lists
# each persisted path in psychonaut.backup.include or, to leave it out, in psychonaut.backup.skip
# (modules/backup), or evaluation fails.
{
  config,
  inputs,
  globals,
  ...
}: {
  imports = [inputs.impermanence.nixosModules.impermanence ./backup/options.nix];

  boot = {
    supportedFilesystems = ["zfs"];
    # nixos-anywhere exports the pool after installing, so it imports without force.
    # Forcing skips ZFS's check that no other host is using the pool.
    zfs.forceImportRoot = false;
  };
  services.zfs.autoScrub.enable = true;

  # Rolls / back to its blank snapshot on every boot, between the pool import and the root mount
  # (from tg-infra). Failures are logged rather than failing the unit, so a missed rollback costs
  # one boot with a stale /, while a failed initrd unit leaves a remote host at an emergency shell
  # nobody can reach.
  boot.initrd.systemd.enable = true;
  boot.initrd.systemd.services.rollback-root = {
    description = "Roll back zroot/root to its blank snapshot";
    wantedBy = ["initrd.target"];
    after = ["zfs-import-zroot.service"];
    before = ["sysroot.mount"];
    unitConfig.DefaultDependencies = "no";
    serviceConfig.Type = "oneshot";
    script = ''
      ${config.boot.zfs.package}/bin/zfs rollback -r zroot/root@blank \
        || echo "rollback-root: rollback failed; this boot keeps the previous /"
    '';
  };

  # Mounted in the initrd: agenix decrypts with the SSH host key kept here (modules/openssh.nix)
  # during activation.
  fileSystems.${globals.persist.root}.neededForBoot = true;

  environment.persistence.${globals.persist.system} = {
    directories = [
      "/var/log"
      # UID/GID map: without it, users without a fixed UID can get a new one and lose access to
      # their persisted files.
      "/var/lib/nixos"
      # Last run of Persistent=true timers (backups, GC), or they all run on every boot
      "/var/lib/systemd/timers"
      "/var/lib/systemd/coredump"
    ];
    # The journal keeps its files under /var/log/journal/<machine-id>
    files = ["/etc/machine-id"];
  };
  psychonaut.backup = {
    include = map (path: "${globals.persist.system}${path}") ["/var/log" "/var/lib/nixos" "/etc/machine-id"];
    skip = map (path: "${globals.persist.system}${path}") ["/var/lib/systemd/timers" "/var/lib/systemd/coredump"];
  };
}
