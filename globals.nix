# Shared values. `host` is the Colmena node's name (flake.nix), what differs between
# hosts is written in place with `per-host`, one value per host.
host: let
  per-host = values: values.${host};
in rec {
  # This host's agenix secrets, each host has its own copies (secrets/agenix-rules.nix)
  secrets = secret: ./secrets/${host}/${secret};

  # / is rolled back to empty on every boot (modules/impermanence.nix).
  # State survives only on the persistent dataset mounted at `root`.
  # persist.root and backup.root are dataset mountpoints, written into the ZFS pool at
  # install (systems/<host>/disko.nix). Don't change them on an installed host.
  persist = rec {
    root = "/persist";
    # Where environment.persistence keeps the directories it bind-mounts back into place
    system = "${root}/system";
  };

  backup = rec {
    # The local restic repository and the database dumps (modules/backup), on their own
    # dataset outside /persist so the backup does not back up itself
    root = "/backup";
    # scripts/pull-backup.sh has the same path hard-coded
    repo = "${root}/restic";
  };

  cockpit.port = 9090;

  # Metrics history (modules/monitoring).
  grafana.port = 3000;
  prometheus.port = 9091;

  mariadb.port = 3306;

  # Web services. Caddy listens on localhost only, cloudflared brings the traffic in from
  # Cloudflare (modules/caddy.nix, modules/cloudflared.nix). Containers get fixed
  # addresses on podman's network from containers.subnet (podman hands out 10.88.0.x).
  # Containers run as their own host user, `uid` is its uid and gid.
  caddy = {
    port = 8080; # unprivileged, so Caddy needs no capability
    metrics-port = 2019; # for Prometheus
  };

  containers = {
    subnet = "10.88.100.0/24";
    # The host as containers see it, podman's bridge gateway in their /etc/hosts
    host = "host.containers.internal";
  };

  # Private, CGNAT, IPv6 ULA and link-local ranges: podman's network, VPN peers, the
  # provider's internal network. Denied to internet-facing services (IPAddressDeny) and
  # containers (modules/podman.nix, which reads only the CIDR ones).
  private-ranges = [
    "10.0.0.0/8"
    "172.16.0.0/12"
    "192.168.0.0/16"
    "100.64.0.0/10"
    "fc00::/7"
    "link-local"
  ];

  cloudflared.metrics-port = 20241;

  website = {
    container = {
      address = "10.88.100.1";
      mac = "02:00:0a:58:64:01";
      uid = 2001;
    };
    domain = per-host {
      vm = "testing.sefa.moe";
      prod = "ss13.tr";
    };
    redirs = {
      connect = ["byond://play.${website.domain}:${toString tgs.main.port}" 302];
      discord = ["https://discord.com/invite/gWJUzPG599" 307];
      github = ["https://github.com/psychonaut-station" 308];
      patreon = ["https://www.patreon.com/PsychonautStation" 308];
      status = ["https://status.${website.domain}" 308];
      wiki = ["https://${wiki.domain}" 308];
    };
  };

  # The Discord bot's application and the server it serves (modules/psychonaut/bot).
  bot = {
    container = {
      # In containers.subnet, which Caddy lets in. No fixed MAC, nothing on the host
      # connects to it, so no stale ARP entry to wait on.
      address = "10.88.100.2";
      uid = 2002;
    };
    application-id = per-host {
      vm = "1221854290226970786";
      prod = "1220007595834605718";
    };
    guild-id = per-host {
      vm = "605154109452189717";
      prod = "913790339557494845";
    };
    channels = {
      verify = per-host {
        vm = "864092758025568257";
        prod = "1287804692759445574";
      };
      submissions = per-host {
        vm = "1300782796482154538";
        prod = "1299861982425649173";
      };
    };
    submission = {
      role = per-host {
        vm = "1284510448351318161";
        prod = "913826227142418482";
      };
      help-thread = per-host {
        vm = "1571256096927256697";
        prod = "1405611179404955758";
      };
      questions = [
        "BYOND ckeyiniz (küçük harflerle bitişik olan) nedir, kullandığınız başka hesaplar var mı?"
        "SS13 ile ne zaman ve nasıl tanıştınız, oynadığınız başka sunucular var mı?"
        "Eğer arkadaş tavsiyesi ile buradaysanız, arkadaşınızın Discord ve BYOND hesapları nelerdir?"
        "Daha önceden sunucuda bulundunuz mu, bulunduysanız neden ayrıldınız ve tekrar girmek istiyorsunuz?"
        "Daha önce Discord veya SS13 sunucumuzdan banlandınız mı, banlandıysanız sebepleri nelerdir?"
      ];
    };
  };

  # The API (modules/psychonaut/api)
  api = rec {
    port = 8081;
    domain = per-host {
      vm = "api-testing.sefa.moe";
      prod = "api.ss13.tr";
    };
    # Caddy's site for the website and the bot, opened on podman's bridge only. They
    # reach the API there without going out to Cloudflare and back through the tunnel.
    container-port = 8082;
    container-url = "http://${containers.host}:${toString container-port}";
    database = "api";
    patreon-role = per-host {
      vm = "1572343641333309450";
      prod = "1185650476742619186";
    };
    # Game servers it reports, one per TGS instance
    servers =
      map (instance: {
        name = instance.title;
        local-port = instance.port;
        public-address = "play.${website.domain}";
      })
      tgs.instances;
  };

  # yt-dlp for the game (modules/psychonaut/ytdlp.nix)
  ytdlp.container = {
    address = "10.88.100.3";
    mac = "02:00:0a:58:64:03";
    uid = 2003;
  };

  # MediaWiki (modules/psychonaut/wiki)
  wiki = {
    domain = per-host {
      vm = "wiki-testing.sefa.moe";
      prod = "wiki.ss13.tr";
    };
    name = "Psychonaut Station Wiki";
  };

  # Public files the website links to (modules/psychonaut/cdn.nix)
  cdn.domain = per-host {
    vm = "cdn-testing.sefa.moe";
    prod = "cdn.ss13.tr";
  };

  # The host's public IPv4, where players connect
  public-address = per-host {
    vm = "5.10.223.246";
    prod = "88.99.198.158";
  };

  ssh = {
    port = 22;
    openFirewall = true; # false
  };

  tgs = rec {
    port = 5000;
    # TGS's Prometheus metrics, scraped on localhost, not opened in the firewall
    prometheus-port = 5001;
    root-path = "/var/lib/tgstation-server";
    instances-path = "${root-path}/instances";
    # The instances, created in the panel. The first is the main one.
    instances = per-host {
      vm = [
        {
          name = "tgstation"; # its directory under instances-path
          title = "Psychonaut Station"; # the API's server name
          port = 1337; # DreamDaemon's, must match the instance's setting
          database = "ss13"; # the game's own database, "" for none
          # Our event scripts it runs (modules/tgs/event-scripts.nix), they depend on the codebase
          event-scripts = ["PreCompile.sh" "WorldReboot-game-logs.sh"];
        }
      ];
      prod = [
        {
          name = "psychonaut";
          title = "Psychonaut Station";
          port = 3131;
          database = "ss13";
          event-scripts = ["PreCompile.sh" "WorldReboot-game-logs.sh"];
        }
      ];
    };
    main = builtins.head instances;
    # The games' databases
    databases = builtins.filter (database: database != "") (map (instance: instance.database) instances);
  };

  vpn = {
    interface = "wg0";
    port = 51820;
    address = per-host {
      vm = "10.248.0.1";
      prod = "10.249.0.1";
    };
    peers = [
      {
        name = "sefa";
        address = per-host {
          vm = "10.248.0.2";
          prod = "10.249.0.2";
        };
        public-key = "ZEl5AlYsFAw/mjOzxjo5QY/zqs9SwJpB4jVTUWDf+0U=";
      }
    ];
  };
}
