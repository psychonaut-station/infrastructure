# Public round logs at /logs/ on the website's host, of the one TGS instance that lists
# ./WorldReboot-game-logs.sh in its event scripts. After each round it runs log-parser.py, which
# writes a filtered copy of the game's logs (a few files, no IPs, secret or admin-private lines)
# gzipped to `dir`. Caddy sends the files as they are.
{
  config,
  lib,
  pkgs,
  utils,
  globals,
  ...
}: let
  dir = "/var/lib/game-logs";
  # What Caddy serves it from. TGS writes the logs, and nosymfollow keeps Caddy from following a
  # link there to what only Caddy's user and groups may read.
  served = "/run/game-logs";
  group = "game-logs";
  tgs = config.services.tgstation-server;
  script = ./WorldReboot-game-logs.sh;
  # The script finds it on TGS's PATH.
  parse-game-logs = pkgs.writeShellScriptBin "parse-game-logs" ''
    exec ${lib.getExe pkgs.python3} ${./log-parser.py} "$1" ${dir}
  '';
in {
  imports = [../../caddy.nix ../../tgs ../../backup/options.nix];

  # One directory, one /logs/: two instances' rounds would mix
  assertions = [
    {
      assertion = builtins.length (builtins.filter (instance: builtins.elem script instance.event-scripts) config.psychonaut.tgs.instances) <= 1;
      message = "Only one TGS instance can run ${baseNameOf script}";
    }
  ];

  users.groups.${group}.gid = globals.ids.game-logs;

  systemd.services.tgstation-server.path = [parse-game-logs];
  systemd.services.tgstation-server.serviceConfig.ReadWritePaths = [dir];

  # setgid: what TGS writes inside gets the group, which Caddy reads with
  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = dir;
      user = tgs.username;
      inherit group;
      mode = "2750";
    }
  ];
  psychonaut.backup.include = ["${globals.persist.system}${dir}"];
  # Fixes the owner on every boot, impermanence sets it only on creation. The default ACL makes new
  # files group-readable over TGS's umask 0077.
  systemd.tmpfiles.settings."10-game-logs".${dir} = {
    d = {
      user = tgs.username;
      inherit group;
      mode = "2750";
    };
    "a+".argument = "d:u::rwx,d:g::r-x,d:o::---";
  };

  # From the unit, like the wiki's group. extraGroups would only reload Caddy
  systemd.services.caddy.serviceConfig.SupplementaryGroups = [group];

  systemd.mounts = [
    {
      description = "The round logs for Caddy";
      what = dir;
      where = served;
      type = "none";
      options = "bind,ro,nosymfollow";
      unitConfig.RequiresMountsFor = dir;
    }
  ];
  systemd.services.caddy.wants = ["${utils.escapeSystemdPath served}.mount"];
  systemd.services.caddy.after = ["${utils.escapeSystemdPath served}.mount"];

  psychonaut.http.sites.${globals.website.domain}.extra-config = ''
    redir /logs /logs/ 308

    handle_path /logs/* {
      root * ${served}

      @log path *.log.gz
      @html path *.html.gz
      @json path *.json.gz
      @gz path *.gz

      header @log Content-Type "text/plain; charset=utf-8"
      header @html Content-Type "text/html; charset=utf-8"
      header @json Content-Type "application/json; charset=utf-8"
      header @gz Content-Encoding gzip

      header {
        # round_end_data.html holds text players wrote: no scripts, no access to the site
        Content-Security-Policy sandbox
        X-Content-Type-Options nosniff
      }

      file_server {
        browse ${../cdn/browse.html}
      }
    }
  '';
}
