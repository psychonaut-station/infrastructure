# Reverse proxy for the web services. Behind cloudflared (cloudflared.nix). Cloudflare terminates
# TLS, so Caddy serves plain HTTP on localhost only and holds no certificates. Service modules add
# their sites to psychonaut.http.sites by domain, with the domain from globals.nix. cloudflared.nix
# routes exactly these domains to Caddy.
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.caddy) port metrics-port;
  inherit (config.services.caddy) logDir;
  cfg = config.psychonaut.http;

  site = domain: site: {
    # One access log per site. A site adds to it (a format filter).
    logFormat = lib.concatStringsSep "\n" (["output file ${logDir}/access-${domain}.log"] ++ lib.optional (site.log-format != "") site.log-format);
    extraConfig = lib.concatStringsSep "\n" (
      # Only types that shrink, for the tunnel. Cloudflare compresses for the visitor anyway.
      ["encode gzip zstd\n"]
      # cloudflared passes the visitor's scheme in X-Forwarded-Proto
      ++ lib.optional site.https-only ''
        @http header X-Forwarded-Proto http
        redir @http https://{host}{uri} 308
        header Strict-Transport-Security "max-age=31536000"
      ''
      ++ lib.optional (site.upstream != null) ''
        reverse_proxy ${site.upstream} {
          # Deploys restart it, hold requests until it is back
          lb_try_duration ${site.try-duration}
          ${site.proxy-config}
        }
      ''
      ++ [site.extra-config]
    );
  };
in {
  options.psychonaut.http.sites = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      options = {
        upstream = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "127.0.0.1:8081";
          description = "Where the site's requests go, on localhost. null for a site that only has extra-config.";
        };
        try-duration = lib.mkOption {
          type = lib.types.str;
          default = "30s";
          description = "How long a request waits for the upstream while a deploy restarts it.";
        };
        proxy-config = lib.mkOption {
          type = lib.types.lines;
          default = "";
          description = "Added inside the site's reverse_proxy block.";
        };
        https-only = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Redirect what Cloudflare got over http to https, and send HSTS. The zone can't force
            https for every host, since some services can only work over http.
          '';
        };
        extra-config = lib.mkOption {
          type = lib.types.lines;
          default = "";
          description = "The site's own Caddyfile directives.";
        };
        log-format = lib.mkOption {
          type = lib.types.lines;
          default = "";
          description = "Added to the site's access log block, after its output (a format filter).";
        };
      };
    });
    default = {};
    description = "Sites Caddy serves behind the tunnel, by domain.";
  };

  config = {
    assertions = let
      # cloudflared routes only psychonaut.http.sites to Caddy
      others = lib.subtractLists (["http://"] ++ map (domain: "http://${domain}") (lib.attrNames cfg.sites)) (lib.attrNames config.services.caddy.virtualHosts);
    in [
      {
        assertion = others == [];
        message = "services.caddy.virtualHosts has ${lib.concatStringsSep ", " others}, which cloudflared doesn't route. Declare them in psychonaut.http.sites.";
      }
    ];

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
      virtualHosts =
        lib.mapAttrs' (domain: value: lib.nameValuePair "http://${domain}" (site domain value)) cfg.sites
        // {
          # Hostnames of the domain that no service claims
          "http://" = {
            logFormat = null;
            extraConfig = "respond 404";
          };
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
