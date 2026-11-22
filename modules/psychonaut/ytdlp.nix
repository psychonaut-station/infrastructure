# yt-dlp over HTTP for the game's jukebox and Play Internet Sound (tools/ytdlp_service in
# github.com/psychonaut-station/PsychonautStation). Its CI publishes
# ghcr.io/psychonaut-station/ytdlp-service:master weekly with the newest yt-dlp, podman
# auto-update (podman.nix) deploys it.
{
  lib,
  globals,
  ...
}: let
  inherit (globals.ytdlp.container) address mac uid;
  port = 8080; # set by the image
  health-check = "curl -fsS -o /dev/null http://localhost:${toString port}/health";
in {
  imports = [../podman.nix ./image-signatures.nix];

  # Instead of the image's appuser (globals.nix)
  users.users.ytdlp = {
    isSystemUser = true;
    inherit uid;
    group = "ytdlp";
  };
  users.groups.ytdlp.gid = uid;

  virtualisation.oci-containers.containers.ytdlp = {
    image = "ghcr.io/psychonaut-station/ytdlp-service:master";
    user = "${toString uid}:${toString uid}";
    labels."io.containers.autoupdate" = "registry";
    # yt-dlp's and deno's caches
    environment.XDG_CACHE_HOME = "/cache";
    podman.sdnotify = "healthy";
    extraOptions = [
      # Like the website's, the game connects to this address
      "--ip=${address}"
      "--mac-address=${mac}"
      # Hardening, it writes only its caches
      "--cap-drop=all"
      "--security-opt=no-new-privileges"
      "--read-only"
      "--tmpfs=/cache:size=64m,mode=1777"
      # Each YouTube request runs a deno (~230 MB).
      "--memory=2g"
      "--health-startup-cmd=${health-check}"
      "--health-startup-interval=2s"
      "--health-cmd=${health-check}"
      "--health-interval=30s"
    ];
  };

  systemd.services.podman-ytdlp.serviceConfig.TimeoutStartSec = lib.mkForce "5min";

  # Program group for the process exporter (modules/monitoring), unused without it
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "yt-dlp";
      cmdline = ["^python /app/app\\.py"];
    }
    {
      name = "yt-dlp";
      comm = ["deno"];
    }
  ];
}
