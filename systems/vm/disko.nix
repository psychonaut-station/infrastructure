# BIOS boot (no /sys/firmware/efi on the provider), single virtio disk.
# disko adds the EF02 partition's disk to boot.loader.grub.devices by itself.
_: {
  disko.devices.disk.main = {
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
        # Only 2 GB of RAM, the TGS and DreamMaker builds need headroom
        swap = {
          size = "4G";
          content.type = "swap";
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };
}
