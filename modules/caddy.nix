# Reverse proxy for the web services. Behind cloudflared (cloudflared.nix). Cloudflare
# terminates TLS, so Caddy serves plain HTTP on localhost only and holds no certificates.
# Service modules add their own virtualHosts as "http://<host>", with the host from
# globals.nix. cloudflared.nix routes exactly these hosts to Caddy.
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.caddy) port metrics-port;
  inherit (config.services.caddy) logDir;
in {
  # One access log per site, named after the host without the http:// prefix
  options.services.caddy.virtualHosts = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule ({config, ...}: {
      logFormat = lib.mkDefault ''
        output file ${logDir}/access-${lib.removePrefix "http://" config.hostName}.log
      '';
    }));
  };

  config = {
    services.caddy = {
      enable = true;
      httpPort = port;
      globalConfig = ''
        # Only http:// site addresses, no certificates
        auto_https off
        default_bind 127.0.0.1
        # On a TCP port any local process could load a new config.
        # The socket is the caddy user's only.
        admin unix//run/caddy/admin.sock
        # Request metrics per site, served on metrics-port below
        metrics {
          per_host
        }
        servers {
          # cloudflared connects from localhost and passes the visitor's address in this
          # header, so logs and X-Forwarded-For show the visitor instead of 127.0.0.1
          trusted_proxies static 127.0.0.1/32
          client_ip_headers Cf-Connecting-IP
        }
      '';
      # Hostnames of the domain that no service claims
      virtualHosts."http://" = {
        logFormat = null;
        extraConfig = "respond 404";
      };
      # Not a virtualHost, or cloudflared would route it
      extraConfig = ''
        http://:${toString metrics-port} {
          metrics /metrics
        }
      '';
    };

    # For the Prometheus in modules/monitoring, unused without it
    services.prometheus.scrapeConfigs = [
      {
        job_name = "caddy";
        static_configs = [{targets = ["127.0.0.1:${toString metrics-port}"];}];
      }
    ];
    services.prometheus.exporters.process.settings.process_names = [
      {
        name = "Caddy";
        comm = ["caddy"];
      }
    ];

    systemd.services.caddy.serviceConfig = import ../lib/hardening.nix {
      # Only localhost (cloudflared, Prometheus) and the containers.
      # No certificates, so it never goes out.
      IPAddressDeny = "any";
      IPAddressAllow = ["localhost" globals.containers.subnet];
      # For the admin socket
      RuntimeDirectory = "caddy";
    };
  };
}
