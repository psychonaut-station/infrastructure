# The game's raw logs (data/logs of each TGS instance that enables it) older than keep-days,
# moved periodically into the host's B2 bucket, each file gzipped.
#
# Served at globals.logs-archive.domain by rclone serve http behind Caddy, only to a
# Cloudflare Access login (caddy.nix).
#
# Two keys, neither with deleteFiles:
#
#   backblaze-b2 key create --bucket <bucket> <host>-logs-writer listBuckets,listFiles,writeFiles
#   backblaze-b2 key create --bucket <bucket> <host>-logs-reader listBuckets,listFiles,readFiles
#
# The archive's only copy is the bucket, the backups no longer hold what was moved.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (globals.logs-archive) domain;
  instances = lib.filter (instance: instance.logs-archive.enable) config.psychonaut.tgs.instances;
  cfg = config.psychonaut.logs-archive;
  caddy = config.services.caddy;

  rclone = lib.getExe pkgs.rclone;

  name = "game-logs-archive";
  staging = "/var/cache/${name}";
  socket = "/run/${name}.sock";

  logs = instance: "${globals.tgs.instances-path}/${instance.name}/Configuration/GameStaticFiles/data/logs";

  writer-env = config.age.secrets.game-logs-b2-writer-env.path;
  reader-env = config.age.secrets.game-logs-b2-reader-env.path;

  # The remotes, without a config file. The keys and the bucket come from the .age files:
  # RCLONE_CONFIG_B2_ACCOUNT, _KEY and RCLONE_CONFIG_ARCHIVE_REMOTE (b2:<bucket>).
  rclone-env = {
    RCLONE_CONFIG = "";
    RCLONE_CONFIG_B2_TYPE = "b2";
    RCLONE_CONFIG_ARCHIVE_TYPE = "alias";
  };

  # Quoted, or shellcheck takes alias for the command
  export-env = lib.concatStrings (lib.mapAttrsToList (name: value: "export ${name}=\"${value}\"\n") rclone-env);

  source-env = files: ''
    if [[ -z ''${RCLONE_CONFIG_ARCHIVE_REMOTE:-} ]]; then
      set -a
      ${lib.concatMapStrings (file: ''
        # shellcheck source=/dev/null
        source ${file}
      '')
      files}
      set +a
    fi
  '';

  # Each instance under its name in the bucket
  archive = pkgs.writeShellApplication {
    name = "game-logs-archive";
    text = ''
      ${export-env}
      ${source-env [writer-env]}
      status=0
      ${lib.concatMapStrings (instance: ''
          ${lib.getExe pkgs.python3} -I ${./archive.py} ${logs instance} archive:${instance.name} \
            --staging ${staging}/${instance.name} --keep-days ${toString cfg.keep-days} \
            --rclone ${rclone} --rclone-arg=--bwlimit=${cfg.bwlimit} "$@" || status=1
        '')
        instances}
      exit "$status"
    '';
  };

  archive-dry-run = pkgs.writeShellApplication {
    name = "game-logs-archive";
    text = ''
      if [[ $* != --dry-run ]]; then
        echo "Only --dry-run here. To archive now: systemctl start ${name}" >&2
        exit 2
      fi
      exec ${lib.getExe archive} --dry-run
    '';
  };

  # Reading only: sudo rclone-game-logs ls archive:
  rclone-game-logs = pkgs.writeShellApplication {
    name = "rclone-game-logs";
    text = ''
      ${export-env}
      ${source-env [reader-env]}
      exec ${rclone} "$@"
    '';
  };
