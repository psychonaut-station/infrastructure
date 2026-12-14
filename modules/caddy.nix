# Reverse proxy for the web services. Behind cloudflared (cloudflared.nix). Cloudflare terminates
# TLS, so Caddy serves plain HTTP on localhost only and holds no certificates. Service modules add
# their own virtualHosts as "http://<host>", with the host from globals.nix. cloudflared.nix routes
# exactly these hosts to Caddy.
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.caddy) port metrics-port;
  inherit (config.services.caddy) logDir;
in {
  options.services.caddy.virtualHosts = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule ({config, ...}: {
      options.httpsOnly = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Redirect what Cloudflare got over http to https, and send HSTS. The zone can't force
          https for every host, since BYOND fetches the CDN's zip over http.
        '';
      };
      config = {
        # One access log per site, named after the host without the http:// prefix. A site adds
        # to it (a format filter), mkForce null turns it off. No newline at the end, since lines
        # puts one between this and the site's own.
        logFormat = lib.mkBefore "output file ${logDir}/access-${lib.removePrefix "http://" config.hostName}.log";
        # cloudflared passes the visitor's scheme in X-Forwarded-Proto
        extraConfig = lib.mkIf config.httpsOnly (lib.mkBefore ''
          @http header X-Forwarded-Proto http
          redir @http https://{host}{uri} 308
          header Strict-Transport-Security "max-age=31536000"
        '');
      };
    }));
  };

  config = {
    services.caddy = {
      enable = true;
      httpPort = port;
      globalConfig = ''
        # Only http:// site addresses, no certificates
        auto_https off
        # The socket systemd holds (caddy.socket below)
        default_bind fd/3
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
        logFormat = lib.mkForce null;
        httpsOnly = false;
        extraConfig = "respond 404";
      };
      # Not a virtualHost, or cloudflared would route it
      extraConfig = ''
        http://:${toString metrics-port} {
          bind 127.0.0.1
          metrics /metrics
        }
      '';
    };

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

    # systemd listens and keeps the port while Caddy restarts. Connections made meanwhile
    # wait in the queue instead of being refused.
    systemd.sockets.caddy = {
      description = "Caddy's site port";
      wantedBy = ["sockets.target"];
      listenStreams = ["127.0.0.1:${toString port}"];
      socketConfig = {
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
      };
    };
    systemd.services.caddy = {
      requires = ["caddy.socket"];
      after = ["caddy.socket"];
    };

    systemd.services.caddy.serviceConfig = import ../lib/hardening.nix {
      # Only localhost (cloudflared, Prometheus, the services behind it).
      # No certificates, so it never goes out.
      IPAddressDeny = "any";
      IPAddressAllow = "localhost";
      # For the admin socket
      RuntimeDirectory = "caddy";
    };
  };
}
