# Dedicated server: AMD Ryzen 7 PRO 8700GE, 64 GB, two Samsung PM9A1 NVMe disks,
# Intel I210 network card (igb, loaded by udev).
{inputs, ...}: let
  # The network card's
  mac = "9c:6b:00:89:45:b7";
in {
  imports = [
    inputs.disko.nixosModules.disko
    ./disko.nix
  ];

  # The pool is on NVMe. USB for a keyboard on the provider's remote console.
  boot.initrd.availableKernelModules = ["nvme" "xhci_pci" "usbhid"];
  hardware.cpu.amd.updateMicrocode = true;

  # ZFS's read cache (ARC) takes most free RAM by default and gives it back slowly.
  # Capped at 16 GiB of the 64 GB, the rest stays for the game and the services.
  boot.kernelParams = ["zfs.zfs_arc_max=${toString (16 * 1024 * 1024 * 1024)}"];

  # The same name on every host. Given when udev first sees the card, so a change needs
  # a reboot.
  systemd.network.links."10-wan" = {
    matchConfig.MACAddress = mac;
    linkConfig.Name = "wan0";
  };

  # Hetzner: IPv4 from DHCP, IPv6 static (::2 of the server's /64, gateway fe80::1).
  # Matched by MAC, so it doesn't depend on the name.
  # See https://wiki.nixos.org/wiki/Install_NixOS_on_Hetzner_Online
  networking.useDHCP = false;
  systemd.network.networks."10-wan" = {
    matchConfig.MACAddress = mac;
    networkConfig.DHCP = "ipv4";
    networkConfig.IPv6AcceptRA = false;
    address = ["2a01:4f8:221:261e::2/64"];
    routes = [{Gateway = "fe80::1";}];
    linkConfig.RequiredForOnline = "routable";
  };
}
