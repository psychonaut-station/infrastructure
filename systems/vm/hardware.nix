{
  inputs,
  modulesPath,
  ...
}: {
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix")
    inputs.disko.nixosModules.disko
    ./disko.nix
  ];

  services.qemuGuest.enable = true;

  # The provider has no DHCP. Matched by MAC since the NixOS interface name (ens18)
  # differs from the provider image (eth0, net.ifnames=0).
  networking.useDHCP = false;
  networking.useNetworkd = true;
  systemd.network.networks."10-wan" = {
    matchConfig.MACAddress = "00:16:3e:fa:48:26";
    address = ["5.10.223.246/24"];
    routes = [{Gateway = "5.10.223.1";}];
    dns = ["1.1.1.1" "8.8.8.8"];
    linkConfig.RequiredForOnline = "routable";
  };
}
