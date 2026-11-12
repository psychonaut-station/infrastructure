_: {
  imports = [
    ../../modules/base.nix
    ../../modules/openssh.nix
    ../../modules/users.nix
    ../../modules/wireguard.nix
    ../../modules/mariadb.nix
    ../../modules/cockpit.nix
    ../../modules/tgs
    ../../modules/backup.nix
    ./hardware.nix
  ];

  networking.hostName = "psychonaut-vm";
  system.stateVersion = "26.05";
}
