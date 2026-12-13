# Cloudflare Tunnel: cloudflared connects out to Cloudflare and brings the web traffic in through
# that connection, so no web port is open on the host. Cloudflare terminates TLS. Every host Caddy
# serves (caddy.nix) goes to Caddy, which routes by Host. Others get 404.
# DNS: each host is a proxied CNAME to <tunnel id>.cfargotunnel.com, declared here and kept by
# cloudflare-dns where the host imports it.
{
  config,
  lib,
  globals,
  ...
}: let
  cfg = config.psychonaut.tunnel;
  caddy = "http://127.0.0.1:${toString globals.caddy.port}";
  # The service modules' "http://<host>" sites, without Caddy's catch-all "http://"
  hosts = lib.pipe config.services.caddy.virtualHosts [
    lib.attrValues
    (lib.concatMap (site: [site.hostName] ++ site.serverAliases))
    (map (lib.removePrefix "http://"))
    (lib.filter (host: host != ""))
  ];
  metrics-port = toString globals.cloudflared.metrics-port;
in {
  imports = [./caddy.nix ./cloudflare-dns/options.nix];

  options.psychonaut.tunnel = {
    id = lib.mkOption {
      type = lib.types.str;
      description = "ID of this host's tunnel (`cloudflared tunnel list`).";
    };
    credentials = lib.mkOption {
      type = lib.types.path;
      description = "agenix file with the tunnel's credentials, the JSON `cloudflared tunnel create` writes.";
    };
  };

  config = {
    age.secrets.cloudflared-credentials.file = cfg.credentials;

    services.cloudflared = {
      enable = true;
      tunnels.${cfg.id} = {
        credentialsFile = config.age.secrets.cloudflared-credentials.path;
        ingress = lib.genAttrs hosts (_: caddy);
        default = "http_status:404";
      };
    };

    psychonaut.dns.records = lib.genAttrs hosts (_: {
      type = "CNAME";
      content = "${cfg.id}.cfargotunnel.com";
      proxied = true;
    });

    systemd.services."cloudflared-tunnel-${cfg.id}" = {
      # Connections to Cloudflare, requests and errors, for the Prometheus in modules/monitoring.
      # Without it cloudflared picks the first free port of 20241-20245.
      environment.TUNNEL_METRICS = "127.0.0.1:${metrics-port}";
      # Only post-quantum key agreement with Cloudflare's edge. It prefers X25519MLKEM768 anyway,
      # this drops its P-256 fallback. "Experimental" in its help.
      environment.TUNNEL_POST_QUANTUM = "true";
      serviceConfig = import ../lib/hardening.nix {
        # Reads net.ipv4.ping_group_range at start and warns without it
        ProcSubset = "all";
        # Not to podman's network, VPN peers or other private ranges. The host's own services stay
        # reachable over localhost, but none can be changed without a login.
        IPAddressDeny = globals.private-ranges;
      };
    };

    services.prometheus.scrapeConfigs = [
      {
        job_name = "cloudflared";
        static_configs = [{targets = ["127.0.0.1:${metrics-port}"];}];
      }
    ];
    services.prometheus.exporters.process.settings.process_names = [
      {
        name = "cloudflared";
        comm = ["cloudflared"];
      }
    ];
    services.grafana.provision.alerting.rules.settings.groups = let
      inherit (import ../lib/alert-rules.nix) group rule;
    in [
      (group "cloudflared" [
        (rule {
          uid = "tunnel-down";
          title = "Tunnel down";
          expr = "cloudflared_tunnel_ha_connections";
          below = 1;
          for = "5m";
          summary = "Fires when the Cloudflare tunnel has no connection";
          description = "The Cloudflare tunnel has no connection, the websites are unreachable";
        })
      ])
    ];

    # The tunnel runs over QUIC, whose library warns below these UDP buffer sizes
    # (github.com/quic-go/quic-go/wiki/UDP-Buffer-Sizes). The Caddy module sets lower defaults.
    boot.kernel.sysctl = {
      "net.core.rmem_max" = 7500000;
      "net.core.wmem_max" = 7500000;
    };
  };
}
