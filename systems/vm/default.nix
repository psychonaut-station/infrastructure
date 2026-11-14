_: {
  imports = [
    ../../modules/base.nix
    ../../modules/impermanence.nix
    ../../modules/openssh.nix
    ../../modules/users.nix
    ../../modules/wireguard.nix
    ../../modules/mariadb.nix
    ../../modules/cockpit.nix
    ../../modules/monitoring
    ../../modules/tgs
    ../../modules/backup.nix
    ./hardware.nix
  ];

  networking.hostName = "psychonaut-vm";
  # Marks the ZFS pool as this host's. Random, unique per host, never changed.
  networking.hostId = "ad0a83d2";
  system.stateVersion = "26.05";
}
