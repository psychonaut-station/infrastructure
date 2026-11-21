# The ZFS pool every host uses, for disko (systems/<host>/disko.nix adds its disks).
# Datasets and the @blank snapshot are what modules/impermanence.nix and modules/backup.nix
# expect. Applied only at install, changing it later changes nothing on an installed pool.
{globals}: {
  type = "zpool";
  # 4K sectors, the safe choice when a disk doesn't report them
  options.ashift = "12";
  # Inherited by every dataset
  rootFsOptions = {
    mountpoint = "none";
    compression = "zstd";
    # journald sets ACLs on its files
    acltype = "posixacl";
    xattr = "sa";
    atime = "off";
    "com.sun:auto-snapshot" = "false";
  };

  datasets = {
    # Emptied on every boot by rolling back to @blank, taken right after creation
    root = {
      type = "zfs_fs";
      mountpoint = "/";
      postCreateHook = "zfs list -H -o name zroot/root@blank || zfs snapshot zroot/root@blank";
    };
    nix = {
      type = "zfs_fs";
      mountpoint = "/nix";
    };
    persist = {
      type = "zfs_fs";
      mountpoint = globals.persist.root;
    };
    # The restic repository and the database dumps (modules/backup.nix). Not under
    # /persist so the backup does not back up itself.
    backup = {
      type = "zfs_fs";
      mountpoint = globals.backup.root;
    };
    # Never mounted. ZFS needs free space even to delete (copy-on-write), so this
    # keeps a full pool recoverable, lower the reservation to make room.
    reserved = {
      type = "zfs_fs";
      options = {
        mountpoint = "none";
        refreservation = "2G";
      };
    };
  };
}
