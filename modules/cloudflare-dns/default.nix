# Keeps the host's DNS records (psychonaut.dns.records, options.nix) in Cloudflare, on boot and on
# every deploy that changes them, with a token limited to the zone's DNS (cloudflare-api-token.age).
# Records it made are marked with a comment naming the host, so a record removed from the repo is
# deleted, and another host's records are left alone.
# `sudo cloudflare-dns --dry-run` shows what it would change.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  cfg = config.psychonaut.dns;
  inherit (globals.cloudflare) zone;

  settings = pkgs.writeText "cloudflare-dns.json" (builtins.toJSON {
    zone = zone.id;
    comment = "[psychonaut-infra-auto](${config.networking.hostName})";
    inherit (cfg) records;
  });
  # -u, or the journal gets its lines only at the exit, after the error that ended it
  run = token: "${pkgs.python3}/bin/python3 -I -u ${./cloudflare-dns.py} ${settings} ${token}";
in {
  imports = [./options.nix];

  assertions =
    [
      {
        assertion = zone.id != "";
        message = "globals.cloudflare.zone.id is empty, set it to the zone ID on ${zone.name}'s overview page in Cloudflare";
      }
    ]
    ++ map (name: {
      assertion = name == zone.name || lib.hasSuffix ".${zone.name}" name;
      message = "psychonaut.dns.records has ${name}, which is not in the zone ${zone.name}";
    }) (lib.attrNames cfg.records)
    # Cloudflare's free certificate covers the zone and one level below it, so a proxied name
    # deeper down would answer HTTPS with a certificate error
    ++ lib.mapAttrsToList (name: record: {
      assertion = !record.proxied || name == zone.name || !lib.hasInfix "." (lib.removeSuffix ".${zone.name}" name);
      message = "psychonaut.dns.records has ${name} proxied, more than one level below ${zone.name}, which Cloudflare's free certificate doesn't cover";
    })
    cfg.records;

  age.secrets.cloudflare-api-token.file = globals.secrets.cloudflare-api-token;

  systemd.services.cloudflare-dns = {
    description = "This host's DNS records in Cloudflare";
    wantedBy = ["multi-user.target"];
    wants = ["network-online.target"];
    after = ["network-online.target"];
    restartTriggers = [globals.secrets.cloudflare-api-token];
    # After 5 failed tries in 10 minutes it stays failed, which alerts
    startLimitBurst = 5;
    startLimitIntervalSec = 600;
    serviceConfig =
      {
        Type = "oneshot";
        # Keeps it active, so a deploy that changes the records restarts it, which applies them
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = 30;
        DynamicUser = true;
        LoadCredential = ["token:${config.age.secrets.cloudflare-api-token.path}"];
        ExecStart = run "%d/token";
      }
      // import ../../lib/hardening.nix {
        IPAddressDeny = globals.private-ranges;
      };
  };

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "cloudflare-dns" ''
      exec ${run config.age.secrets.cloudflare-api-token.path} "$@"
    '')
  ];
}
