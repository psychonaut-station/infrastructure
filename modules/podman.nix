# Containers, run by podman as systemd services (podman-<name>.service). Service modules
# declare theirs in virtualisation.oci-containers.containers and import this module.
{
  lib,
  globals,
  ...
}: let
  storage = "/var/lib/containers";
  # nftables has no name for link-local like systemd's
  private-ranges = {
    ip = lib.filter (lib.hasInfix ".") globals.private-ranges ++ ["169.254.0.0/16"];
    ip6 = lib.filter (lib.hasInfix ":") globals.private-ranges ++ ["fe80::/10"];
  };
  deny = family: ''iifname "podman0" ${family} daddr { ${lib.concatStringsSep ", " private-ranges.${family}} } reject'';
in {
  imports = [./backup/options.nix];

  virtualisation.podman.enable = true;
  virtualisation.oci-containers.backend = "podman";

  # Pulls new images for containers labelled io.containers.autoupdate=registry and
  # restarts them, rolling back if that fails. "" drops the packaged daily schedule.
  systemd.timers.podman-auto-update = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = ["" "*:0/5"]; # every 5 minutes
      RandomizedDelaySec = 0;
    };
  };

  # Removes unused images.
  virtualisation.podman.autoPrune = {
    enable = true;
    dates = "weekly";
    flags = ["--all"];
  };

  # Images, so a reboot does not pull them all again. The registry has them, not backed up.
  # Containers are recreated on every start and keep nothing here.
  environment.persistence.${globals.persist.system}.directories = [storage];
  psychonaut.backup.skip = ["${globals.persist.system}${storage}"];

  # Containers reach the internet, but not private networks (yt-dlp fetches any URL) or the
  # VPN, whose peers would see the host connecting. Other forwarded traffic is dropped
  # (filterForward in base.nix).
  networking.firewall.extraForwardRules = ''
    ${deny "ip"}
    ${deny "ip6"}
    iifname "podman0" oifname != "${globals.vpn.interface}" accept comment "containers reach out, not into the VPN"
  '';

  # Program group for the process exporter (modules/monitoring), unused without it.
  # The programs inside containers are matched by the modules that run them.
  services.prometheus.exporters.process.settings.process_names = [
    {
      name = "podman";
      comm = ["podman" "conmon" "netavark" "aardvark-dns"];
    }
  ];
}
