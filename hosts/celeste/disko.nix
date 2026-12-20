# UEFI boot, two NVMe disks: the ZFS pool is a mirror, and each disk has its own ESP
# with GRUB, the kernels and the initrds, so either disk can boot the host alone.
# The pool itself is lib/zroot.nix. No swap partition, zram only (modules/base.nix).
{globals, ...}: let
  disks = {
    a = "/dev/disk/by-id/nvme-SAMSUNG_MZVL2512HCJQ-00B00_S675NF0X356366";
    b = "/dev/disk/by-id/nvme-SAMSUNG_MZVL2512HCJQ-00B00_S675NF0X378781";
  };

  disk = device: esp-mount: {
    type = "disk";
    inherit device;
    content = {
      type = "gpt";
      partitions = {
        # vfat, the firmware reads nothing else. GRUB can't read every ZFS feature
        # (zstd among them), so the kernels and initrds are here too.
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = esp-mount;
            # Without nofail a dead disk stops the boot at its missing ESP
            mountOptions = ["umask=0077" "nofail"];
          };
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
in {
  disko.devices = {
    disk.a = disk disks.a "/boot";
    disk.b = disk disks.b "/boot-fallback";

    zpool.zroot =
      import ../../lib/zroot.nix {inherit globals;}
      // {
        # Both disks hold all the data, usable size is one disk
        mode = "mirror";
      };
  };

  boot.loader = {
    # GRUB at the removable path (\EFI\BOOT\BOOTX64.EFI) of each ESP. NixOS adds no
    # firmware boot entry because one could go before PXE, which the provider's rescue
    # system needs first. The entries are made once by hand after the install.
    efi.canTouchEfiVariables = false;
    grub = {
      enable = true;
      efiSupport = true;
      efiInstallAsRemovable = true;
      # Kernels, initrds and GRUB go to both ESPs on every deploy
      mirroredBoots = [
        {
          devices = ["nodev"];
          path = "/boot";
          efiSysMountPoint = "/boot";
        }
        {
          devices = ["nodev"];
          path = "/boot-fallback";
          efiSysMountPoint = "/boot-fallback";
        }
      ];
      # Each generation can bring its own kernel and initrd, on a 1 GB ESP
      configurationLimit = 10;
    };
  };
}
