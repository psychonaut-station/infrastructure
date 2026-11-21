# The wiki: nixpkgs' MediaWiki module, PHP-FPM behind Caddy, its database in our MariaDB
# over the unix socket (unix_socket auth, no password).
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
in {
  imports = [../../caddy.nix];

  age.secrets.mediawiki-admin-password = {
    file = ../../../secrets/mediawiki-admin-password.age;
    owner = "mediawiki";
  };

  services.mediawiki = {
    enable = true;
    package = pkgs.mediawiki.overrideAttrs (old: rec {
      # Pinned here, not by nixpkgs, a flake.lock update can't move it to another branch,
      # and the pinned extensions follow its REL branch. Bump them together.
      version = "1.45.7";
      src = pkgs.fetchurl {
        url = "https://releases.wikimedia.org/mediawiki/${lib.versions.majorMinor version}/mediawiki-${version}.tar.gz";
        hash = "sha256-YiRCbF50nrpBKOcM+MnC0lRhO08OJcC7Yws6MaA+bZM=";
      };
      # Production's logos at the paths its LocalSettings.php uses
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
        rev = "490ee11f0656c96a530a1f9a8a6d1d5eb9ccaa04"; # REL1_45
        hash = "sha256-mXsAJ5LW0z9Cf1NsETw+raXAD7/XOkrNNsw2FPz1XQE=";
      };
      SimpleBatchUpload = pkgs.fetchFromGitHub {
        owner = "ProfessionalWiki";
        repo = "SimpleBatchUpload";
        rev = "a4d7e419a08688fa27922144903505d3598988af"; # 4.0.1
        hash = "sha256-ktU2zj34fMicVDJPORtOb0632s708BBAJdMxed6NjZE=";
      };
      Tabs = pkgs.fetchgit {
        url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/Tabs";
        rev = "de3b5488e191b8a6b84abcffe9f65193acaf6d3a"; # REL1_45
        hash = "sha256-zewXfjjGyMQyWH0661n3zrFASP5kJuHpswpF/cArsi8=";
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

      # Whole pages for logged-out visitors, served without rendering. Not persisted,
      # refills after a reboot. The default is under the uploads, which Caddy serves.
      $wgUseFileCache = true;
      $wgFileCacheDirectory = "$wgCacheDirectory/html";
    '';
  };

  # Over it the kernel kills a PHP worker, not the game. It also covers
  # what PHP runs (ImageMagick, Lua, pygmentize). A host can lower it.
  systemd.services.phpfpm-mediawiki.serviceConfig.MemoryMax = lib.mkDefault "2G";

  # secret.key is written once. Keep it from Caddy, which reads this directory for the
  # uploads. Written 0600, and reset on every boot and deploy.
  systemd.services.mediawiki-init.serviceConfig.UMask = "0077";
  systemd.tmpfiles.rules = ["z /var/lib/mediawiki/secret.key 0600 mediawiki mediawiki -"];

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = "/var/lib/mediawiki";
      user = "mediawiki";
      group = "mediawiki";
      mode = "0750";
    }
  ];
  # Thumbnails are made again on demand, temp holds unfinished uploads
  services.restic.backups.local.exclude = map (dir: "${globals.persist.system}${cfg.uploadsDir}/${dir}") ["thumb" "temp"];

  # Caddy serves the uploads (0750 mediawiki:mediawiki). In the unit, so a deploy restarts
  # Caddy with it; extraGroups would only reload it, keeping the old groups.
  systemd.services.caddy.serviceConfig.SupplementaryGroups = ["mediawiki"];

  services.caddy.virtualHosts."http://${domain}".extraConfig = let
    # Entry points run by PHP and files served as they are. Everything else is a page title.
    php-files = ''^/(index|load|api|thumb|opensearch_desc|rest|img_auth)\.php'';
    static-files = ''^/(resources/(assets|lib|src)/|(skins|extensions)/.+\.(css|js|gif|jpg|jpeg|png|svg|wasm|ttf|woff|woff2)$)'';
  in ''
    encode gzip zstd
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

  # Program group for the process exporter (modules/monitoring), unused without it
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "MediaWiki";
      # By the title PHP-FPM sets, its comm is Nix's wrapper (.php-fpm-wrappe)
      cmdline = ["^php-fpm: (master process .*phpfpm-mediawiki|pool mediawiki)"];
    }
  ];
}
