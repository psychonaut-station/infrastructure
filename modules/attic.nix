# attic, a Nix binary cache. Public, read through the tunnel at globals.attic.domain, where
# Cloudflare keeps what it serves. Pushed to with a token at globals.attic.push-domain over HTTPS
# (modules/https.nix), since attic uploads a NAR in one request, over Cloudflare's 100 MB limit.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (globals) attic ids;
  inherit (config.services.atticd) user group;
  stateDir = "/var/lib/atticd";
  local = "http://127.0.0.1:${toString attic.port}/";
  toml = pkgs.formats.toml {};
  day = 86400;
in {
  imports = [./https.nix ./caddy.nix ./backup/options.nix];

  # ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64, the key its tokens are signed with
  age.secrets.attic-env.file = globals.secrets.attic-env;

  services.atticd = {
    enable = true;
    environmentFile = config.age.secrets.attic-env.path;
    settings = {
      listen = "127.0.0.1:${toString attic.port}";
      api-endpoint = "https://${attic.push-domain}/";
      # What `attic use` points Nix at
      substituter-endpoint = "https://${attic.domain}/";
      # Counted from its push or the last fetch of its NAR, a narinfo doesn't count
      garbage-collection.default-retention-period = "${toString attic.retention-days} days";
    };
  };

  # Static, so the state isn't under DynamicUser's /var/lib/private
  users.users.${user} = {
    isSystemUser = true;
    inherit group;
    uid = ids.atticd;
  };
  users.groups.${group}.gid = ids.atticd;

  systemd.services.atticd.serviceConfig = {
    DynamicUser = lib.mkForce false;
    # systemd's default is 0755
    StateDirectoryMode = "0700";
    # Only the proxy reaches it
    IPAddressDeny = "any";
    IPAddressAllow = "localhost";
    # Compressing uploads gets only the spare CPU and disk time
    CPUSchedulingPolicy = "idle";
    IOSchedulingClass = "idle";
    MemoryMax = "1G";
  };
  # The path stays the same, so a new key alone wouldn't restart it
  systemd.services.atticd.restartTriggers = [config.age.secrets.attic-env.file];

  # Makes the cache on a fresh host, so no token needs create-cache, and keeps it public, which
  # the read site below relies on
  systemd.services.attic-cache = {
    description = "Create attic's cache when it is missing and keep it public";
    requires = ["atticd.service"];
    after = ["atticd.service"];
    wantedBy = ["multi-user.target"];
    path = [config.services.atticd.package pkgs.attic-client];
    environment.HOME = "/run/attic-cache";
    # The token in a file, which the client's config names. On attic login's command line every
    # local user could read it while it ran.
    script = let
      client-config = toml.generate "attic-client.toml" {
        servers.local = {
          endpoint = local;
          token-file = "/run/attic-cache/token";
        };
      };
    in ''
      settings=${toml.generate "attic-server.toml" config.services.atticd.settings}
      (umask 077 && atticadm -f "$settings" make-token --sub attic-cache --validity 1m \
        --pull ${attic.cache} --create-cache ${attic.cache} --configure-cache ${attic.cache} \
        --configure-cache-retention ${attic.cache} > "$HOME/token")
      mkdir -p "$HOME/.config/attic"
      ln -sf ${client-config} "$HOME/.config/attic/config.toml"
      if attic cache info local:${attic.cache} > /dev/null; then
        attic cache configure local:${attic.cache} --public
      else
        attic cache create local:${attic.cache} --public
      fi
    '';
    serviceConfig =
      import ../lib/hardening.nix {
        IPAddressDeny = "any";
        IPAddressAllow = "localhost";
      }
      // {
        Type = "oneshot";
        RemainAfterExit = true;
        DynamicUser = true;
        # The server's key
        EnvironmentFile = config.services.atticd.environmentFile;
        RuntimeDirectory = "attic-cache";
        # atticd may not be listening yet
        Restart = "on-failure";
        RestartSec = 5;
      };
  };

  # Without statistics SQLite looks up a chunk through the (state, holders_count) index, which
  # nearly every chunk matches, so each lookup scanned the whole table and uploads crawled
  systemd.services.attic-analyze = {
    description = "Update the query planner's statistics in attic's database";
    after = ["atticd.service"];
    startAt = globals.timers.attic-analyze;
    serviceConfig =
      import ../lib/hardening.nix {
        PrivateNetwork = true;
        ReadWritePaths = [stateDir];
      }
      // {
        Type = "oneshot";
        User = user;
        Group = group;
        ExecStart = "${lib.getExe pkgs.sqlite} ${stateDir}/server.db '.timeout 60000' 'ANALYZE;'";
        CPUSchedulingPolicy = "idle";
        IOSchedulingClass = "idle";
      };
  };

  psychonaut.https.sites.${attic.push-domain} = {
    upstream = "127.0.0.1:${toString attic.port}";
    # Only the API, which the client pushes through. Reads go through Cloudflare
    extra-config = ''
      @cache not path /_api/*
      respond @cache 404
    '';
  };

  # Only what Nix reads from a binary cache. Cloudflare keeps the answers by the cache rule
  # and this site's Cache-Control.
  psychonaut.http.sites.${attic.domain}.extra-config = ''
    @read {
      method GET HEAD
      path /${attic.cache}/nix-cache-info /${attic.cache}/*.narinfo /${attic.cache}/nar/*
      expression `{query} == ""`
    }
    handle @read {
      # Under attic's retention, so Cloudflare never keeps a NAR attic has dropped or would drop
      @nar path /${attic.cache}/nar/*
      header @nar {
        Cache-Control "public, max-age=${toString (attic.retention-days * day * 2 / 3)}"
        match status 2xx
      }
      # A narinfo for an hour, so a path GC'd here doesn't stay long
      @info not path /${attic.cache}/nar/*
      header @info {
        Cache-Control "public, max-age=3600"
        match status 2xx
      }
      # Errors aren't kept, or a path pushed after a 404 would stay missing
      header {
        Cache-Control no-store
        match status 4xx 5xx
      }
      reverse_proxy 127.0.0.1:${toString attic.port} {
        # Never authenticate through public, no matter what
        header_up -Authorization
      }
    }
    handle {
      respond 404
    }
  '';

  environment.persistence.${globals.persist.system}.directories = [
    {
      directory = stateDir;
      inherit user group;
      mode = "0700";
    }
  ];
  # The cache gets built again
  psychonaut.backup.skip = ["${globals.persist.system}${stateDir}"];

  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "attic";
      comm = ["atticd"];
    }
  ];
}
