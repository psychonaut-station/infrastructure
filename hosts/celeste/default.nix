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
    ../../modules/cloudflare-dns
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
      name = "psychonaut";
      title = "Psychonaut Station";
      port = 3131;
      database = {
        name = "psychonaut";
        password = globals.secrets.game-db-password;
      };
      event-scripts = [
        ../../modules/tgs/EventScripts/PreCompile-tgstation.sh
        ../../modules/tgs/EventScripts/PostCompile-rsc.sh
        ../../modules/tgs/EventScripts/DeploymentActivation-rsc.sh
        ../../modules/tgs/EventScripts/PostCompile-achievements.sh
        ../../modules/psychonaut/game-logs/WorldReboot-game-logs.sh
      ];
      logs-archive.enable = true;
      server-config = {
        enable = true;
        repository = "https://github.com/psychonaut-station/server-config";
        secrets = {
          "comms.txt" = globals.secrets.game-comms;
          "secret_config.txt" = globals.secrets.game-secret;
          "word_filter.toml" = globals.secrets.game-word-filter;
        };
        secret-entries = {
          APITOKEN = globals.secrets.api-exposed-key;
          FEEDBACK_PASSWORD = config.database.password;
        };
        overrides = ''
          SQL_ENABLED
          # Not localhost, which resolves to ::1 first
          ADDRESS 127.0.0.1
          PORT ${toString globals.mariadb.port}
          FEEDBACK_DATABASE ${config.database.name}
          FEEDBACK_TABLEPREFIX
          FEEDBACK_LOGIN ${config.database.user}

          # From PostCompile-rsc.sh. http, BYOND can't download over https.
          $reset EXTERNAL_RSC_URLS
          EXTERNAL_RSC_URLS http://${globals.cdn.domain}/instances/${config.name}/tgstation.zip

          INVOKE_YOUTUBEDL http://${globals.ytdlp.container.address}:${toString globals.ytdlp.container.port}
          APIURL http://127.0.0.1:${toString globals.api.port}/v2
        '';
      };
    })
  ];

  # Cloudflare tunnel psychonaut-prod
  psychonaut.tunnel = {
    id = "8df1c38a-ba68-4954-93e5-e289d413bfd8";
    credentials = globals.secrets.cloudflared;
  };

  networking.hostName = "psychonaut-celeste";
  # Marks the ZFS pool as this host's. Random, unique per host, never changed.
  networking.hostId = "3663d0a2";
  system.stateVersion = "26.11";
}
