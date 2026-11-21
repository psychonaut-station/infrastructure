# Public round logs at /logs/ on the website's host, the main TGS instance's only.
# After each round TGS runs log-parser.py, which writes a filtered copy of the game's logs (a few files, no IPs,
# secret or admin-private lines) gzipped to `dir`. Caddy sends the files as they are.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  dir = "/var/lib/game-logs";
  group = "game-logs";
  tgs = config.services.tgstation-server;

  event-script = pkgs.writeShellScript "WorldReboot-game-logs.sh" ''
    # TGS runs it for every instance
    [ "$(basename "$TGS_INSTANCE_ROOT")" = ${lib.escapeShellArg globals.tgs.main.name} ] || exit 0
    exec ${lib.getExe pkgs.python3} ${./log-parser.py} \
      "$TGS_INSTANCE_ROOT/Configuration/GameStaticFiles/data/logs" ${dir}
  '';
in {
  imports = [../../caddy.nix ../../tgs];

  users.groups.${group} = {};

  # TGS runs every script whose name starts with the event's (WorldReboot)
  environment.etc."tgstation-server.d/EventScripts/WorldReboot-game-logs.sh" = {
    source = event-script;
    group = tgs.groupname;
    mode = "0750";
  };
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
  # Fixes the owner on every boot, impermanence sets it only on creation. The default
  # ACL makes new files group-readable over TGS's umask 0077.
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
  services.caddy.virtualHosts."http://${globals.website.domain}".extraConfig = ''
    redir /logs /logs/ 308

    handle_path /logs/* {
      root * ${dir}

      @log path *.log.gz
      @html path *.html.gz
      @json path *.json.gz
      @gz path *.gz

      header @log Content-Type "text/plain; charset=utf-8"
      header @html Content-Type "text/html; charset=utf-8"
      header @json Content-Type "application/json; charset=utf-8"
      header @gz {
        # Browsers unpack it
        Content-Encoding gzip
        # round_end_data.html holds text players wrote: no scripts, no access to the site
        Content-Security-Policy sandbox
        X-Content-Type-Options nosniff
      }

      file_server browse
    }
  '';
}
