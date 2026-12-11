# Public files at cdn.domain
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.cdn) domain;
  inherit (config.psychonaut.tgs) main;
  tgs = config.services.tgstation-server;
  # Serves the static files without TGS too. `or`: its module may not be imported.
  with-tgs = config.services.tgstation-server.enable or false;
  static = "/var/lib/cdn";
  # One directory per TGS instance, instances/<name>, served at /instances/<name>/. Written by
  # the game and TGS's event scripts, which create it, read by Caddy's group.
  instances-dir = "${static}/instances";
  group = "cdn";
  # The main instance's data dir. Inside TGS's home, which is 0700, so Caddy gets it bind-mounted
  # read-only into its own mount namespace.
  game-data = "${globals.tgs.instances-path}/${main.name}/Configuration/GameStaticFiles/data";
  mounted = "/run/caddy/game-data";
in {
  imports = [../../caddy.nix ../../backup/options.nix ../../tgs/options.nix];

  users.groups.${group} = lib.mkIf with-tgs {gid = globals.ids.cdn;};

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = static;
      mode = "0755";
    }
  ];
  psychonaut.backup = {
    # The files copied by hand
    include = ["${globals.persist.system}${static}"];
    # Built again on every deploy of the game.
    exclude = ["${globals.persist.system}${instances-dir}"];
  };
  # Also fixes the owner on every boot. Subdirectories inherit setgid and the default ACL,
  # so everything inside is group-readable despite umask 0077.
  systemd.tmpfiles.settings."10-cdn".${instances-dir} = lib.mkIf with-tgs {
    d = {
      user = tgs.username;
      inherit group;
      mode = "2750";
    };
    "a+".argument = "d:u::rwx,d:g::r-x,d:o::---";
  };
  systemd.services.tgstation-server = lib.mkIf with-tgs {
    serviceConfig.ReadWritePaths = [instances-dir];
    # For the event scripts that write there
    environment.CDN_INSTANCES_DIR = instances-dir;
  };
  # The game writes its data 0600 (TGS's umask 0077). The group reads what is served from it, with
  # default ACLs for what the game makes later, and only passes through data/. The game makes these
  # on its first run, they get the ACL on the next deploy or boot.
  systemd.tmpfiles.settings."10-cdn-game-data" = lib.mkIf with-tgs (
    {${game-data}."a+".argument = "g:${group}:--x";}
    // lib.genAttrs (map (dir: "${game-data}/${dir}") ["picture_logs" "character_logs" "player_saves"]) (_: {
      "A+".argument = "g:${group}:r-X,d:g:${group}:r-X";
    })
  );

  # "-": skipped if missing, instead of failing Caddy's start (and every site). There is
  # no data dir before the game's first run, Caddy then needs a restart to mount it.
  systemd.services.caddy.serviceConfig = lib.mkIf with-tgs {
    BindReadOnlyPaths = ["-${game-data}:${mounted}"];
    SupplementaryGroups = [group];
  };

  services.caddy.virtualHosts."http://${domain}" = {
    # BYOND fetches the resources over http
    httpsOnly = false;
    extraConfig = ''
      encode gzip zstd

      # The resources change with every deploy. Cloudflare asks again each time and gets a
      # 304 while they are unchanged.
      @rsc path */tgstation.zip
      header @rsc Cache-Control no-cache
      # A day for the rest, but not for errors, which Cloudflare would keep as long
      @other not path */tgstation.zip
      header @other {
        Cache-Control "public, max-age=86400, proxy-revalidate"
        match status 2xx 304
      }

      header {
        X-Content-Type-Options nosniff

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

      # /<ckey>/<name>.png from <first letter>/<ckey>/character_images/ in the saves. The regexp
      # sees the decoded path and rewrite decodes its result again, so a name holding %2F (sent
      # as %252F) became a slash, and ? or # cut off the .png: ..%252Fpreferences.json%3F.png
      # served the saves, any player's. Hence no %, ? or # in a name.
      handle_path /characters* {
        @image path_regexp image ^/(?P<player>(?P<first>\w)\w+)/(?P<name>[^/%?#]+)\.png$
        handle @image {
          rewrite * /{re.image.first}/{re.image.player}/character_images/{re.image.name}.png
          root * ${mounted}/player_saves
          file_server
        }
        respond 400
      }

      ${lib.optionalString with-tgs ''
        # The main instance's files, where the website looks for the achievement icons (tg/achievements/)
        handle_path /tg/* {
          root * ${instances-dir}/${main.name}
          file_server
        }
      ''}

      handle {
        root * ${static}
        file_server
      }
    '';
  };
}
