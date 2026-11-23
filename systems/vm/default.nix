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
    ../../modules/backup/gdrive.nix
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
      name = "tgstation";
      title = "Psychonaut Station";
      port = 1337;
      database = "ss13";
      event-scripts = [
        ../../modules/tgs/EventScripts/PreCompile-tgstation.sh
        ../../modules/psychonaut/game-logs/WorldReboot-game-logs.sh
      ];
    }
  ];

  # Cloudflare tunnel psychonaut-vm
  psychonaut.tunnel = {
    id = "e031924e-4675-4e08-8621-55cfc88a0ef8";
    credentials = globals.secrets "cloudflared.age";
  };

  # PHP workers for the wiki, each can take PHP's 128 MB. The module's 32 don't fit in 4 GB.
  services.mediawiki.poolConfig."pm.max_children" = 8;
  # Under the ~1.2 GB available with everything running
  systemd.services.phpfpm-mediawiki.serviceConfig.MemoryMax = "768M";

  networking.hostName = "psychonaut-vm";
  # Marks the ZFS pool as this host's. Random, unique per host, never changed.
  networking.hostId = "ad0a83d2";
  system.stateVersion = "26.05";
}
