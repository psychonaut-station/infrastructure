{globals, ...}: {
  imports = [
    ../../modules/base.nix
    ../../modules/impermanence.nix
    ../../modules/openssh.nix
    ../../modules/agenix.nix
    ../../modules/users
    ../../modules/wireguard.nix
    ../../modules/mariadb.nix
    ../../modules/monitoring
    ../../modules/tgs
    ../../modules/backup/b2.nix
    ../../modules/cloudflared.nix
    ../../modules/wiki
    ../../modules/psychonaut/website
    ../../modules/psychonaut/bot
    ../../modules/psychonaut/api
    ../../modules/psychonaut/game-logs
    ../../modules/psychonaut/game-logs/archive.nix
    ../../modules/psychonaut/server-config
    ../../modules/psychonaut/cdn
    ../../modules/psychonaut/ytdlp
    ../../modules/attic.nix
    ./hardware.nix
  ];

  # TGS instances, created in the panel. The first is the main one.
  psychonaut.tgs.instances = [
    ({config, ...}: {
      name = "tgstation";
      title = "Psychonaut Station";
      port = 1337;
      database = {
        name = "ss13";
        password = globals.secrets.game-db-password;
      };
      event-scripts = [
        ../../modules/tgs/EventScripts/PreCompile-tgstation.sh
        ../../modules/tgs/EventScripts/PostCompile-rsc.sh
        ../../modules/tgs/EventScripts/DeploymentActivation-rsc.sh
        ../../modules/psychonaut/game-logs/WorldReboot-game-logs.sh
      ];
      logs-archive.enable = true;
      server-config = {
        enable = true;
        repository = "https://github.com/psychonaut-station/server-config";
        secrets = {
          "comms.txt" = globals.secrets.game-comms;
          "word_filter.toml" = globals.secrets.game-word-filter;
        };
        secret-entries.FEEDBACK_PASSWORD = config.database.password;
        # The repository holds production's config. $reset sets an entry back to its
        # default, the only way to empty a list entry (a repeated one adds to it).
        overrides = ''
          SQL_ENABLED
          # Not localhost, which resolves to ::1 first
          ADDRESS 127.0.0.1
          PORT ${toString globals.mariadb.port}
          FEEDBACK_DATABASE ${config.database.name}
          FEEDBACK_TABLEPREFIX
          FEEDBACK_LOGIN ${config.database.user}

          # A test server, not listed on BYOND's hub
          HUB 0
          PUBLIC_ADDRESS ${globals.public-address}:${toString config.port}

          # From PostCompile-rsc.sh. http, BYOND can't download over https.
          $reset EXTERNAL_RSC_URLS
          EXTERNAL_RSC_URLS http://${globals.cdn.domain}/instances/${config.name}/tgstation.zip

          # No round announcements or pings in production's Discord channels and roles
          $reset CHANNEL_ANNOUNCE_NEW_GAME
          $reset CHANNEL_ANNOUNCE_END_GAME
          $reset CHAT_NEW_GAME_NOTIFICATIONS
          $reset NEW_PLAYER_ALERT_ROLE_ID
        '';
      };
    })
  ];

  # Cloudflare tunnel psychonaut-vm
  psychonaut.tunnel = {
    id = "4a31d449-7f80-48e3-a224-9a6a7d08953b";
    credentials = globals.secrets.cloudflared;
  };

  psychonaut.logs-archive.bwlimit = "1M";

  # PHP workers for the wiki, each can take PHP's 128 MB. The module's 32 don't fit in 4 GB.
  services.mediawiki.poolConfig."pm.max_children" = 8;
  # Under the ~1.2 GB available with everything running
  systemd.services.phpfpm-mediawiki.serviceConfig.MemoryMax = "768M";

  networking.hostName = "psychonaut-mina";
  # Marks the ZFS pool as this host's. Random, unique per host, never changed.
  networking.hostId = "ad0a83d2";
  system.stateVersion = "26.11";
}
