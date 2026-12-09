# The website (github.com/psychonaut-station/website, Next.js on Bun): its flake's package and NixOS
# module (services.psychonaut-website), with our sandbox on top.
# Deployed with `just update psychonaut-website` and a deploy.
{
  inputs,
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (globals.website) domain port;
  cfg = config.services.psychonaut-website;
  # Written by preStart into the unit's RuntimeDirectory
  api-env = "/run/psychonaut-website/api.env";
in {
  imports = [inputs.psychonaut-website.nixosModules.default ../caddy.nix ../tgs/options.nix];

  age.secrets.website-env.file = globals.secrets.website-env;
  age.secrets.api-key.file = globals.secrets.api-key;

  services.psychonaut-website = {
    enable = true;
    hostname = "127.0.0.1"; # Caddy only
    inherit port;
    productionUrl = "https://${domain}";
    cdnUrl = "https://${globals.cdn.domain}";
    apiUrl = "http://127.0.0.1:${toString globals.api.port}";
    credentialsFile = config.age.secrets.website-env.path;
  };

  systemd.services.psychonaut-website = {
    # API_KEY is the API's own key, not a copy in website-env. As the service's user, which can't
    # read agenix's files, so from a LoadCredential copy.
    preStart = ''
      install -m 0600 ${pkgs.writeText "website-api.env" "API_KEY=@API_KEY@\n"} ${api-env}
      ${pkgs.replace-secret}/bin/replace-secret @API_KEY@ "$CREDENTIALS_DIRECTORY/api-key" ${api-env}
    '';
    # A new key leaves the unit unchanged (same /run/agenix paths)
    restartTriggers = with config.age.secrets; [website-env.file api-key.file];
    serviceConfig =
      import ../../lib/hardening.nix {
        # Bun's JIT
        MemoryDenyWriteExecute = false;
        # Next.js calls getifaddrs on startup
        RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK"];
        # Leak guard
        MemoryMax = "2G";
        # Discord over the internet, the API over localhost
        IPAddressDeny = globals.private-ranges;
      }
      // {
        RuntimeDirectory = "psychonaut-website";
        LoadCredential = "api-key:${config.age.secrets.api-key.path}";
        # After the module's credentialsFile, so its API_KEY wins.
        # Missing while preStart runs, hence `-`.
        EnvironmentFile = lib.mkAfter ["-${api-env}"];
      };
  };

  services.caddy.virtualHosts = let
    inherit (config.psychonaut.tgs) instances main;
    connect = lib.optionalAttrs (instances != []) {
      connect = ["byond://play.${domain}:${toString main.port}" 302];
    };
    redirs = lib.concatMapAttrsStringSep "\n" (name: value: "redir /${name} ${builtins.head value} ${toString (builtins.elemAt value 1)}") (globals.website.redirs // connect);
  in
    {
      "http://${domain}".extraConfig = ''
        ${redirs}
        reverse_proxy ${cfg.hostname}:${toString cfg.port} {
          # Deploys restart it, hold requests until it is back
          lb_try_duration 30s
        }
      '';
    }
    # Only at the zone's apex, since below a subdomain (testing.ss13.tr) www would be two levels down,
    # where Cloudflare's free certificate doesn't reach
    // lib.optionalAttrs (domain == globals.cloudflare.zone.name) {
      "http://www.${domain}".extraConfig = ''
        redir https://${domain}{uri} permanent
      '';
    };

  # Before the TGS build group, which matches every bun by name.
  services.prometheus.exporters.process.settings.process_names = lib.mkBefore [
    {
      name = "website";
      cmdline = ["bun server\\.js"];
    }
  ];
}
