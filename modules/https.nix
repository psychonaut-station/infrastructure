# HTTPS straight from the internet, for what can't go through the Cloudflare tunnel (today attic,
# whose uploads are over Cloudflare's 100 MB limit). A Caddy of its own on 443, not the main one,
# which stays on localhost with no certificates. Each site gets an A record to the host, not
# proxied, and a Let's Encrypt certificate.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  cfg = config.psychonaut.https;
  name = "https-proxy";
  stateDir = "/var/lib/${name}";

  global = ''
    {
      admin off
      storage file_system ${stateDir}
      servers {
        # The socket below is TCP only
        protocols h1 h2
      }
    }
  '';
  site = domain: {
    upstream,
    extra-config,
  }: ''
    https://${domain} {
      bind fd/3
      tls {
        issuer acme {
          dir ${cfg.acme-ca}
          # Over the same 443, not listening 80
          disable_http_challenge
        }
      }
      ${extra-config}
      reverse_proxy ${upstream}
    }
  '';
  caddyfile = pkgs.writeText "${name}.Caddyfile" (
    global + lib.concatStrings (lib.mapAttrsToList site cfg.sites)
  );
in {
  imports = [./backup/options.nix ./cloudflare-dns/options.nix];

  options.psychonaut.https = {
    sites = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          upstream = lib.mkOption {
            type = lib.types.str;
            example = "127.0.0.1:8090";
            description = "Where the site's requests go, on localhost.";
          };
          extra-config = lib.mkOption {
            type = lib.types.lines;
            default = "";
            description = "The site's own Caddyfile directives.";
          };
        };
      });
      default = {};
      description = "Sites served over HTTPS on 443, by domain.";
    };
    acme-ca = lib.mkOption {
      type = lib.types.str;
      default = "https://acme-v02.api.letsencrypt.org/directory";
      internal = true;
      description = "The ACME directory the certificates come from, another in the tests.";
    };
  };

  config = lib.mkIf (cfg.sites != {}) {
    users.users.${name} = {
      isSystemUser = true;
      group = name;
      uid = globals.ids.${name};
    };
    users.groups.${name}.gid = globals.ids.${name};

    # systemd holds 443, so the proxy needs no capability
    systemd.sockets.${name} = {
      description = "The HTTPS port";
      wantedBy = ["sockets.target"];
      listenStreams = ["443"];
    };
    systemd.services.${name} = {
      description = "HTTPS for the sites in psychonaut.https.sites";
      requires = ["${name}.socket"];
      after = ["${name}.socket" "network-online.target"];
      wants = ["network-online.target"];
      wantedBy = ["multi-user.target"];
      environment = {
        # Caddy keeps nothing else, but looks for its directories under HOME
        HOME = stateDir;
        XDG_DATA_HOME = stateDir;
        XDG_CONFIG_HOME = stateDir;
      };
      serviceConfig =
        import ../lib/hardening.nix {
          # Let's Encrypt and the sites on localhost, nothing on private ranges
          IPAddressDeny = globals.private-ranges;
        }
        // {
          ExecStart = "${lib.getExe pkgs.caddy} run --adapter caddyfile --config ${caddyfile}";
          User = name;
          Group = name;
          ReadWritePaths = [stateDir];
          Restart = "on-failure";
        };
    };

    environment.persistence.${globals.persist.system}.directories = [
      {
        directory = stateDir;
        user = name;
        group = name;
        mode = "0700";
      }
    ];
    psychonaut.backup.skip = ["${globals.persist.system}${stateDir}"];

    # Before the main Caddy's group, which matches its comm too
    services.prometheus.exporters.process.settings.process_names = lib.mkBefore [
      {
        name = "HTTPS proxy";
        cmdline = ["${name}\\.Caddyfile"];
      }
    ];

    networking.firewall.allowedTCPPorts = [443];

    psychonaut.dns.records =
      lib.mapAttrs (_: _: {
        type = "A";
        content = globals.public-address;
      })
      cfg.sites;
  };
}
