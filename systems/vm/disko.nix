# BIOS boot (no /sys/firmware/efi on the provider), single virtio disk.
# disko adds the EF02 partition's disk to boot.loader.grub.devices by itself.
# Datasets and the @blank snapshot are what modules/impermanence.nix expects.
{globals, ...}: {
  disko.devices = {
    disk.main = {
      type = "disk";
      device = "/dev/vda";
      content = {
        type = "gpt";
        partitions = {
          # GRUB core image on a GPT disk booted by BIOS
          bios = {
            size = "1M";
            type = "EF02";
          };
          # GRUB can't read every ZFS feature (zstd among them), so kernels and
          # initrds live on plain ext4. Outside the pool, so it is not rolled back.
          boot = {
            size = "1G";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/boot";
            };
          };
          # Headroom when memory runs out.
          # A partition, not a zvol because swap on ZFS can deadlock.
          swap = {
            size = "4G";
            content.type = "swap";
          };
          zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "zroot";
            };
          };
        };
      };
    };

    zpool.zroot = {
      type = "zpool";
      # 4K sectors, the safe choice when a virtual disk doesn't report them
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
        # keeps a full pool recoverable: lower the reservation to make room.
        reserved = {
          type = "zfs_fs";
          options = {
            mountpoint = "none";
            refreservation = "2G";
          };
        };
      };
    };
  };

  # /boot is a 1 GB partition, each generation can bring its own kernel and initrd
  boot.loader.grub.configurationLimit = 10;
}
