# BIOS boot (no /sys/firmware/efi on the provider), single virtio disk.
# disko adds the EF02 partition's disk to boot.loader.grub.devices by itself.
# The pool itself is lib/zroot.nix.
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

    zpool.zroot = import ../../lib/zroot.nix {inherit globals;};
  };

  # /boot is a 1 GB partition, each generation can bring its own kernel and initrd
  boot.loader.grub.configurationLimit = 10;
}
