{
  config,
  pkgs,
  globals,
  ...
}: let
  inherit (globals) vpn;
  key-dir = "/var/lib/wireguard";
  key-file = "${key-dir}/private.key";
  key-dir-perms = {
    user = "root";
    group = "systemd-network";
    mode = "0750";
  };
in {
  imports = [./backup/options.nix];

  # Its netdev and network are networkd's. Enabling networkd here alone would leave it next to
  # scripted networking, both could manage the same interface.
  assertions = [
    {
      assertion = config.networking.useNetworkd;
      message = "modules/wireguard.nix needs networkd: set networking.useNetworkd";
    }
  ];

  # The private key is generated on the host and never enters the repo or the Nix store.
  # Read the public key with: sudo wg show ${vpn.interface} public-key
  systemd.services.wireguard-keygen = {
    description = "Generate the WireGuard private key";
    wantedBy = ["systemd-networkd.service"];
    before = ["systemd-networkd.service"];
    after = ["systemd-tmpfiles-setup.service"];
    unitConfig.ConditionPathExists = "!${key-file}";
    path = [pkgs.wireguard-tools];
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
    script = ''
      wg genkey > ${key-file}
      # networkd reads the key as the systemd-network user
      chgrp systemd-network ${key-file}
      chmod 0640 ${key-file}
    '';
  };

  # networkd must be able to enter the directory to read the key
  systemd.tmpfiles.settings."10-wireguard".${key-dir}.d = key-dir-perms;

  # A new key on every boot would cut off every client
  environment.persistence.${globals.persist.system}.directories = [
    ({directory = key-dir;} // key-dir-perms)
  ];
  # Clients know the host by its public key
  psychonaut.backup.include = ["${globals.persist.system}${key-dir}"];

  systemd.network = {
    netdevs."50-${vpn.interface}" = {
      netdevConfig = {
        Kind = "wireguard";
        Name = vpn.interface;
      };
      wireguardConfig = {
        PrivateKeyFile = key-file;
        ListenPort = vpn.port;
      };
      wireguardPeers =
        map (peer: {
          PublicKey = peer.public-key;
          AllowedIPs = ["${peer.address}/32"];
        })
        vpn.peers;
    };
    networks."50-${vpn.interface}" = {
      matchConfig.Name = vpn.interface;
      address = ["${vpn.address}/24"];
      # The host stays online even when no client is connected
      linkConfig.RequiredForOnline = "no";
    };
  };

  networking.firewall.allowedUDPPorts = [vpn.port];
  networking.firewall.trustedInterfaces = [vpn.interface];

  environment.systemPackages = [pkgs.wireguard-tools];
}
