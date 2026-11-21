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
    # Not until its tunnel exists (psychonaut.tunnel below)
    # ../../modules/cloudflared.nix
    ../../modules/psychonaut/website.nix
    ../../modules/psychonaut/bot
    ../../modules/psychonaut/api
    ../../modules/psychonaut/wiki
    ../../modules/psychonaut/game-logs
    ../../modules/psychonaut/cdn.nix
    ./hardware.nix
  ];

  # Cloudflare tunnel psychonaut-prod, to be created (`cloudflared tunnel create`)
  # psychonaut.tunnel = {
  #   id = "";
  #   credentials = ../../secrets/cloudflared-prod.age;
  # };

  networking.hostName = "psychonaut-prod";
  # Marks the ZFS pool as this host's. Random, unique per host, never changed.
  networking.hostId = "3663d0a2";
  system.stateVersion = "26.05";
}
