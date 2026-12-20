# Public files at cdn.domain
{
  config,
  lib,
  pkgs,
  utils,
  globals,
  ...
}: let
  inherit (globals.cdn) domain;
  inherit (config.psychonaut.tgs) main;
  tgs = config.services.tgstation-server;
  # Serves the static files without TGS too. `or`: its module may not be imported.
  with-tgs = config.services.tgstation-server.enable or false;
  static = "/var/lib/cdn";
  # What Caddy serves it from. TGS writes in instances/, and nosymfollow keeps Caddy from following
  # a link there to what only Caddy's user and groups may read (its logs, the wiki's deleted files).
  served = "/run/cdn";
  # One directory per TGS instance, instances/<name>, served at /instances/<name>/. Written by
  # the game and TGS's event scripts, which create it, read by Caddy's group.
  instances-dir = "${static}/instances";
  group = "cdn";
  # The main instance's data dir. Inside TGS's home, which is 0700, so it is bind-mounted read-only
  # outside it. The mount keeps data/'s own permissions, which only Caddy's group passes.
  game-data = "${globals.tgs.instances-path}/${main.name}/Configuration/GameStaticFiles/data";
  mounted = "/run/cdn-game-data";
  # The game writes 0600 (umask 0077). The group only passes data/ and reads the served dirs.
  # Not systemd.tmpfiles, which would make data/'s missing parents as root.
  base-dir-rule = ''
    a+ ${game-data} - - - - g:${group}:--x
  '';
  # Made here, so they have the ACL before the game writes. 0750, not 0700, because with an ACL the
  # group bits are its mask and d chmods on every run, so 0700 would cut cdn's entry to nothing.
  sub-dir-rule = dir: ''
    d ${game-data}/${dir} 0750 ${tgs.username} ${tgs.groupname} -
    A+ ${game-data}/${dir} - - - - g:${group}:r-X,d:g:${group}:r-X
  '';
  game-data-rules = pkgs.writeText "cdn-game-data.conf" (
    base-dir-rule + lib.concatMapStrings sub-dir-rule ["picture_logs" "character_logs" "player_saves"]
  );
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
  # data/ appears when TGS sets the instance up, after Caddy has started. A mount made on the host
  # then still shows up in Caddy's mount namespace, so no restart.
  systemd.paths.cdn-game-data = lib.mkIf with-tgs {
    description = "Wait for the main instance's game data";
    wantedBy = ["multi-user.target"];
    pathConfig.PathExists = game-data;
  };
  systemd.services.cdn-game-data = lib.mkIf with-tgs {
    description = "Permissions on the main instance's game data";
    wants = ["${utils.escapeSystemdPath mounted}.mount"];
    serviceConfig = {
      Type = "oneshot";
      # Stays active, or PathExists would start it again
      RemainAfterExit = true;
      ExecStart = "${config.systemd.package}/bin/systemd-tmpfiles --create ${game-data-rules}";
    };
  };
  systemd.mounts =
    lib.optionals with-tgs [
      {
        description = "The main instance's game data for Caddy";
        what = game-data;
        where = mounted;
        type = "none";
        options = "bind,ro,nosymfollow";
        after = ["cdn-game-data.service"];
      }
    ]
    ++ [
      {
        description = "The CDN's files for Caddy";
        what = static;
        where = served;
        type = "none";
        options = "bind,ro,nosymfollow";
        unitConfig.RequiresMountsFor = static;
      }
    ];
  systemd.services.caddy.wants = ["${utils.escapeSystemdPath served}.mount"];
  systemd.services.caddy.after = ["${utils.escapeSystemdPath served}.mount"];
  systemd.services.caddy.serviceConfig.SupplementaryGroups = lib.mkIf with-tgs [group];

  psychonaut.http.sites.${domain} = {
    # BYOND fetches the resources over http
    https-only = false;
    extra-config = ''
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
        # The game and TGS write here, so an .html or .svg runs no script on this host
        Content-Security-Policy sandbox

        Access-Control-Allow-Origin *
        Access-Control-Allow-Methods "GET, POST, OPTIONS"
        Access-Control-Allow-Headers *
        Access-Control-Max-Age 86400
      }

      redir /favicon.ico https://${globals.website.domain}/favicon.ico permanent

      redir /pictures /pictures/ permanent
      handle_path /pictures/* {
        root * ${mounted}/picture_logs
        file_server {
          browse ${./browse.html}
        }
      }

      redir /character-logs /character-logs/ permanent
      handle_path /character-logs/* {
        root * ${mounted}/character_logs
        file_server {
          browse ${./browse.html}
        }
      }

      # /<ckey>/<name>.png, from <first letter>/<ckey>/character_images/ in the saves. Only what
      # the game allows in a name, and no #, because rewrite decodes it a second time.
      handle_path /characters/* {
        @image path_regexp image `^/(?P<player>(?P<first>\w)\w+)/(?P<name>[A-Za-z0-9 '.~@$&+-]+)\.png$`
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
          root * ${served}/instances/${main.name}
          file_server
        }
      ''}

      handle {
        root * ${served}
        file_server
      }
    '';
  };
}
