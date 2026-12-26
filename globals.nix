# Shared values. `host` is the Colmena node's name (flake.nix), what differs between
# hosts is written in place with `per-host`, one value per host.
host: let
  per-host = values: values.${host};
in rec {
  # This host's agenix secrets, each host has its own copies (secrets/agenix-rules.nix).
  # globals.secrets.<name> -> ./secrets/<host>/<name>.age
  secrets = import ./secrets host;

  # / is rolled back to empty on every boot (modules/impermanence.nix).
  # State survives only on the persistent dataset mounted at `root`.
  # persist.root is the dataset's mountpoint, written into the ZFS pool at install
  # (hosts/<host>/disko.nix). Don't change it on an installed host.
  persist = rec {
    root = "/persist";
    # Where environment.persistence keeps the directories it bind-mounts back into place
    system = "${root}/system";
  };

  # Fixed UIDs and GIDs of the users and groups that own persisted files, so every host and every
  # install gives them the same numbers. restic restores owners by number, and nixos-install
  # creates the persisted directories before the first boot allocates IDs again. Free in NixOS'
  # ids (config.ids), above where it allocates normal users. Don't change them on an installed host.
  ids = {
    tgstation-server = 2004; # user and group
    mediawiki = 2005; # user and group
    game-logs = 2006; # group
    cdn = 2007; # group
    atticd = 2009; # user and group
    https-proxy = 2010; # user and group
  };

  # When our timers run, in UTC (modules/base.nix). Calendar times as in systemd.time(7), "daily" is
  # 00:00 and "weekly" Monday 00:00.
  timers = {
    attic-analyze = "daily";
    backup = "06:30"; # with a fresh database dump
    cloudflare-access-certs = "1h"; # interval
    game-logs-archive = "05:00";
    podman-auto-update = "*:0/5"; # every 5 minutes
    podman-prune = "weekly";
  };

  cockpit.port = 9090;

  # Metrics history (modules/monitoring).
  grafana.port = 3000;
  prometheus.port = 9091;

  mariadb.port = 3306;

  # The Nix binary cache (modules/attic.nix). Public, read through Cloudflare at domain,
  # pushed to at push-domain, straight to the host since uploads are over Cloudflare's limit.
  attic = rec {
    port = 8090;
    cache = "psychonaut";
    # A path whose NAR nobody fetched for this long is deleted
    retention-days = 30;
    domain = per-host {
      celeste = "cache.ss13.tr";
      mina = "cache-testing.ss13.tr";
    };
    push-domain = per-host {
      celeste = "push.${domain}";
      mina = "push.${domain}";
    };
  };

  # Web services. Caddy listens on localhost only, cloudflared brings the traffic in from
  # Cloudflare (modules/caddy.nix, modules/cloudflared.nix). Containers get fixed
  # addresses on podman's network from containers.subnet (podman hands out 10.88.0.x).
  # Containers run as their own host user, `uid` is its uid and gid.
  caddy = {
    port = 8080;
    metrics-port = 2019; # for Prometheus
    # Where Caddy serves itself the Cloudflare Access keys (modules/cloudflare-access.nix)
    access-certs-port = 2020;
  };

  containers.subnet = "10.88.100.0/24";

  # Private, CGNAT, IPv6 ULA and link-local ranges: podman's network, VPN peers, the
  # provider's internal network. Denied to internet-facing services (IPAddressDeny) and
  # containers (modules/podman, which reads only the CIDR ones).
  private-ranges = [
    "10.0.0.0/8"
    "172.16.0.0/12"
    "192.168.0.0/16"
    "100.64.0.0/10"
    "fc00::/7"
    "link-local"
  ];

  cloudflared.metrics-port = 20241;

  # The Cloudflare zone of the domains below (modules/cloudflare-dns). The token can't look the ID
  # up, listing zones needs Zone:Read; it is on the zone's overview page.
  cloudflare.zone = {
    name = "ss13.tr";
    id = "960ba0031de04573b8e81f484c8924df";
  };

  # The Cloudflare Access team in front of the sites that need a login (modules/cloudflare-access.nix),
  # <team>.cloudflareaccess.com
  cloudflare.access.team = "csqdyqdx";

  website = {
    port = 3001;
    domain = per-host {
      celeste = "ss13.tr";
      mina = "testing.ss13.tr";
    };
    redirs = {
      discord = "https://discord.com/invite/gWJUzPG599 307";
      github = "https://github.com/psychonaut-station 308";
      patreon = "https://www.patreon.com/PsychonautStation 308";
      status = "https://status.${website.domain} 308";
      wiki = "https://${wiki.domain} 308";
    };
  };

  # The Discord bot's application and the server it serves (modules/psychonaut/bot).
  bot = {
    application-id = per-host {
      celeste = "1220007595834605718";
      mina = "1221854290226970786";
    };
    guild-id = per-host {
      celeste = "913790339557494845";
      mina = "605154109452189717";
    };
    channels = {
      verify = per-host {
        celeste = "1287804692759445574";
        mina = "864092758025568257";
      };
      submissions = per-host {
        celeste = "1299861982425649173";
        mina = "1300782796482154538";
      };
    };
    submission = {
      role = per-host {
        celeste = "913826227142418482";
        mina = "1284510448351318161";
      };
      help-thread = per-host {
        celeste = "1405611179404955758";
        mina = "1571256096927256697";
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
  api = {
    port = 8081;
    domain = per-host {
      celeste = "api.ss13.tr";
      mina = "api-testing.ss13.tr";
    };
    database = "api";
    patreon-role = per-host {
      celeste = "1185650476742619186";
      mina = "1572343641333309450";
    };
  };

  # yt-dlp for the game (modules/psychonaut/ytdlp).
  # The game reaches it at http://<address>:<port>
  ytdlp.container = {
    address = "10.88.100.3";
    port = 8080; # set by the image
    mac = "02:00:0a:58:64:03";
    uid = 2003;
  };

  # MediaWiki (modules/wiki)
  wiki = {
    domain = per-host {
      celeste = "wiki.ss13.tr";
      mina = "wiki-testing.ss13.tr";
    };
    name = "Psychonaut Station Wiki";
  };

  # Public files the website links to (modules/psychonaut/cdn)
  cdn.domain = per-host {
    celeste = "cdn.ss13.tr";
    mina = "cdn-testing.ss13.tr";
  };

  # The game's old raw logs, in a B2 bucket of the host's own
  # (modules/psychonaut/game-logs/archive.nix), served behind Cloudflare Access.
  logs-archive = {
    domain = per-host {
      celeste = "logs-archive.ss13.tr";
      mina = "logs-archive-testing.ss13.tr";
    };
    # The Access application's AUD tag, on its page in Zero Trust
    access-audience = per-host {
      celeste = "963651f4bec572e881aac772286430baf57ad61cfca32fdeadb09873dc5d8064";
      mina = "52b6b50cf7ba31fcaf07117b8ae5ed70ce6663b6a8c8fed5415477a3b41a178f";
    };
  };

  # The host's public IPv4, where players connect
  public-address = per-host {
    celeste = "88.99.198.158";
    mina = "5.10.223.246";
  };

  # The address to deploy to, where Colmena connects to the SSH server.
  # It can be the same as public-address, or a VPN address.
  # If a deploy breaks WireGuard, set it to public-address until the fix is deployed.
  deploy-address = vpn.address;

  ssh = {
    port = 22;
    openFirewall = true;
  };

  tgs = rec {
    port = 5000;
    prometheus-port = 5001;
    root-path = "/var/lib/tgstation-server";
    instances-path = "${root-path}/instances";
    domain = per-host {
      celeste = "tgs.ss13.tr";
      mina = "tgs-testing.ss13.tr";
    };
    oauth.github = {
      client-id = per-host {
        celeste = "Ov23li89ahlnnEJHdEEK";
        mina = "Ov23liubrBLhkAaKQqZk";
      };
    };
  };

  vpn = {
    interface = "wg0";
    port = 51820;
    address = per-host {
      celeste = "10.249.0.1";
      mina = "10.248.0.1";
    };
    peers = [
      {
        name = "sefa";
        address = per-host {
          celeste = "10.249.0.2";
          mina = "10.248.0.2";
        };
        public-key = "ZEl5AlYsFAw/mjOzxjo5QY/zqs9SwJpB4jVTUWDf+0U=";
      }
      {
        name = "loanselot";
        address = per-host {
          celeste = "10.249.0.8";
          mina = "10.248.0.8";
        };
        public-key = "o8+uNonfNSyDgG1L0kO770Dhot7cfSRxEWuTFbHTVyk=";
      }
    ];
  };
}