in {
  imports = [../../caddy.nix ../../tgs/options.nix];

  options.psychonaut.tgs.instances = lib.mkOption {
    type = lib.types.listOf (lib.types.submodule {
      options.logs-archive.enable = lib.mkEnableOption "moving the instance's old raw logs to B2";
    });
  };

  options.psychonaut.logs-archive = {
    keep-days = lib.mkOption {
      type = lib.types.ints.positive;
      default = 183;
      description = "How long the raw logs stay on the host, by when they were last written.";
    };
    bwlimit = lib.mkOption {
      type = lib.types.str;
      default = "4M";
      description = "Upload limit in bytes per second, rclone's --bwlimit.";
    };
  };

  config = lib.mkMerge [
    {
      age.secrets.game-logs-b2-writer-env.file = globals.secrets.game-logs-b2-writer-env;
      age.secrets.game-logs-b2-reader-env.file = globals.secrets.game-logs-b2-reader-env;

      environment.systemPackages = [archive-dry-run rclone-game-logs];

      systemd.services.${name} = {
        description = "Move the game's old raw logs to B2";
        wants = ["network-online.target"];
        after = ["network-online.target"];
        # In a root of its own with only its programs' closure, TGS's home, its staging and
        # what rclone needs to reach B2, so that right opens nothing else
        confinement = {
          enable = true;
          packages = [config.security.pki.caBundle];
        };
        environment.SSL_CERT_FILE = config.security.pki.caBundle;
        serviceConfig = import ../../../lib/hardening.nix {
          Type = "oneshot";
          ExecStart = lib.getExe archive;
          EnvironmentFile = [writer-env];
          # Root with only the right to read and delete TGS's 0600 files. Not TGS's user, whose
          # processes, the game among them, could then read the B2 key.
          PrivateUsers = false;
          CapabilityBoundingSet = "CAP_DAC_OVERRIDE";
          BindPaths = ["-${globals.tgs.root-path}"];
          # A link to resolved's stub on the hosts
          BindReadOnlyPaths = ["/etc/resolv.conf"];
          CacheDirectory = name;
          IPAddressDeny = globals.private-ranges;
          CPUSchedulingPolicy = "idle";
          IOSchedulingClass = "idle";
          TimeoutStartSec = "6h";
        };
      };
      systemd.timers.${name} = {
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = globals.timers.game-logs-archive;
          Persistent = true;
        };
      };

      systemd.sockets."${name}-http" = {
        wantedBy = ["sockets.target"];
        listenStreams = [socket];
        socketConfig = {
          SocketUser = caddy.user;
          SocketGroup = caddy.group;
          SocketMode = "0600";
        };
      };
      systemd.services."${name}-http" = {
        description = "The game's archived logs for Caddy";
        requires = ["${name}-http.socket"];
        after = ["${name}-http.socket"];
        environment = rclone-env // {RCLONE_CACHE_DIR = "%C/${name}-http";};
        restartTriggers = [globals.secrets.game-logs-b2-reader-env];
        serviceConfig = import ../../../lib/hardening.nix {
          # Takes the socket from systemd, --addr is ignored
          ExecStart = "${rclone} serve http archive: --read-only --disable-zip --dir-cache-time 5m";
          EnvironmentFile = [reader-env];
          DynamicUser = true;
          CacheDirectory = "${name}-http";
          IPAddressDeny = globals.private-ranges;
          MemoryMax = "512M";
        };
      };

      services.prometheus.exporters.process.settings.process_names = [
        {
          name = "Game log archive";
          comm = [".rclone-wrappe"];
        }
      ];

      psychonaut.http.sites.${domain} = {
        extra-config = ''
          @log path *.log.gz *.csv.gz
          @json path *.json.gz
          @html path *.html.gz
          @gz path *.log.gz *.csv.gz *.json.gz *.html.gz

          # rclone sends .gz as application/gzip, which encode leaves alone. Deferred (>), so these
          # replace it after that, and the browser unpacks the text.
          header @log >Content-Type "text/plain; charset=utf-8"
          header @json >Content-Type "application/json; charset=utf-8"
          header @html >Content-Type "text/html; charset=utf-8"
          header @gz >Content-Encoding gzip

          header {
            >Content-Security-Policy sandbox
            >X-Content-Type-Options nosniff
            >Cache-Control "private, no-store"
          }

          reverse_proxy unix/${socket}
        '';
        cloudflare-access.audience = globals.logs-archive.access-audience;
      };
    }
    {
      # The backups read TGS's home, and restic fails a run in which files vanish
      systemd.services = lib.mapAttrs' (backup: _: lib.nameValuePair "restic-backups-${backup}" {after = ["${name}.service"];}) config.services.restic.backups;
    }
  ];
}
