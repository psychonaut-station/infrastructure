# The website (github.com/psychonaut-station/website, Next.js on Bun). Its CI publishes
# ghcr.io/psychonaut-station/website:master on every push to master, podman auto-update
# (podman.nix) deploys it within minutes. The website's repository decides the version.
{
  config,
  lib,
  pkgs,
  globals,
  ...
}: let
  inherit (globals.website) domain;
  inherit (globals.website.container) address mac uid;
  port = 3000; # set by the image
  health-check = "curl -fsS -o /dev/null http://localhost:${toString port}/";
  # the container module's RuntimeDirectory
  api-env = "/run/website/api.env";
in {
  imports = [../podman.nix ../caddy.nix ./image-signatures.nix ../tgs/options.nix];

  age.secrets.website-env.file = globals.secrets "website-env.age";
  age.secrets.api-key.file = globals.secrets "api-key.age";

  # Instead of the image's bun (globals.nix). It writes only to .next/cache (0777).
  users.users.website = {
    isSystemUser = true;
    inherit uid;
    group = "website";
  };
  users.groups.website.gid = uid;

  virtualisation.oci-containers.containers.website = {
    image = "ghcr.io/psychonaut-station/website:master";
    user = "${toString uid}:${toString uid}";
    labels."io.containers.autoupdate" = "registry";
    environment = {
      PRODUCTION_URL = "https://${domain}";
      NEXTAUTH_URL = "https://${domain}";
      CDN_URL = "https://${globals.cdn.domain}";
      API_URL = globals.api.container-url;
    };
    environmentFiles = [config.age.secrets.website-env.path api-env];
    # The service counts as started only once the site answers. A new image that never
    # does fails the restart, and auto-update goes back to the previous image.
    podman.sdnotify = "healthy";
    extraOptions = [
      # Caddy connects to this address, no published port. While the container restarts,
      # podman's port forward accepts connections it never answers. The fixed MAC keeps
      # the host's ARP entry valid, otherwise it points at the old container for ~30s.
      "--ip=${address}"
      "--mac-address=${mac}"
      # Hardening. Next.js writes only to its cache (images, fetches), empty on each start
      # like the container's own layer was.
      "--cap-drop=all"
      "--security-opt=no-new-privileges"
      "--read-only"
      "--tmpfs=/app/.next/cache:size=64m,mode=1777"
      # A leak guard, not a budget
      "--memory=2g"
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
  systemd.services.podman-website = {
    # API_KEY is the API's own key, not a copy in website-env
    preStart = ''
      install -m 0600 ${pkgs.writeText "website-api.env" "API_KEY=@API_KEY@\n"} ${api-env}
      ${pkgs.replace-secret}/bin/replace-secret @API_KEY@ ${config.age.secrets.api-key.path} ${api-env}
    '';
    # A new key leaves the unit unchanged (same /run/agenix paths)
    restartTriggers = with config.age.secrets; [website-env.file api-key.file];
    serviceConfig.TimeoutStartSec = lib.mkForce "5min";
  };

  services.caddy.virtualHosts = let
    inherit (config.psychonaut.tgs) instances main;
    connect = lib.optionalAttrs (instances != []) {
      connect = ["byond://play.${domain}:${toString main.port}" 302];
    };
    redirs = lib.concatMapAttrsStringSep "\n" (name: value: "redir /${name} ${builtins.head value} ${toString (builtins.elemAt value 1)}") (globals.website.redirs // connect);
  in {
    "http://${domain}".extraConfig = ''
      ${redirs}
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
