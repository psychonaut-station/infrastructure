# The website (github.com/psychonaut-station/website, Next.js on Bun). Its CI publishes
# ghcr.io/psychonaut-station/website:master on every push to master, podman auto-update
# (podman.nix) deploys it within minutes. The website's repository decides the version.
{
  config,
  lib,
  globals,
  ...
}: let
  inherit (globals.website) domain game-github;
  inherit (globals.website.container) address mac;
  port = 3000; # set by the image
  health-check = "curl -fsS -o /dev/null http://localhost:${toString port}/";
in {
  imports = [./podman.nix ./caddy.nix];

  age.secrets.website-env.file = ../secrets/website-env.age;

  virtualisation.oci-containers.containers.website = {
    image = "ghcr.io/psychonaut-station/website:master";
    labels."io.containers.autoupdate" = "registry";
    environment = {
      PRODUCTION_URL = "https://${domain}";
      NEXTAUTH_URL = "https://${domain}";
      CDN_URL = "https://${globals.cdn.domain}";
      API_URL = "https://${globals.api.domain}";
      SERVER_GITHUB = game-github;
    };
    environmentFiles = [config.age.secrets.website-env.path];
    # The service counts as started only once the site answers. A new image that never
    # does fails the restart, and auto-update goes back to the previous image.
    podman.sdnotify = "healthy";
    extraOptions = [
      # Caddy connects to this address, no published port. While the container restarts,
      # podman's port forward accepts connections it never answers. The fixed MAC keeps
      # the host's ARP entry valid, otherwise it points at the old container for ~30s.
      "--ip=${address}"
      "--mac-address=${mac}"
      # Every 2s until it first passes, so a start takes seconds instead of a full
      # interval, then every 30s
      "--health-startup-cmd=${health-check}"
      "--health-startup-interval=2s"
      "--health-cmd=${health-check}"
      "--health-interval=30s"
    ];
  };
  # The module waits forever for a start (long pulls). Bound it, or an image that never
  # becomes healthy hangs the start and auto-update with it.
  systemd.services.podman-website.serviceConfig.TimeoutStartSec = lib.mkForce "5min";

  services.caddy.virtualHosts = {
    "http://${domain}".extraConfig = ''
      reverse_proxy ${address}:${toString port} {
        # auto-update restarts the container, hold requests until it is back
        lb_try_duration 30s
      }
    '';
    "http://www.${domain}".extraConfig = ''
      redir https://${domain}{uri} permanent
    '';
  };

  # Program group for the process exporter (modules/monitoring), unused without it.
  # Before the TGS build group, which matches every bun by name.
  services.prometheus.exporters.process.settings.process_names = lib.mkBefore [
    {
      name = "website";
      cmdline = ["^bun run server\\.js"];
    }
  ];
}
