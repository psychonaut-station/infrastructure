# The wiki: nixpkgs' MediaWiki module, PHP-FPM behind Caddy, its database in our MariaDB over the
# unix socket (unix_socket auth, no password).
{
  config,
  options,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (globals.wiki) domain;
  inherit (config.services) caddy;
  cfg = config.services.mediawiki;
  cacheDir = "/var/cache/mediawiki";
in {
  imports = [../caddy.nix ../mariadb.nix ../backup/options.nix];

  # Owns persisted and backed-up files
  users.users.mediawiki.uid = globals.ids.mediawiki;
  users.groups.mediawiki.gid = globals.ids.mediawiki;

  assertions = [
    {
      assertion = lib.versions.majorMinor cfg.package.version == "1.46";
      message = "MediaWiki is ${cfg.package.version}, the wiki's extensions are pinned to REL1_46";
    }
  ];

  age.secrets.mediawiki-admin-password = {
    file = globals.secrets.mediawiki-admin-password;
    owner = "mediawiki";
  };

  services.mediawiki = {
    enable = true;
    package = pkgs.mediawiki.overrideAttrs (old: {
      postInstall = ''
        ${old.postInstall or ""}
        # Named here, the store paths carry a hash prefix
        install -m 0644 ${./logo.png} $out/share/mediawiki/resources/assets/logo.png
        install -m 0644 ${./logo-icon.ico} $out/share/mediawiki/resources/assets/logo-icon.ico
      '';
    });
    inherit (globals.wiki) name;
    url = "https://${domain}";
    # Caddy, below
    webserver = "none";
    # createLocally (the default for mysql) adds the database and its unix_socket user
    database.type = "mysql";
    # The "admin" account's password, used only to install into an empty database
    passwordFile = config.age.secrets.mediawiki-admin-password.path;
    # Setting it drops the module's default, keep that as defaults a host can override
    poolConfig =
      lib.mapAttrs (_: lib.mkDefault) options.services.mediawiki.poolConfig.default
      // {
        # Only Caddy talks to PHP
        "listen.owner" = caddy.user;
        "listen.group" = caddy.group;
        "listen.mode" = "0600";
      };
    # Bundled with MediaWiki (null) or pinned here
    extensions = {
      AbuseFilter = null;
      CategoryTree = null;
      Cite = null;
      CodeEditor = null;
      ConfirmEdit = null;
      Gadgets = null;
      ImageMap = null;
      InputBox = null;
      Math = null;
      MultimediaViewer = null;
      PageImages = null;
      ParserFunctions = null;
      Poem = null;
      Scribunto = null;
      SecureLinkFixer = null;
      SpamBlacklist = null;
      SyntaxHighlight_GeSHi = null;
      TemplateData = null;
      TitleBlacklist = null;
      VisualEditor = null;
      WikiEditor = null;
      ShowRealUsernames = pkgs.fetchgit {
        url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/ShowRealUsernames";
        rev = "c0508b82554120835d20d5b5a411863fd77ad168"; # REL1_46
        hash = "sha256-BCtD7zF9AJ4MaX0ETLbuNNwVkH8cqBYsMrVBvND9Ze0=";
      };
      SimpleBatchUpload = pkgs.fetchFromGitHub {
        owner = "ProfessionalWiki";
        repo = "SimpleBatchUpload";
        rev = "a4d7e419a08688fa27922144903505d3598988af"; # 4.0.1
        hash = "sha256-ktU2zj34fMicVDJPORtOb0632s708BBAJdMxed6NjZE=";
      };
      Tabs = pkgs.fetchgit {
        url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/Tabs";
        rev = "a5bdf6e55cdeaef4bee86ef126db631c4b0e7f99"; # REL1_46
        hash = "sha256-J8+81fMYq5IPyx5C7esRWpI4wupmb0sf9BASle0cXVo=";
      };
    };
    extraConfig = ''
      require "${./settings.php}";

      $wgLogos = [
        '1x' => "$wgResourceBasePath/resources/assets/logo.png",
        'icon' => "$wgResourceBasePath/resources/assets/logo-icon.ico",
      ];
      $wgFavicon = "$wgResourceBasePath/resources/assets/logo-icon.ico";

      # The defaults are /usr/bin paths, or binaries bundled for other distributions
      $wgImageMagickConvertCommand = "${pkgs.imagemagick}/bin/magick";
      $wgDiff3 = "${pkgs.diffutils}/bin/diff3";
      $wgScribuntoDefaultEngine = "luastandalone";
      $wgScribuntoEngineConf["luastandalone"]["luaPath"] = "${pkgs.lua5_1}/bin/lua";
      $wgPygmentizePath = "${pkgs.python3Packages.pygments}/bin/pygmentize";

      # Caddy connects from localhost; the visitor is the last address cloudflared
      # passes in X-Forwarded-For
      $wgCdnServersNoPurge = [ "127.0.0.1" ];

      # Not in APCu, which every restart wipes. A deploy would log everyone out and
      # re-render every page next to the game.
      $wgSessionCacheType = CACHE_DB;
      $wgParserCacheType = CACHE_DB;
      $wgEnableSidebarCache = true;
    '';
  };

  # PHP-FPM's master starts as root, hands Caddy the socket and runs the workers as mediawiki.
  # What PHP runs (ImageMagick, Lua, pygmentize) is in the same sandbox.
  systemd.services.phpfpm-mediawiki.serviceConfig = import ../../lib/hardening.nix {
    # On the host, to become mediawiki, chown the socket to Caddy and signal the workers
    PrivateUsers = false;
    # mkForce, because the module's own sandbox sets these three too and its lists would merge with ours
    # (its CAP_SETPCAP, its @system-service allowing @resources again)
    CapabilityBoundingSet = lib.mkForce "CAP_SETUID CAP_SETGID CAP_CHOWN CAP_KILL";
    # The base's, plus the calls for the above (chown, setgroups and setuid were logged)
    SystemCallFilter = lib.mkForce ["@system-service" "~@privileged @resources" "@chown @setuid"];
    # PCRE's JIT
    MemoryDenyWriteExecute = false;
    # The module's are full and AF_NETLINK, for postfix's sendmail; the wiki sends no mail
    ProtectSystem = lib.mkForce "strict";
    RestrictAddressFamilies = lib.mkForce ["AF_UNIX" "AF_INET" "AF_INET6"];
    # "-" so a missing one (hidden by a new bind mount until tmpfiles runs) breaks only the uploads,
    # not the whole wiki
    ReadWritePaths = ["-${cfg.uploadsDir}" "-${cacheDir}"];
    # Caddy serves the uploads and thumbnails through the group. MediaWiki chmods its files 0644,
    # this is for the directories it makes (0700 under the base's).
    UMask = lib.mkForce "0027";
    # SpamBlacklist fetches its lists from meta.wikimedia.org, MariaDB is a unix socket
    IPAddressDeny = globals.private-ranges;
    # Over it the kernel kills a PHP worker, not the game. A host can lower it.
    MemoryMax = lib.mkDefault "2G";
  };

  # update.php and the installer, as mediawiki. secret.key is written once, and the base's
  # UMask 0077 keeps it from Caddy, which reads this directory for the uploads. Reset to 0600 on
  # every boot and deploy.
  systemd.services.mediawiki-init.serviceConfig = import ../../lib/hardening.nix {
    # PCRE's JIT
    MemoryDenyWriteExecute = false;
    ReadWritePaths = ["-/var/lib/mediawiki" "-${cacheDir}"];
    IPAddressDeny = globals.private-ranges;
  };
  systemd.tmpfiles.rules = ["z /var/lib/mediawiki/secret.key 0600 mediawiki mediawiki -"];

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = "/var/lib/mediawiki";
      user = "mediawiki";
      group = "mediawiki";
      mode = "0750";
    }
  ];
  psychonaut.backup.include = ["${globals.persist.system}/var/lib/mediawiki"];
  # Thumbnails are made again on demand, temp holds unfinished uploads, lockdir holds empty lock files
  psychonaut.backup.exclude = map (dir: "${globals.persist.system}${cfg.uploadsDir}/${dir}") ["thumb" "temp" "lockdir"];

  # Caddy serves the uploads (0750 mediawiki:mediawiki). In the unit, so a deploy restarts Caddy
  # with it; extraGroups would only reload it, keeping the old groups.
  systemd.services.caddy.serviceConfig.SupplementaryGroups = ["mediawiki"];

  psychonaut.http.sites.${domain} = {
    extra-config = let
      # Entry points run by PHP and files served as they are. Everything else is a page title.
      php-files = ''^/(index|load|api|thumb|opensearch_desc|rest|img_auth)\.php'';
      static-files = ''^/(resources/(assets|lib|src)/|(skins|extensions)/.+\.(css|js|gif|jpg|jpeg|png|svg|wasm|ttf|woff|woff2)$)'';
    in ''
      root ${cfg.finalPackage}/share/mediawiki

      @php path_regexp ${php-files}
      @static path_regexp ${static-files}
      @page {
        not path /images/*
        not path_regexp ${php-files}
        not path_regexp ${static-files}
      }
      # MediaWiki keeps these private: deleted files, unfinished uploads, its locks
      @private-uploads path /images/deleted/* /images/temp/* /images/lockdir/*

      # MediaWiki reads the title from the original URI
      rewrite @page /index.php

      handle @private-uploads {
        respond 404
      }
      handle_path /images/* {
        root ${cfg.uploadsDir}
        header X-Content-Type-Options nosniff
        file_server
      }
      handle @php {
        php_fastcgi unix/${config.services.phpfpm.pools.mediawiki.socket}
      }
      handle @static {
        header Cache-Control "public"
        file_server
      }
      # the rest of the source
      handle {
        respond 404
      }
    '';
    # The CSRF token MediaWiki puts in its rollback and patrol links
    log-filters."request>uri query" = "delete token";
  };

  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "MediaWiki";
      # By the title PHP-FPM sets, its comm is Nix's wrapper (.php-fpm-wrappe)
      cmdline = ["^php-fpm: (master process .*phpfpm-mediawiki|pool mediawiki)"];
    }
    {
      name = "MediaWiki";
      # Maintenance scripts: mediawiki-init, the mediawiki-* wrappers
      cmdline = ["/maintenance/run\\.php"];
    }
  ];
}
