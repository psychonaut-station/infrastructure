{globals, ...}: {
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
    ../../modules/backup/local.nix
    ../../modules/cloudflared.nix
    ../../modules/psychonaut/website.nix
    ../../modules/psychonaut/bot
    ../../modules/psychonaut/api
    ../../modules/psychonaut/wiki
    ../../modules/psychonaut/game-logs
    ../../modules/psychonaut/cdn.nix
    ../../modules/psychonaut/ytdlp.nix
    ./hardware.nix
  ];

  # TGS instances, created in the panel. The first is the main one.
  psychonaut.tgs.instances = [
    {
      name = "psychonaut";
      title = "Psychonaut Station";
      port = 3131;
      database = "ss13";
      event-scripts = [
        ../../modules/tgs/EventScripts/PreCompile-tgstation.sh
        ../../modules/psychonaut/game-logs/WorldReboot-game-logs.sh
      ];
    }
  ];

  # Cloudflare tunnel psychonaut-prod
  psychonaut.tunnel = {
    id = "a29135bd-57d5-4b53-bb09-0c4e990a8fcb";
    credentials = globals.secrets "cloudflared.age";
  };

  networking.hostName = "psychonaut-prod";
  # Marks the ZFS pool as this host's. Random, unique per host, never changed.
  networking.hostId = "3663d0a2";
  system.stateVersion = "26.05";
}
