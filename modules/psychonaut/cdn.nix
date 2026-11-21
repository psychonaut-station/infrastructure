# Public files at cdn.domain
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.cdn) domain;
  tgs = config.services.tgstation-server;
  # Serves the static files without TGS too. `or`: its module may not be imported.
  with-tgs = config.services.tgstation-server.enable or false;
  static = "/var/lib/cdn";
  # TGS's event scripts put files for the game here. TGS's UMask is 0077.
  # What writes here must leave its files world-readable (umask 0022), Caddy reads
  # them as others. They are public anyway.
  game-files = "${static}/${globals.tgs.game-instance}";
  # Inside TGS's home, which is 0700, so Caddy gets the game's data dir bind-mounted
  # read-only into its own mount namespace.
  game-data = "${globals.tgs.instances-path}/${globals.tgs.game-instance}/Configuration/GameStaticFiles/data";
  mounted = "/run/caddy/game-data";
in {
  imports = [../caddy.nix];

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = static;
      mode = "0755";
    }
  ];
  # Built again on every deploy of the game. Also without TGS, which may have left files.
  services.restic.backups.local.exclude = ["${globals.persist.system}${game-files}"];
  # Also fixes the owner on every boot
  systemd.tmpfiles.settings."10-cdn" = lib.mkIf with-tgs {
    ${game-files}.d = {
      user = tgs.username;
      group = tgs.groupname;
      mode = "0755";
    };
  };
  systemd.services.tgstation-server = lib.mkIf with-tgs {
    serviceConfig.ReadWritePaths = [game-files];
  };

  # "-": skipped if missing, instead of failing Caddy's start (and every site). There is
  # no data dir before the game's first run, Caddy then needs a restart to mount it.
  systemd.services.caddy.serviceConfig.BindReadOnlyPaths = lib.mkIf with-tgs ["-${game-data}:${mounted}"];

  services.caddy.virtualHosts."http://${domain}".extraConfig = ''
    encode gzip zstd

    header {
      X-Content-Type-Options nosniff
      Cache-Control "public, max-age=86400, proxy-revalidate"

      Access-Control-Allow-Origin *
      Access-Control-Allow-Methods "GET, POST, OPTIONS"
      Access-Control-Allow-Headers *
      Access-Control-Max-Age 86400
    }

    redir /favicon.ico https://${globals.website.domain}/favicon.ico permanent

    handle_path /pictures* {
      root * ${mounted}/picture_logs
      file_server browse
    }

    handle_path /character-logs* {
      root * ${mounted}/character_logs
      file_server browse
    }

    # /<ckey>/<name>.png from <first letter>/<ckey>/character_images/ in the saves.
    handle_path /characters* {
      @image path_regexp image ^/(?P<player>(?P<first>\w)\w+)/(?P<name>[^/]+)\.png$
      handle @image {
        rewrite * /{re.image.first}/{re.image.player}/character_images/{re.image.name}.png
        root * ${mounted}/player_saves
        file_server
      }
      respond 400
    }

    handle {
      root * ${static}
      file_server
    }
  '';
}
