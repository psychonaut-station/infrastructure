# The keys Caddy checks Cloudflare Access's tokens with, for the sites that set
# psychonaut.http.sites.<domain>.cloudflare-access.audience (caddy.nix). Caddy's unit reaches
# localhost only, so it can't fetch them from Cloudflare itself. A unit of its own downloads them
# periodically, and Caddy serves the copy to itself on localhost, where its jwtauth reads them.
# Without a copy every request is refused.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (globals.caddy) access-certs-port;
  cfg = config.psychonaut.cloudflare-access;

  name = "cloudflare-access-certs";
  dir = "/var/cache/${name}";
  enabled = lib.any (site: site.cloudflare-access.audience != null) (lib.attrValues config.psychonaut.http.sites);

  fetch = pkgs.writeShellApplication {
    name = "fetch-${name}";
    runtimeInputs = [pkgs.curl pkgs.jq];
    text = ''
      tmp=$(mktemp ${dir}/.certs.XXXXXX)
      trap 'rm -f "$tmp"' EXIT
      curl -fsS --proto =https --max-time 30 --retry 3 -o "$tmp" ${lib.escapeShellArg cfg.certs-url}
      # broken answer keeps the last keys
      jq -e '.keys | length > 0' "$tmp" >/dev/null
      chmod 0644 "$tmp"
      mv "$tmp" ${dir}/certs.json
    '';
  };
in {
  options.psychonaut.cloudflare-access.certs-url = lib.mkOption {
    type = lib.types.str;
    default = "https://${globals.cloudflare.access.team}.cloudflareaccess.com/cdn-cgi/access/certs";
    description = "Where the team's signing keys are, as a JWKS.";
  };

  config = lib.mkIf enabled {
    services.caddy.globalConfig = ''
      # before every other handler
      order jwtauth first
    '';
    # Not a virtualHost, or cloudflared would route it.
    services.caddy.extraConfig = ''
      http://:${toString access-certs-port} {
        bind fd/4
        handle /certs {
          root * ${dir}
          rewrite * /certs.json
          file_server
        }
        respond 404
      }
    '';
    # fd/4, after the site port (caddy.nix)
    systemd.sockets.caddy.listenStreams = lib.mkAfter ["127.0.0.1:${toString access-certs-port}"];

    systemd.services.${name} = {
      description = "Download Cloudflare Access's signing keys for Caddy";
      wantedBy = ["multi-user.target"];
      wants = ["network-online.target"];
      after = ["network-online.target"];
      startLimitIntervalSec = 600;
      startLimitBurst = 5;
      serviceConfig = import ../lib/hardening.nix {
        Type = "oneshot";
        # Not Caddy's user, which reaches its admin socket and the sites' sockets. Not a
        # DynamicUser either, whose directories are under /run/private and /var/cache/private,
        # which Caddy can't enter.
        User = name;
        Group = name;
        CacheDirectory = name;
        CacheDirectoryMode = "0755";
        ExecStart = lib.getExe fetch;
        IPAddressDeny = globals.private-ranges;
        Restart = "on-failure";
        RestartSec = "30s";
      };
    };

    users.users.${name} = {
      isSystemUser = true;
      group = name;
    };
    users.groups.${name} = {};

    systemd.timers.${name} = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnUnitActiveSec = globals.timers.cloudflare-access-certs;
        OnBootSec = globals.timers.cloudflare-access-certs;
      };
    };
  };
}
