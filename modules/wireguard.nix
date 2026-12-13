{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (globals) vpn;
  key-dir = "/var/lib/wireguard";
  key-file = "${key-dir}/private.key";
  psk-file = peer: "${key-dir}/psk-${peer.name}.key";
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

  # The private key and the preshared keys are generated on the host, whichever is missing, and
  # never enter the repo or the Nix store. For a client's config:
  #   sudo wg show ${vpn.interface} public-key
  #   sudo cat ${key-dir}/psk-<name>.key
  systemd.services.wireguard-keygen = {
    description = "Generate the WireGuard private and preshared keys";
    wantedBy = ["systemd-networkd.service"];
    before = ["systemd-networkd.service"];
    after = ["systemd-tmpfiles-setup.service"];
    path = [pkgs.wireguard-tools];
    serviceConfig = {
      # Not RemainAfterExit, because a new peer changes the netdev, the deploy restarts networkd,
      # and that starts this inactive unit again first
      Type = "oneshot";
      UMask = "0077";
    };
    script = let
      generate = command: file: ''
        if [ ! -e ${file} ]; then
          ${command} > ${file}
          # networkd reads it as the systemd-network user
          chgrp systemd-network ${file}
          chmod 0640 ${file}
        fi
      '';
    in
      generate "wg genkey" key-file
      + lib.concatMapStrings (peer: generate "wg genpsk" (psk-file peer)) vpn.peers;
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
          PresharedKeyFile = psk-file peer;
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
