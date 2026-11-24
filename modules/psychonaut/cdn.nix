# Public files at cdn.domain
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.cdn) domain;
  inherit (config.psychonaut.tgs) instances main;
  tgs = config.services.tgstation-server;
  # Serves the static files without TGS too. `or`: its module may not be imported.
  with-tgs = config.services.tgstation-server.enable or false;
  static = "/var/lib/cdn";
  # Per instance, written by the game and TGS's event scripts, read by Caddy's group
  game-files = map (instance: "${static}/${instance.name}") instances;
  group = "cdn";
  # The main instance's data dir. Inside TGS's home, which is 0700, so Caddy gets it
  # bind-mounted read-only into its own mount namespace.
  game-data = "${globals.tgs.instances-path}/${main.name}/Configuration/GameStaticFiles/data";
  mounted = "/run/caddy/game-data";
in {
  imports = [../caddy.nix ../backup/options.nix ../tgs/options.nix];

  users.groups.${group} = lib.mkIf with-tgs {};

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = static;
      mode = "0755";
    }
  ];
  # Copied by hand
  psychonaut.backup.include = ["${globals.persist.system}${static}"];
  # The instances' directories are built again on every deploy of the game.
  psychonaut.backup.exclude = map (dir: "${globals.persist.system}${dir}") game-files;
  # Also fixes the owner on every boot. setgid gives new files the group, the default
  # ACL makes them group-readable over TGS's and the game's umask 0077.
  systemd.tmpfiles.settings."10-cdn" = lib.mkIf with-tgs (lib.genAttrs game-files (_: {
    d = {
      user = tgs.username;
      inherit group;
      mode = "2750";
    };
    "a+".argument = "d:u::rwx,d:g::r-x,d:o::---";
  }));
  systemd.services.tgstation-server = lib.mkIf with-tgs {
    serviceConfig.ReadWritePaths = game-files;
  };

  # "-": skipped if missing, instead of failing Caddy's start (and every site). There is
  # no data dir before the game's first run, Caddy then needs a restart to mount it.
  systemd.services.caddy.serviceConfig = lib.mkIf with-tgs {
    BindReadOnlyPaths = ["-${game-data}:${mounted}"];
    SupplementaryGroups = [group];
  };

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
